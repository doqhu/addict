//! The download of the published indexes: the manifest of the data release
//! of this index format and the assets it lists, from fixed release-asset
//! URLs of the data repository `doqhu/addict-indexes`,
//! `<base>/indexes-v<VERSION>/<asset>`. The GitHub REST API and
//! `releases/latest` are never asked; GitHub answers an asset URL with a
//! redirect, which is followed.
//!
//! An asset is read whole into memory, never beyond the size the manifest
//! gives, and its size and then its SHA-256 are checked against the manifest
//! before it is unpacked; `addict_dictionary::release::install_unless` then
//! puts it in the data directory, so an install that fails leaves the
//! previous index as it was. The hash and the install run on tokio's blocking
//! threads, off the runner's one thread; when the install's future is dropped
//! (the job was cancelled or ran out of time), the blocking part is told to
//! stop and renames nothing into place.
//!
//! The release uploads the manifest last, so an asset can be newer than the
//! manifest read before it. On a checksum mismatch the manifest is therefore
//! fetched once more, and the index is downloaded again when its entry there
//! differs; it is never fetched a third time.
//!
//! What the release is and how an index is installed is
//! `addict_dictionary::release`'s; when the download is offered is
//! `first_run`'s.

use addict_core::tr;
use std::{
    error::Error,
    fmt,
    path::{Path, PathBuf},
    sync::{
        Arc, OnceLock,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use addict_dictionary::{
    Index, format,
    import::{self, Imported, Origin},
    release::{self, InstallError, Manifest, Published},
};
use futures_channel::oneshot;

/// Where the data releases keep their assets: the repository
/// `doqhu/addict-indexes`, whose releases stay mutable so the monthly job can
/// replace them. The frozen `indexes-v3` of `doqhu/addict` serves only
/// 0.2.x and 0.4.x.
pub const BASE_URL: &str = "https://github.com/doqhu/addict-indexes/releases/download";

/// How long a connection may take to open.
const CONNECT_LIMIT: Duration = Duration::from_secs(30);

/// How long an answer may go without a byte. A stalled download then fails
/// as `no answer in time`; a slow one that still moves is never cut.
const READ_LIMIT: Duration = Duration::from_secs(60);

/// The largest manifest read, in bytes.
const MANIFEST_MAX: u64 = 1 << 20;

/// What the errors about the manifest call it.
const MANIFEST_WHAT: &str = "the index manifest";

/// One install at a time in the whole process, including manual imports:
/// both writers use a per-process temporary index name. The blocking part
/// of an install that was given up still runs to its end.
static INSTALLS: tokio::sync::Semaphore = tokio::sync::Semaphore::const_new(1);

/// Shared by release installs and manual imports. Move the permit into the
/// blocking work so cancelling its async caller cannot release it early.
pub(crate) async fn installation_permit() -> tokio::sync::SemaphorePermit<'static> {
    INSTALLS.acquire().await.expect("installs are never closed")
}

/// The downloader of the indexes of one release.
pub struct Downloader {
    /// Without a slash at its end.
    base_url: String,
    /// Built at the first request.
    http: OnceLock<reqwest::Client>,
    /// [`READ_LIMIT`], shorter in the tests.
    read_limit: Duration,
    recovery: bool,
    committed: Option<Arc<dyn Fn() + Send + Sync>>,
}

impl Downloader {
    /// The downloader of the product: the data releases of
    /// `doqhu/addict-indexes` ([`BASE_URL`]). Nothing is connected here.
    pub fn new() -> Self {
        Self::with_base_url(BASE_URL)
    }

    /// A downloader that asks `base_url` instead of the data releases of
    /// `doqhu/addict-indexes` ([`BASE_URL`]), for the tests.
    pub fn with_base_url(base_url: impl Into<String>) -> Self {
        Self {
            base_url: base_url.into().trim_end_matches('/').to_owned(),
            http: OnceLock::new(),
            read_limit: READ_LIMIT,
            recovery: false,
            committed: None,
        }
    }

    /// A downloader whose answers may go `limit` without a byte, for the
    /// tests. Set before the first request.
    #[cfg(test)]
    fn with_read_limit(mut self, limit: Duration) -> Self {
        self.read_limit = limit;
        self
    }

    /// Recovery preserves an edition that became healthy after selection.
    pub fn recovering(mut self) -> Self {
        self.recovery = true;
        self
    }

    /// Called from the blocking writer after a successful commit, even if
    /// the async caller is cancelled before it receives the result. The
    /// callback must return promptly and own any required finalization.
    pub fn on_commit(mut self, committed: impl Fn() + Send + Sync + 'static) -> Self {
        self.committed = Some(Arc::new(committed));
        self
    }

    /// The URL of `asset` in the release of this index format.
    fn url(&self, asset: &str) -> String {
        format!("{}/{}/{asset}", self.base_url, release::tag())
    }

    /// Prefers the current manifest, [`release::MANIFEST_3`], and on HTTP
    /// 404 tries the next older one, [`release::MANIFEST_2`], then the
    /// legacy [`release::MANIFEST`]. Any other error, or a manifest that
    /// cannot be parsed, stops there.
    pub async fn manifest(&self) -> Result<Manifest, DownloadError> {
        let mut body = self
            .fetch(MANIFEST_WHAT, release::MANIFEST_3, MANIFEST_MAX, |_| {})
            .await;
        for older in [release::MANIFEST_2, release::MANIFEST] {
            if !matches!(body, Err(DownloadError::Status { status: 404, .. })) {
                break;
            }
            body = self.fetch(MANIFEST_WHAT, older, MANIFEST_MAX, |_| {}).await;
        }
        Manifest::parse(&body?).map_err(|cause| DownloadError::Manifest { cause })
    }

    /// Downloads the index `published` lists, checks it against the entry
    /// and installs it into the data directory `dir`; the path of the
    /// index. On any error nothing is written. `progress` hears how many
    /// bytes of the asset came so far, in steps of about one percent and at
    /// the end. On a checksum mismatch the manifest is fetched once more:
    /// when its entry of the index differs, the index is downloaded again by
    /// that entry; otherwise, or when the manifest cannot be had, the error
    /// is the mismatch.
    pub async fn install(
        &self,
        published: &Published,
        dir: &Path,
        mut progress: impl FnMut(u64),
    ) -> Result<PathBuf, DownloadError> {
        let error = match self.install_once(published, dir, &mut progress).await {
            Err(error @ DownloadError::Checksum { .. }) => error,
            done => return done,
        };
        let fresh = match self.manifest().await {
            Ok(manifest) => manifest
                .indexes
                .into_iter()
                .find(|fresh| fresh.name == published.name),
            Err(_) => None,
        };
        match fresh {
            Some(fresh) if fresh != *published => {
                self.install_once(&fresh, dir, &mut progress).await
            }
            _ => Err(error),
        }
    }

    /// [`install`](Self::install) by the entry `published`, without asking
    /// the manifest again.
    async fn install_once(
        &self,
        published: &Published,
        dir: &Path,
        progress: impl FnMut(u64),
    ) -> Result<PathBuf, DownloadError> {
        let name = published.name.clone();
        let source = release::source_of(&name)
            .ok_or_else(|| DownloadError::Unknown { name: name.clone() })?;
        if published.format != format::VERSION {
            return Err(DownloadError::Format {
                name,
                format: published.format,
            });
        }
        // Held until the blocking part ends, even when this future is
        // dropped first. The semaphore is never closed.
        let mut permit = installation_permit().await;
        if self.recovery {
            let path = import::index_path(dir, source);
            let checked = path.clone();
            // Move the permit into the scan too: cancellation cannot let
            // another writer race an unfinished blocking health check.
            let (held, healthy) = tokio::task::spawn_blocking(move || {
                let healthy = Index::open(&checked)
                    .and_then(|index| index.validate())
                    .is_ok();
                (permit, healthy)
            })
            .await
            .map_err(|_| DownloadError::Stopped { name: name.clone() })?;
            permit = held;
            if healthy {
                if let Some(committed) = &self.committed {
                    committed();
                }
                return Ok(path);
            }
        }
        let body = self
            .fetch(&name, &published.asset(), published.size, progress)
            .await?;
        if body.len() as u64 != published.size {
            return Err(DownloadError::Size {
                what: name,
                expected: published.size,
                actual: body.len() as u64,
            });
        }
        let expected = published.sha256.to_ascii_lowercase();
        let dir = dir.to_owned();
        let what = name.clone();
        // Set when this future is dropped, which the blocking part, that
        // cannot be aborted, sees before it renames anything into place.
        let stop = Arc::new(AtomicBool::new(false));
        let _guard = StopOnDrop(stop.clone());
        let committed = self.committed.clone();
        tokio::task::spawn_blocking(move || {
            let _permit = permit;
            let actual = release::sha256(&body);
            if actual != expected {
                return Err(DownloadError::Checksum {
                    name: what,
                    expected,
                    actual,
                });
            }
            let path = release::install_unless(&body, source, &dir, || stop.load(Ordering::SeqCst))
                .map_err(DownloadError::Install)?;
            if let Some(committed) = committed {
                committed();
            }
            Ok(path)
        })
        .await
        .map_err(|_| DownloadError::Stopped { name })?
    }

    /// The body of `asset`, at most `limit` bytes, which `what` names.
    /// `progress` hears the bytes read so far each time about one percent
    /// of `limit` more came, and once at the end.
    async fn fetch(
        &self,
        what: &str,
        asset: &str,
        limit: u64,
        mut progress: impl FnMut(u64),
    ) -> Result<Vec<u8>, DownloadError> {
        let connection = |error: reqwest::Error| connection(what, &error);
        let mut response = self
            .http(what)?
            .get(self.url(asset))
            .send()
            .await
            .map_err(connection)?;
        let status = response.status();
        if !status.is_success() {
            return Err(DownloadError::Status {
                what: what.to_owned(),
                status: status.as_u16(),
            });
        }
        let too_large = || DownloadError::TooLarge {
            what: what.to_owned(),
            limit,
        };
        let length = response.content_length();
        if length.is_some_and(|length| length > limit) {
            return Err(too_large());
        }
        let mut body = Vec::with_capacity(length.unwrap_or(0) as usize);
        let step = (limit / 100).max(1);
        let mut told = 0;
        while let Some(chunk) = response.chunk().await.map_err(connection)? {
            if (body.len() + chunk.len()) as u64 > limit {
                return Err(too_large());
            }
            body.extend_from_slice(&chunk);
            let received = body.len() as u64;
            if received - told >= step {
                progress(received);
                told = received;
            }
        }
        let received = body.len() as u64;
        if received != told || received == 0 {
            progress(received);
        }
        Ok(body)
    }

    /// The HTTP client, built at the first request.
    fn http(&self, what: &str) -> Result<&reqwest::Client, DownloadError> {
        if let Some(http) = self.http.get() {
            return Ok(http);
        }
        let built = reqwest::Client::builder()
            .user_agent(concat!("addict/", env!("CARGO_PKG_VERSION")))
            .connect_timeout(CONNECT_LIMIT)
            .read_timeout(self.read_limit)
            // No connection outlives its answer, so nothing here wakes an
            // idle process.
            .pool_max_idle_per_host(0)
            .build()
            .map_err(|error| connection(what, &error))?;
        Ok(self.http.get_or_init(|| built))
    }
}

impl Default for Downloader {
    fn default() -> Self {
        Self::new()
    }
}

/// Sets its flag when dropped.
struct StopOnDrop(Arc<AtomicBool>);

impl Drop for StopOnDrop {
    fn drop(&mut self) {
        self.0.store(true, Ordering::SeqCst);
    }
}

/// Why a download gave nothing; nothing was written. The text is one line
/// and names the index, or the manifest.
#[derive(Debug)]
pub enum DownloadError {
    /// The request could not be sent or its answer not read; `cause` is
    /// one of the plain causes of `plain_cause`.
    Connection { what: String, cause: String },
    /// The server answered with this HTTP status.
    Status { what: String, status: u16 },
    /// The answer is longer than `limit` bytes.
    TooLarge { what: String, limit: u64 },
    /// The asset is shorter than the manifest says.
    Size {
        what: String,
        expected: u64,
        actual: u64,
    },
    /// The SHA-256 of the asset is not the manifest's.
    Checksum {
        name: String,
        expected: String,
        actual: String,
    },
    /// The manifest is not one this build reads.
    Manifest { cause: String },
    /// The manifest lists an index this build does not know.
    Unknown { name: String },
    /// The manifest gives the index a format this build does not read.
    Format { name: String, format: u32 },
    /// The checked asset could not be installed.
    Install(InstallError),
    /// The check and the install stopped before their end.
    Stopped { name: String },
}

impl fmt::Display for DownloadError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Connection { what, cause } => f.write_str(&tr!("cannot download {name}: {cause}", name = what, cause = cause)),
            Self::Status { what, status } => {
                f.write_str(&tr!(
                    "cannot download {name}: the server answered HTTP {status}",
                    name = what, status = status
                ))
            }
            Self::TooLarge { what, limit } => {
                f.write_str(&tr!("cannot download {name}: it is larger than {limit} bytes", name = what, limit = limit))
            }
            Self::Size {
                what,
                expected,
                actual,
            } => f.write_str(&tr!(
                "cannot download {name}: it is {actual} bytes, the manifest says {expected}",
                name = what, actual = actual, expected = expected
            )),
            Self::Checksum {
                name,
                expected,
                actual,
            } => f.write_str(&tr!(
                "cannot install {name}: the checksum does not match: its SHA-256 is {actual}, \
                 the manifest says {expected}",
                name = name, actual = actual, expected = expected
            )),
            Self::Manifest { cause } => f.write_str(&tr!("cannot read {name}: {cause}", name = MANIFEST_WHAT, cause = cause)),
            Self::Unknown { name } => {
                f.write_str(&tr!("cannot install {name}: this version does not know it", name = name))
            }
            Self::Format { name, format } => f.write_str(&tr!(
                "cannot install {name}: it is of index format {format}, this version reads {version}",
                name = name, format = format, version = format::VERSION
            )),
            Self::Install(error) => write!(f, "{error}"),
            Self::Stopped { name } => f.write_str(&tr!("cannot install {name}: the install stopped", name = name)),
        }
    }
}

impl Error for DownloadError {}

/// The error of a request for what `what` names, with a plain cause; the
/// library's whole chain of causes goes to stderr, since it is lost here.
fn connection(what: &str, error: &reqwest::Error) -> DownloadError {
    eprintln!("addict: cannot download {what}: {}", causes(error));
    DownloadError::Connection {
        what: what.to_owned(),
        cause: plain_cause(error).to_owned(),
    }
}

/// Why a request failed, in words a user can read: no library text and no
/// URL. A connect timeout is both a timeout and a connect error, so the
/// timeout is asked first.
fn plain_cause(error: &reqwest::Error) -> &'static str {
    if error.is_timeout() {
        "no answer in time"
    } else if error.is_connect() {
        "cannot reach the server"
    } else if error.is_body() || error.is_decode() || interrupted(error) {
        "the connection was interrupted"
    } else {
        "the download failed"
    }
}

/// Whether an I/O error somewhere in the causes of `error` says the
/// connection broke off.
fn interrupted(error: &dyn Error) -> bool {
    let mut cause = error.source();
    while let Some(error) = cause {
        if let Some(io) = error.downcast_ref::<std::io::Error>()
            && matches!(
                io.kind(),
                std::io::ErrorKind::ConnectionReset
                    | std::io::ErrorKind::ConnectionAborted
                    | std::io::ErrorKind::BrokenPipe
                    | std::io::ErrorKind::UnexpectedEof
            )
        {
            return true;
        }
        cause = error.source();
    }
    false
}

/// The text of `error` and of its causes, on one line.
fn causes(error: &dyn Error) -> String {
    let mut text = error.to_string();
    let mut cause = error.source();
    while let Some(error) = cause {
        text.push_str(": ");
        text.push_str(&error.to_string());
        cause = error.source();
    }
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

pub async fn import_file(path: PathBuf, dir: PathBuf) -> Result<Imported, String> {
    let permit = installation_permit().await;
    blocking(move || {
        // Keep it on the worker even if the UI task disappears.
        let _permit = permit;
        import::import(&path, &dir, Origin::Manual).map_err(|error| error.to_string())
    })
    .await?
}

/// No Tokio runtime is needed on the GTK thread. A panic or failure to
/// start the worker also ends with a visible, retryable failure.
pub async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> T + Send + 'static,
) -> Result<T, String> {
    let (send, receive) = oneshot::channel();
    std::thread::Builder::new()
        .name("addict-file-import".to_owned())
        .spawn(move || {
            let _ = send.send(work());
        })
        .map_err(|error| format!("Cannot start dictionary work: {error}"))?;
    receive
        .await
        .map_err(|_| "The dictionary worker stopped before finishing.".to_owned())
}

/// Fetches a fresh manifest for explicit recovery, independent of the
/// remembered first-run choice, then checks each source off the UI thread.
pub async fn recovery_manifest(
    downloader: &Downloader,
    dir: PathBuf,
    manifest_limit: Duration,
) -> Result<Manifest, DownloadError> {
    // The manifest keeps its own deadline; the health scan of every
    // installed index that follows can take longer on a slow disk.
    let manifest = tokio::time::timeout(manifest_limit, downloader.manifest())
        .await
        .map_err(|_| DownloadError::Manifest {
            cause: "it did not come in time".to_owned(),
        })??;
    if manifest.indexes.is_empty() {
        return Err(DownloadError::Manifest {
            cause: "it lists no index".to_owned(),
        });
    }
    tokio::task::spawn_blocking(move || needed_indexes(manifest, &dir))
        .await
        .map_err(|_| DownloadError::Manifest {
            cause: "the index check stopped".to_owned(),
        })
}

/// Retains manifest order and unknown names, whose normal download refusal
/// names them. Valid local editions are never compared to release editions.
fn needed_indexes(mut manifest: Manifest, dir: &Path) -> Manifest {
    manifest.indexes.retain(|published| {
        release::source_of(&published.name).is_none_or(|source| {
            Index::open(&import::index_path(dir, source))
                .and_then(|index| index.validate())
                .is_err()
        })
    });
    manifest
}

#[cfg(test)]
pub(crate) mod stub;

#[cfg(test)]
mod tests {
    use std::{
        collections::HashMap,
        fs,
        path::PathBuf,
        sync::atomic::{AtomicU32, Ordering},
        time::Duration,
    };

    use addict_dictionary::{
        Index,
        format::{Contents, Headword, SenseRecord, encode},
        release::{self, Manifest, Published},
    };

    use super::{
        DownloadError, Downloader,
        stub::{Route, Stub},
    };

    static NEXT: AtomicU32 = AtomicU32::new(0);

    /// A private data directory of one test, removed when the test ends. It
    /// does not exist until an install makes it.
    struct DataDir(PathBuf);

    impl DataDir {
        fn new(tag: &str) -> Self {
            let path = std::env::temp_dir().join(format!(
                "addict-download-{tag}-{}-{}",
                std::process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            let _ = fs::remove_dir_all(&path);
            Self(path)
        }

        fn data(&self) -> PathBuf {
            self.0.join("addict")
        }

        /// The entries of the data directory, sorted; none when it is not
        /// there.
        fn entries(&self) -> Vec<String> {
            let Ok(read) = fs::read_dir(self.data()) else {
                return Vec::new();
            };
            let mut names: Vec<String> = read
                .map(|entry| {
                    entry
                        .expect("entry")
                        .file_name()
                        .into_string()
                        .expect("utf-8")
                })
                .collect();
            names.sort();
            names
        }
    }

    impl Drop for DataDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[tokio::test]
    async fn a_manual_import_waits_for_the_release_installation_permit() {
        use futures_util::{pin_mut, poll};
        let dir = DataDir::new("manual-overlap");
        let existing = super::installation_permit().await;
        let importing = super::import_file(dir.0.join("missing-file"), dir.data());
        pin_mut!(importing);
        assert!(poll!(importing.as_mut()).is_pending());
        drop(existing);
        // acquire() reserves the released permit for its queued waiter
        // before that future is polled again. Merely spawning an unlocked
        // worker would also return Pending, but would leave this permit
        // available. No timing assumption or sleep is needed here.
        assert!(
            super::INSTALLS.try_acquire().is_err(),
            "the manual import must have queued on the shared semaphore"
        );
        let error = importing.await.unwrap_err();
        assert!(error.contains("missing-file"), "{error}");
        assert!(!dir.data().exists());
    }

    #[tokio::test]
    async fn recovery_keeps_a_manual_edition_imported_after_manifest_selection() {
        let xz = xz_of(&index());
        let stub = release(manifest_of(vec![Published::of("oewn", &xz)]), None);
        let downloader = Downloader::with_base_url(stub.base_url()).recovering();
        let dir = DataDir::new("manual-after-selection");
        let manifest = super::recovery_manifest(&downloader, dir.data(), Duration::from_secs(60))
            .await
            .unwrap();
        assert_eq!(manifest.indexes.len(), 1);
        let manual = encode(&Contents {
            source: "a-manual-edition".to_owned(),
            headwords: vec![Headword {
                word: "manual".to_owned(),
                ..Default::default()
            }],
            ..Default::default()
        })
        .unwrap();
        fs::create_dir_all(dir.data()).unwrap();
        fs::write(dir.data().join("oewn.index"), &manual).unwrap();
        downloader
            .install(&manifest.indexes[0], &dir.data(), |_| {
                panic!("no asset request")
            })
            .await
            .unwrap();
        assert_eq!(fs::read(dir.data().join("oewn.index")).unwrap(), manual);
        assert_eq!(
            stub.seen().len(),
            1,
            "only the selection manifest was fetched"
        );
    }

    #[tokio::test]
    async fn recovery_rechecks_after_a_queued_manual_writer_releases_the_permit() {
        use futures_util::{pin_mut, poll};
        let stub = Stub::start(HashMap::new()).unwrap();
        let downloader = Downloader::with_base_url(stub.base_url()).recovering();
        let dir = DataDir::new("manual-before-recovery");
        let published = Published::of("oewn", b"unused");
        let manual = index();
        let path = dir.data().join("oewn.index");
        let held = super::installation_permit().await;
        // The same shared permit and blocking-writer lifetime as import_file.
        // Queue that writer first, then queue recovery before either runs.
        let importing = async {
            let permit = super::installation_permit().await;
            super::blocking(move || {
                let _permit = permit;
                fs::create_dir_all(path.parent().unwrap()).unwrap();
                fs::write(&path, &manual).unwrap();
            })
            .await
            .unwrap();
        };
        let data = dir.data();
        let recovery = downloader.install(&published, &data, |_| panic!("no asset request"));
        pin_mut!(importing, recovery);
        assert!(poll!(importing.as_mut()).is_pending());
        assert!(poll!(recovery.as_mut()).is_pending());
        drop(held);
        let ((), result) = tokio::join!(importing, recovery);
        result.unwrap();
        assert_eq!(fs::read(dir.data().join("oewn.index")).unwrap(), index());
        assert!(
            stub.seen().is_empty(),
            "the recheck happens after waiting for the writer"
        );
    }

    /// A small English index whose one headword is `bank`.
    fn index() -> Vec<u8> {
        encode(&Contents {
            source: "oewn-fixture".to_owned(),
            senses: vec![SenseRecord {
                part_of_speech: None,
                definition: "sloping land beside a body of water".to_owned(),
                members: vec!["bank".to_owned(), "shore".to_owned()],
                metadata: None,
            }],
            headwords: vec![Headword {
                entries: Vec::new(),
                word: "bank".to_owned(),
                senses: vec![0],
                translations: Vec::new(),
            }],
            forms: Vec::new(),
            analyses: Vec::new(),
        })
        .expect("encode")
    }

    fn xz_of(bytes: &[u8]) -> Vec<u8> {
        let mut packed = Vec::new();
        lzma_rs::xz_compress(&mut &bytes[..], &mut packed).expect("compress");
        packed
    }

    fn manifest_of(published: Vec<Published>) -> Vec<u8> {
        Manifest {
            format: addict_dictionary::format::VERSION,
            indexes: published,
        }
        .to_json()
        .into_bytes()
    }

    /// A stub of the release with `manifest` and, when given, the asset of
    /// OEWN, which is reached through a redirect, as GitHub's is.
    fn release(manifest: Vec<u8>, asset: Option<Vec<u8>>) -> Stub {
        let tag = release::tag();
        let mut routes = HashMap::from([(
            format!("/{tag}/{}", release::MANIFEST_3),
            Route::File(manifest),
        )]);
        if let Some(asset) = asset {
            routes.insert(
                format!("/{tag}/oewn.index.xz"),
                Route::Redirect("/objects/oewn".to_owned()),
            );
            routes.insert("/objects/oewn".to_owned(), Route::File(asset));
        }
        Stub::start(routes).expect("the stub")
    }

    #[tokio::test]
    async fn the_published_index_is_installed_into_an_empty_data_directory() {
        let xz = xz_of(&index());
        let stub = release(manifest_of(vec![Published::of("oewn", &xz)]), Some(xz));
        let downloader = Downloader::with_base_url(stub.base_url());
        let dir = DataDir::new("happy");

        let manifest = downloader.manifest().await.expect("the manifest");
        assert_eq!(manifest.indexes.len(), 1);
        let path = downloader
            .install(&manifest.indexes[0], &dir.data(), |_| {})
            .await
            .expect("installed");

        assert_eq!(path, dir.data().join("oewn.index"));
        let index = Index::open(&path).expect("open");
        assert!(index.find("bank").expect("find").is_some());
        assert_eq!(dir.entries(), ["oewn.index"]);
        let tag = release::tag();
        assert_eq!(
            stub.seen(),
            [
                format!("GET /{tag}/{} HTTP/1.1", release::MANIFEST_3),
                format!("GET /{tag}/oewn.index.xz HTTP/1.1"),
                "GET /objects/oewn HTTP/1.1".to_owned(),
            ]
        );
    }

    #[tokio::test]
    async fn an_asset_of_another_checksum_writes_nothing() {
        let xz = xz_of(&index());
        let mut published = Published::of("oewn", &xz);
        published.sha256 = "0".repeat(64);
        let stub = release(manifest_of(vec![published]), Some(xz));
        let downloader = Downloader::with_base_url(stub.base_url());
        let dir = DataDir::new("checksum");

        let manifest = downloader.manifest().await.expect("the manifest");
        let error = downloader
            .install(&manifest.indexes[0], &dir.data(), |_| {})
            .await
            .expect_err("another checksum");

        assert!(matches!(error, DownloadError::Checksum { .. }), "{error:?}");
        let text = error.to_string();
        assert!(text.contains("oewn") && text.contains("checksum"), "{text}");
        assert!(dir.entries().is_empty());
        // The manifest was asked once more, and the asset not again: the
        // fresh entry is the one that failed.
        let tag = release::tag();
        assert_eq!(
            stub.seen(),
            [
                format!("GET /{tag}/{} HTTP/1.1", release::MANIFEST_3),
                format!("GET /{tag}/oewn.index.xz HTTP/1.1"),
                "GET /objects/oewn HTTP/1.1".to_owned(),
                format!("GET /{tag}/{} HTTP/1.1", release::MANIFEST_3),
            ]
        );
    }

    #[tokio::test]
    async fn a_stale_entry_is_fixed_by_the_manifest_fetched_again() {
        let xz = xz_of(&index());
        // The entry of the last run: the same size, another checksum.
        let mut stale = Published::of("oewn", &xz);
        stale.sha256 = "0".repeat(64);
        let stub = release(manifest_of(vec![Published::of("oewn", &xz)]), Some(xz));
        let downloader = Downloader::with_base_url(stub.base_url());
        let dir = DataDir::new("stale");

        // Asked first, as the app does; then the stale entry is installed.
        downloader.manifest().await.expect("the manifest");
        let path = downloader
            .install(&stale, &dir.data(), |_| {})
            .await
            .expect("installed by the fresh entry");

        assert!(Index::open(&path).is_ok());
        assert_eq!(dir.entries(), ["oewn.index"]);
        let manifests = stub
            .seen()
            .iter()
            .filter(|line| line.contains(release::MANIFEST_3))
            .count();
        assert_eq!(manifests, 2, "{:?}", stub.seen());
        assert_eq!(stub.seen().len(), 6, "{:?}", stub.seen());
    }

    #[tokio::test]
    async fn the_progress_reaches_the_size_in_about_one_percent_steps() {
        // Text that xz packs poorly, so the asset spans many chunks.
        let mut seed = 0x2545_f491_u32;
        let noise: Vec<u8> = (0..400_000)
            .map(|_| {
                seed ^= seed << 13;
                seed ^= seed >> 17;
                seed ^= seed << 5;
                seed.to_le_bytes()[0]
            })
            .collect();
        let xz = xz_of(&noise);
        let published = Published::of("oewn", &xz);
        let stub = release(manifest_of(vec![published.clone()]), Some(xz));
        let dir = DataDir::new("progress");
        let mut heard = Vec::new();
        let error = Downloader::with_base_url(stub.base_url())
            .install(&published, &dir.data(), |received| heard.push(received))
            .await
            .expect_err("noise is no index");
        assert!(matches!(error, DownloadError::Install(_)), "{error:?}");
        assert_eq!(heard.last(), Some(&published.size), "{heard:?}");
        assert!(heard.windows(2).all(|pair| pair[0] < pair[1]), "{heard:?}");
        assert!(heard.len() <= 101, "{}", heard.len());
        let step = published.size / 100;
        assert!(
            heard
                .windows(2)
                .take(heard.len().saturating_sub(2))
                .all(|pair| pair[1] - pair[0] >= step),
            "{heard:?}"
        );
    }

    #[tokio::test]
    async fn a_missing_asset_names_the_index_and_the_status() {
        let xz = xz_of(&index());
        let stub = release(manifest_of(vec![Published::of("oewn", &xz)]), None);
        let downloader = Downloader::with_base_url(stub.base_url());
        let dir = DataDir::new("missing");

        let manifest = downloader.manifest().await.expect("the manifest");
        let error = downloader
            .install(&manifest.indexes[0], &dir.data(), |_| {})
            .await
            .expect_err("404");

        assert!(
            matches!(error, DownloadError::Status { status: 404, .. }),
            "{error:?}"
        );
        assert_eq!(
            error.to_string(),
            "cannot download oewn: the server answered HTTP 404"
        );
        assert!(dir.entries().is_empty());
    }

    /// Asserts that `error` is a network failure whose whole text is
    /// `expected`, with no library text and no URL in it.
    fn assert_plain(error: &DownloadError, expected: &str) {
        assert!(
            matches!(error, DownloadError::Connection { .. }),
            "{error:?}"
        );
        let text = error.to_string();
        assert_eq!(text, expected);
        for library in ["http", "://", "error sending request", "docs.rs"] {
            assert!(!text.contains(library), "{library} in {text}");
        }
    }

    /// The base URL of a loopback port nothing listens on.
    fn refused_base_url() -> String {
        let listener = std::net::TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, 0))
            .expect("a loopback port");
        let address = listener.local_addr().expect("its address");
        drop(listener);
        format!("http://{address}")
    }

    /// The error of installing OEWN from a release whose asset is `route`.
    async fn install_error(route: Route, xz: &[u8], read_limit: Duration) -> DownloadError {
        let published = Published::of("oewn", xz);
        let tag = release::tag();
        let stub = Stub::start(HashMap::from([(format!("/{tag}/oewn.index.xz"), route)]))
            .expect("the stub");
        let dir = DataDir::new("network");
        let error = Downloader::with_base_url(stub.base_url())
            .with_read_limit(read_limit)
            .install(&published, &dir.data(), |_| {})
            .await
            .expect_err("a network failure");
        assert!(dir.entries().is_empty());
        error
    }

    #[tokio::test]
    async fn a_refused_connection_cannot_reach_the_server() {
        let xz = xz_of(&index());
        let dir = DataDir::new("refused");
        let error = Downloader::with_base_url(refused_base_url())
            .install(&Published::of("oewn", &xz), &dir.data(), |_| {})
            .await
            .expect_err("refused");
        assert_plain(&error, "cannot download oewn: cannot reach the server");
        assert!(dir.entries().is_empty());
    }

    #[tokio::test]
    async fn a_refused_manifest_cannot_reach_the_server() {
        let error = Downloader::with_base_url(refused_base_url())
            .manifest()
            .await
            .expect_err("refused");
        assert_plain(
            &error,
            "cannot download the index manifest: cannot reach the server",
        );
    }

    #[tokio::test]
    async fn an_asset_cut_short_was_interrupted() {
        let xz = xz_of(&index());
        let error = install_error(Route::Short(xz.clone()), &xz, super::READ_LIMIT).await;
        assert_plain(
            &error,
            "cannot download oewn: the connection was interrupted",
        );
    }

    #[tokio::test]
    async fn a_stalled_asset_has_no_answer_in_time() {
        let xz = xz_of(&index());
        let error = tokio::time::timeout(
            Duration::from_secs(20),
            install_error(Route::Stall(xz.clone()), &xz, Duration::from_millis(300)),
        )
        .await
        .expect("the read limit ends the download");
        assert_plain(&error, "cannot download oewn: no answer in time");
    }

    #[tokio::test]
    async fn a_garbled_or_missing_manifest_is_an_error() {
        let stub = release(b"<html>not a manifest</html>".to_vec(), None);
        let error = Downloader::with_base_url(stub.base_url())
            .manifest()
            .await
            .expect_err("garbled");
        assert!(matches!(error, DownloadError::Manifest { .. }), "{error:?}");
        assert!(error.to_string().contains("manifest"), "{error}");

        let empty = Stub::start(HashMap::new()).expect("the stub");
        let error = Downloader::with_base_url(empty.base_url())
            .manifest()
            .await
            .expect_err("missing");
        assert!(
            matches!(error, DownloadError::Status { status: 404, .. }),
            "{error:?}"
        );
        assert!(error.to_string().contains("manifest"), "{error}");
    }

    #[tokio::test]
    async fn only_a_404_falls_back_to_the_next_older_manifest() {
        let tag = release::tag();
        let newest = format!("/{tag}/{}", release::MANIFEST_3);
        let current = format!("/{tag}/{}", release::MANIFEST_2);
        let legacy = format!("/{tag}/{}", release::MANIFEST);
        let current_entry = Published::of("oewn", b"current");
        let current_route = Route::File(manifest_of(vec![current_entry.clone()]));
        let legacy_entry = Published::of("oewn", b"legacy");
        let legacy_route = Route::File(manifest_of(vec![legacy_entry.clone()]));
        let request = |path: &str| format!("GET {path} HTTP/1.1");

        // 3 → 2: manifest-2 is used, and the legacy one never asked.
        let stub = Stub::start(HashMap::from([
            (current.clone(), current_route.clone()),
            (legacy.clone(), legacy_route.clone()),
        ]))
        .unwrap();
        let downloader = Downloader::with_base_url(stub.base_url());
        assert_eq!(
            downloader.manifest().await.unwrap().indexes,
            [current_entry]
        );
        assert_eq!(stub.seen(), [request(&newest), request(&current)]);

        // 3 → 2 → 1.
        let stub = Stub::start(HashMap::from([(legacy.clone(), legacy_route.clone())])).unwrap();
        let downloader = Downloader::with_base_url(stub.base_url());
        assert_eq!(downloader.manifest().await.unwrap().indexes, [legacy_entry]);
        assert_eq!(
            stub.seen(),
            [request(&newest), request(&current), request(&legacy)]
        );

        // A bad manifest-3 stops there, after one request.
        for (route, expected_status) in [
            (Route::File(b"invalid JSON".to_vec()), None),
            (Route::File(br#"{"format":2,"indexes":[]}"#.to_vec()), None),
            (Route::Status("500 Internal Server Error"), Some(500)),
        ] {
            let stub = Stub::start(HashMap::from([
                (newest.clone(), route),
                (current.clone(), current_route.clone()),
                (legacy.clone(), legacy_route.clone()),
            ]))
            .unwrap();
            let downloader = Downloader::with_base_url(stub.base_url());
            let error = downloader.manifest().await.unwrap_err();
            match expected_status {
                Some(expected) => assert!(
                    matches!(error, DownloadError::Status { status, .. } if status == expected),
                    "{error:?}"
                ),
                None => assert!(matches!(error, DownloadError::Manifest { .. }), "{error:?}"),
            }
            assert_eq!(stub.seen(), [request(&newest)]);
        }
    }

    #[tokio::test]
    async fn an_asset_of_another_size_writes_nothing() {
        let xz = xz_of(&index());
        let dir = DataDir::new("size");
        for size in [xz.len() as u64 - 1, xz.len() as u64 + 1] {
            let mut published = Published::of("oewn", &xz);
            published.size = size;
            let stub = release(manifest_of(vec![published.clone()]), Some(xz.clone()));
            let error = Downloader::with_base_url(stub.base_url())
                .install(&published, &dir.data(), |_| {})
                .await
                .expect_err("another size");
            assert!(
                matches!(
                    error,
                    DownloadError::TooLarge { .. } | DownloadError::Size { .. }
                ),
                "{error:?}"
            );
            assert!(error.to_string().contains("oewn"), "{error}");
            assert!(dir.entries().is_empty());
        }
    }

    #[tokio::test]
    async fn a_checked_asset_that_is_no_index_leaves_the_old_one() {
        let dir = DataDir::new("bad-index");
        fs::create_dir_all(dir.data()).expect("the data directory");
        let path = dir.data().join("oewn.index");
        fs::write(&path, b"the old index").expect("write");
        for asset in [index(), xz_of(b"not an index")] {
            let published = Published::of("oewn", &asset);
            let stub = release(manifest_of(vec![published.clone()]), Some(asset));
            let error = Downloader::with_base_url(stub.base_url())
                .install(&published, &dir.data(), |_| {})
                .await
                .expect_err("not an index");
            assert!(matches!(error, DownloadError::Install(_)), "{error:?}");
            assert!(error.to_string().contains("oewn"), "{error}");
            assert_eq!(fs::read(&path).expect("index"), b"the old index");
            assert_eq!(dir.entries(), ["oewn.index"]);
        }
    }

    #[tokio::test]
    async fn an_unknown_index_or_format_is_not_downloaded() {
        let stub = Stub::start(HashMap::new()).expect("the stub");
        let downloader = Downloader::with_base_url(stub.base_url());
        let dir = DataDir::new("unknown");
        let mut published = Published::of("tessdata", b"");
        let error = downloader
            .install(&published, &dir.data(), |_| {})
            .await
            .expect_err("unknown");
        assert!(matches!(error, DownloadError::Unknown { .. }), "{error:?}");
        published.name = "oewn".to_owned();
        published.format = addict_dictionary::format::VERSION + 1;
        let error = downloader
            .install(&published, &dir.data(), |_| {})
            .await
            .expect_err("a newer format");
        assert!(matches!(error, DownloadError::Format { .. }), "{error:?}");
        assert!(error.to_string().contains("oewn"), "{error}");
        assert!(stub.seen().is_empty());
        assert!(dir.entries().is_empty());
    }

    /// A cancelled or timed-out job drops the install's future: the flag
    /// the blocking part asks before the rename is then set.
    #[test]
    fn dropping_the_install_tells_the_blocking_part_to_stop() {
        use std::sync::{
            Arc,
            atomic::{AtomicBool, Ordering},
        };

        let stop = Arc::new(AtomicBool::new(false));
        let guard = super::StopOnDrop(stop.clone());
        assert!(!stop.load(Ordering::SeqCst));
        drop(guard);
        assert!(stop.load(Ordering::SeqCst));
    }

    #[test]
    fn the_product_asks_the_fixed_release_of_this_format() {
        let downloader = Downloader::new();
        let tag = release::tag();
        assert_eq!(
            downloader.url(release::MANIFEST_3),
            format!(
                "https://github.com/doqhu/addict-indexes/releases/download/{tag}/manifest-3.json"
            )
        );
        assert_eq!(
            downloader.url(release::MANIFEST_2),
            format!(
                "https://github.com/doqhu/addict-indexes/releases/download/{tag}/manifest-2.json"
            )
        );
        assert_eq!(
            downloader.url(release::MANIFEST),
            format!(
                "https://github.com/doqhu/addict-indexes/releases/download/{tag}/manifest.json"
            )
        );
        assert_eq!(
            downloader.url("oewn.index.xz"),
            format!(
                "https://github.com/doqhu/addict-indexes/releases/download/{tag}/oewn.index.xz"
            )
        );
    }

    /// The published release of `doqhu/addict-indexes`, over the network:
    /// the manifest the app reads, manifest-3, lists the indexes of
    /// `MANIFEST_3_PUBLISHED`; the frozen manifest-2 and legacy manifest
    /// beside it list only what apps through 0.4.x and 0.2.x know; and the
    /// Russian article index, the largest, downloads, matches its entry,
    /// opens and has the article of `собака`. Run by hand after the indexes
    /// workflow of `doqhu/addict-indexes` published:
    /// `cargo test -p addict-engine download::tests::live -- --ignored`.
    #[tokio::test]
    #[ignore = "needs the network and the published indexes release"]
    async fn live_release_lists_and_installs_the_published_indexes() {
        let downloader = Downloader::new();
        let current = downloader.manifest().await.expect("manifest-3.json");
        let names: Vec<&str> = current.indexes.iter().map(|p| p.name.as_str()).collect();
        assert_eq!(
            names,
            release::MANIFEST_3_PUBLISHED,
            "manifest-3.json lists the full inventory"
        );
        for published in &current.indexes {
            assert!(published.size > 0, "{} has a size", published.name);
            assert_eq!(
                published.sha256.len(),
                64,
                "{} has a sha256",
                published.name
            );
        }

        let body = downloader
            .fetch("manifest-2", release::MANIFEST_2, 1 << 20, |_| {})
            .await
            .expect("manifest-2.json");
        let frozen = Manifest::parse(&body).expect("a readable manifest-2.json");
        let names: Vec<&str> = frozen.indexes.iter().map(|p| p.name.as_str()).collect();
        assert_eq!(
            names,
            release::MANIFEST_2_PUBLISHED,
            "manifest-2.json is 0.4.1's"
        );

        let body = downloader
            .fetch("the legacy manifest", release::MANIFEST, 1 << 20, |_| {})
            .await
            .expect("manifest.json");
        let legacy = Manifest::parse(&body).expect("a readable manifest.json");
        let names: Vec<&str> = legacy.indexes.iter().map(|p| p.name.as_str()).collect();
        assert_eq!(names, release::LEGACY_PUBLISHED, "manifest.json is 0.2.0's");

        let russian = current
            .indexes
            .iter()
            .find(|p| p.name == "kaikki-ru-Russkiy")
            .expect("kaikki-ru-Russkiy is published");
        let dir = DataDir::new("live");
        let path = downloader
            .install(russian, &dir.data(), |_| {})
            .await
            .expect("kaikki-ru-Russkiy installs");
        let index = Index::open(&path).expect("the installed index opens");
        let article = index
            .find("собака")
            .expect("find")
            .expect("собака has an article");
        assert!(!article.senses.is_empty(), "собака has senses");
    }
}
