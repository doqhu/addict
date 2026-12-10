# Releasing the app

Merging the release pull request of
[release-please](https://github.com/googleapis/release-please) tags the
release `vX.Y.Z` and creates its GitHub Release as a draft. The config sets
`draft: true` and `force-tag-creation: true`: draft releases alone do not
create tags, so explicit tag creation is needed to start the workflow
`.github/workflows/release.yml`. It builds and checks the assets, attaches
them to the draft, then publishes it. With immutable releases enabled,
publication locks the assets; every upload must finish first. This page says
what that run does and what the maintainer does when it fails. The dictionary
indexes have their own data release, `indexes-v<N>`, in the separate
repository `doqhu/addict-indexes`, which [index-release.md](index-release.md)
describes; this workflow never touches it. The frozen `indexes-v3` release of
this repository, which apps 0.2.x and 0.4.x read, is never touched either.

## A tag run

- **Trigger:** only a tag that matches `v[0-9]+.[0-9]+.[0-9]+`, such as
  `v0.2.0`. `indexes-v3`, `v0.2.0-rc1` or `v1.2` start no run, and no tag
  starts CI (`ci.yml` runs on pull requests, pushes to `main` and manual runs
  only). A guard
  job checks the tag again with `scripts/release-ref.sh`, and checks that it
  is `v` followed by the version in `Cargo.toml`.
- **Checks:** the run calls `ci.yml`, so every CI job runs on the tag's
  commit; they report as `ci / test`, `ci / flatpak` and so on.
- **Source tarball:** the job `source` runs `scripts/release-source.sh`,
  which builds the tarball of the tag's tree with the crates vendored and
  checks that cargo resolves it offline (see below). It has
  `contents: read` only.
- **Mac app:** `mac-app` checks the built app's version and its Sparkle
  settings, signs, notarizes and staples the universal app, zips it and
  writes the signed Sparkle feed `appcast.xml` for that zip, then packages
  the app as a DMG that it signs, notarizes and staples too.
  `mac-gatekeeper` verifies the downloaded artifact, the DMG included,
  before upload can run.
- **Upload:** only when every job passed. The upload job takes the DMG and
  the zip that the run's `mac-app` built and `mac-gatekeeper` checked, the
  feed that `mac-app` wrote and checked in `scripts/release-macos.sh`
  (`mac-gatekeeper` does not read it), the Flatpak
  bundle that the run's `flatpak` job built and linted, the source tarball
  that the run's `source` job built and checked, and the handoff that the
  run's `appimage` job built and checked, with no second build.
  `scripts/release-appimage-assets.sh` checks the handoff again and writes
  the AppImage assets, and `scripts/release-upload.sh` uploads everything to
  the draft Release of the tag, then publishes it only after every upload
  succeeds. Published releases are refused before any mutation. It is the
  only job with `contents: write`.
- **One run at a time:** a run on the same tag waits for the running one.
  GitHub keeps only one waiting run per group: a newer waiting run cancels
  an older one.
- **Missing Release:** release-please creates the tag before creating the
  draft. By the time the builds finish, the draft should exist. If draft
  creation failed and the upload job finds no Release for the tag, it fails
  with a message that names the tag, and creates nothing. Restore the draft
  for that existing tag with the correct release notes before retrying.

## The assets

The Mac app:

- `Addict-<version>.dmg`, such as `Addict-0.6.0.dmg`: the universal app
  (arm64 and x86_64, macOS 15.2 or later) and a link to `/Applications`.
  The DMG and the app inside are each signed with Developer ID, notarized
  and stapled, so the first open passes Gatekeeper even offline.
- `Addict-<version>.dmg.sha256`: its SHA-256, in the format of `shasum -a
  256` and `sha256sum`. Check a download with

  ```sh
  shasum -a 256 -c Addict-0.6.0.dmg.sha256
  ```

- `Addict-<version>-macos-universal.zip`: the same stapled app, zipped with
  `ditto`. It is the update archive the app's updater downloads.
- `Addict-<version>-macos-universal.zip.sha256`: its SHA-256, in the same
  format.
- `appcast.xml`: the Sparkle feed. Its one item offers
  `https://github.com/doqhu/addict/releases/download/<release>/Addict-<version>-macos-universal.zip`
  with the zip's EdDSA signature, and the feed itself is signed. The app
  reads `https://github.com/doqhu/addict/releases/latest/download/appcast.xml`,
  so the latest published release's feed is the one every installed copy
  sees (see [Sparkle updates](#sparkle-updates)).

The upload job checks the DMG and the zip against their `.sha256` before any
upload, and uploads the DMG, its checksum, the zip, its checksum and
`appcast.xml` first.

The Flatpak bundle:

- `Addict-<version>-x86_64.flatpak`: the Flatpak bundle of the app, with the
  version from `Cargo.toml`, such as `Addict-0.2.0-x86_64.flatpak`.
- `Addict-<version>-x86_64.flatpak.sha256`: its SHA-256, in the format of
  `sha256sum`. Check a download with

  ```sh
  sha256sum --check Addict-0.2.0-x86_64.flatpak.sha256
  ```

The source tarball:

- `addict-<version>-vendored.tar.xz`, such as
  `addict-0.2.0-vendored.tar.xz`: the Linux workspace from the tag's commit
  (`git archive`), with its pinned crates in `vendor/` (`cargo vendor
  --locked`) and a `.cargo/config.toml` that replaces crates.io with
  `directory = "vendor"`, relative to the tree. Everything is
  under one top directory, `addict-<version>/`. 0.1.1's is 28 MB.
- `addict-<version>-vendored.tar.xz.sha256`: its SHA-256, in the format of
  `sha256sum`.

Its URL is the input of the Flathub manifest, as an `archive` source with
its `sha256` and no `cargo-sources.json`:

```text
https://github.com/doqhu/addict/releases/download/v<version>/addict-<version>-vendored.tar.xz
```

With the same cargo, GNU tar and xz, the same commit gives the same bytes:
the names are sorted, every mtime is the commit time, every owner is 0, and
xz runs on one thread. A retry while the release is still a draft can
replace the asset with identical bytes as long as the runner image has the
same versions of those tools; they are not pinned, and a later run on a
newer image may give other bytes. Published assets are never replaced. The
upload job checks the tarball against its `.sha256` before any upload. Before
the upload job gets it, `scripts/release-source.sh` unpacks it and runs
`cargo metadata --offline --locked` in it with an empty `CARGO_HOME`; a
failure uploads nothing. It refuses a `Cargo.lock` with a source other than
crates.io (a git dependency), and a tree that already has
`.cargo/config.toml`, `.cargo/config` or `vendor/`, naming the reason.

To check it and build from it with no network (cargo reads the project's
`.cargo/config.toml` whatever `CARGO_HOME` is; flatpak-builder's `archive`
source strips the top directory, and the configuration still applies):

```sh
sha256sum --check --strict addict-0.2.0-vendored.tar.xz.sha256
tar -xJf addict-0.2.0-vendored.tar.xz
cd addict-0.2.0
CARGO_HOME=$(mktemp -d) cargo build --offline --locked --release -p addict-app
```

To build it locally, from a clean checkout of the commit (`cargo vendor`
needs the network):

```sh
scripts/release-source.sh 0.2.0 "$(mktemp -d)"
```

The AppImage, with `NAME` standing for `Addict-<version>-x86_64.AppImage`:

- `NAME`: the AppImage, such as `Addict-0.2.0-x86_64.AppImage`.
- `NAME.sha256`: its SHA-256, in the format of `sha256sum`.
- `NAME.build.txt`, `NAME.inputs.lock.json`, `NAME.rpms.txt`,
  `NAME.layout.txt`, `NAME.notices.json`, `NAME.components.sha256`: the
  metadata of the build, under their names in the handoff (see
  [appimage-build.md](appimage-build.md)). `.notices.json` is the inventory
  of components, licences and corresponding sources.
- `NAME.sources.tar.00`, `NAME.sources.tar.01`, ...: the corresponding
  sources of the GPL and LGPL components and the rest, as one tar of the
  directory `NAME.sources/` split into parts of at most 1.9 GiB, since a
  GitHub asset must be under 2 GiB. 0.1.1's set is 195 sources, 2.5 GiB, in
  two parts.
- `NAME.sources.tar.sha256`: the SHA-256 of each part.

Every asset name uses only `A-Za-z0-9._-`, so GitHub renames none. Before
any upload, `scripts/release-appimage-assets.sh` checks the handoff tar
against its checksum, the image against its `.sha256`, every source against
`SHA256SUMS`, and the source names against the inventory in
`NAME.notices.json`, and that each asset is under 2 GiB; any failure names
the file and uploads nothing. The image and its checksum are uploaded last,
one file at a time, so a failed run never leaves the image on a Release
without its sources.

To check the image and reassemble and check the source set, in the
directory of the downloaded assets:

```sh
sha256sum --check --strict Addict-0.2.0-x86_64.AppImage.sha256
sha256sum --check --strict Addict-0.2.0-x86_64.AppImage.sources.tar.sha256
cat Addict-0.2.0-x86_64.AppImage.sources.tar.[0-9][0-9] | tar -x
cd Addict-0.2.0-x86_64.AppImage.sources
sha256sum --check --strict SHA256SUMS
```

While the release is a draft, an upload replaces an asset of the same
name, so an interrupted upload can be retried. A run against an already
published release fails before uploading anything.

## The macOS workflow artifact

Tag runs and dry runs both build the universal `Addict.app` (arm64 and
x86_64, minimum macOS 15.2, bundle ID `io.github.doqhu.Addict`). On
`macos-26` with Xcode 26.3, `mac-app` signs the unsandboxed app with a
Developer ID Application identity, hardened runtime and a secure timestamp.

The app's Info.plist is `macos/Addict/Info.plist`, written by hand
(`GENERATE_INFOPLIST_FILE = NO`): a generated one takes both version fields
from `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` and drops them when
those are empty, whatever the file says. It holds the keys Xcode used to
generate, `LSUIElement` among them, with build-setting variables where they
apply.
`CFBundleShortVersionString` and `CFBundleVersion` are both the workspace
version, such as `0.6.0`: release-please writes both lines, marked
`x-release-please-version`, in the release pull request, as it writes
`Cargo.toml`. The build number equals the version because releases rise
monotonically and Apple accepts up to three period-separated integers.
About shows the same version. Right after `xcodebuild`, the script reads
both fields from the built app; a field that is missing or differs from
the release version stops the job with an error that names the field and
both values, before any signing.

Xcode builds the app ad hoc, then `codesign` re-signs the embedded frameworks
and resource bundles before the app and checks the team ID. Inside
`Sparkle.framework`, which SwiftPM delivers signed ad hoc, it re-signs the
two XPC services (the Downloader keeps its entitlements), `Updater.app` and
`Autoupdate` before the framework itself. It submits a zip
to Apple's notary service, staples the ticket to the app and archives it
again. Then it copies the stapled app and a link to `/Applications` into
`Addict-<version>.dmg` (`hdiutil`, HFS+, compressed), signs the DMG with the
same identity and keychain, submits it to the notary service, staples it,
and checks it with `scripts/check-macos-dmg.sh`. A rejected DMG prints the
submission log and stops like a rejected app. The workflow artifact
`Addict-<version>-macos-universal` retains the zip, the DMG, their
`.sha256` files and `appcast.xml` for seven days. Download it from the
workflow run in Actions. All five are also release assets.

On a fresh runner, `mac-gatekeeper` downloads the artifact and checks both
checksums. It unpacks the zip, sets the quarantine attribute and checks the
two slices, the code signature and entitlements, the stapled ticket and the
Gatekeeper assessment. It then sets the quarantine attribute on the DMG and
runs `scripts/check-macos-dmg.sh`: the DMG's stapled ticket, its Gatekeeper
assessment (`spctl --assess --type open --context
context:primary-signature`), then it attaches the DMG read-only, copies the
app out, quarantines it and runs every app check on it. Any failure names
the DMG or the app. A successful dry run shows a valid staple and
`source=Notarized Developer ID` three times in that job's log: for the app,
the DMG and the app inside the DMG. Both Mac jobs must pass before any asset
can be attached to the draft GitHub Release.

### Signing and notarization secrets

The Apple Developer Account Holder creates a Developer ID Application
certificate for the release team. In Keychain Access on the Mac with the
matching private key, export the identity as a password-protected `.p12`.
[Apple's Developer ID documentation](https://developer.apple.com/developer-id/)

In App Store Connect, open **Users and Access → Integrations → App Store
Connect API → Team Keys** and generate a team API key with **Developer**
access. Download its `.p8` file and record the Key ID and Issuer ID.
[Apple's App Store Connect API instructions](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api/)

Add these seven repository secrets under **Settings → Secrets and variables
→ Actions** in GitHub:

| Secret | Value |
| --- | --- |
| `MACOS_DEVELOPER_ID_P12` | Base64 of the exported `.p12`, for example from `base64 -i DeveloperID.p12` on macOS |
| `MACOS_DEVELOPER_ID_P12_PASSWORD` | Password chosen at export |
| `MACOS_TEAM_ID` | Team ID from the Apple Developer account |
| `ASC_KEY_ID` | App Store Connect Key ID |
| `ASC_ISSUER_ID` | App Store Connect Issuer ID |
| `ASC_KEY_P8` | Complete text of the downloaded `.p8`, including the header and footer |
| `SPARKLE_ED_PRIVATE_KEY` | The exported Sparkle EdDSA private key (see [Sparkle updates](#sparkle-updates)) |

Export the **Developer ID Application** identity, not an Apple Development
or Apple Distribution one. In Keychain Access, expand the certificate to
check that its private key is beneath it before exporting.

`mac-app` reports any missing secret by name before checking out or
building. It stops if
the `.p12` has no Developer ID Application certificate with its private key.
If Apple rejects notarization, the job prints the submission log and stops
before stapling or uploading an artifact. The job cleans up the temporary
keychain and key files even on failure.

### Sparkle updates

The app updates itself with [Sparkle](https://sparkle-project.org) 2.10.1,
pinned exactly in the Xcode project (`Package.resolved` is committed). Its
`Info.plist` fixes the feed (`SUFeedURL`, the latest release's
`appcast.xml`), requires a signed feed (`SURequireSignedFeed`), turns
scheduled checks on without Sparkle's permission prompt
(`SUEnableAutomaticChecks`) and holds the EdDSA public key
(`SUPublicEDKey`). A scheduled check that finds an update opens no window:
it puts a dot on the menu-bar icon and shows **Update available…** last in
the status menu. A product build ignores any feed URL in the user defaults
or the environment.

The key pair is made once, by a person, on a Mac; the private key never
enters the repository, a log or a command line:

1. Resolve the package once (any Xcode build of the app does), then run
   Sparkle's tool from the derived data, for example
   `target/macos-app/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys`.
   It stores a new private key in the login keychain and prints the public
   key. If that keychain already holds a Sparkle key for another app, add
   `--account addict` here and in step 3, so Addict gets its own pair.
2. Paste the public key into `macos/Addict/Info.plist` as the
   `SUPublicEDKey` string, replacing the empty one, and merge it through a
   pull request.
3. Export the private key with `generate_keys -x sparkle-private-key.txt`,
   paste the file's content into the repository secret
   `SPARKLE_ED_PRIVATE_KEY`, then delete the file. Keep the keychain item as
   the backup: a lost key means no installed copy accepts another update.

The credential step writes the secret to `$RUNNER_TEMP/addict-sparkle.key`
with mode 600, and the last step of `mac-app` removes it even on failure.
`scripts/release-macos.sh` then, in both modes, refuses an app whose
`Info.plist` lacks a Sparkle key or holds another feed, whose
`Sparkle.framework` is not 2.10.1, or whose binary holds
`ADDICT_UPDATE_FEED` (a test-feed build). In a signed build it also needs
`SUPublicEDKey` to be the base64 of 32 bytes, `SPARKLE_KEY_PATH` and
`RELEASE` (`v<version>` or `dry-run`). After stapling and zipping, it runs
`generate_appcast --ed-key-file -` with the key on standard input and
`--download-url-prefix https://github.com/doqhu/addict/releases/download/<release>/`
over a folder that holds only the zip. It then checks that the feed has
exactly one enclosure, that this enclosure offers exactly that URL, and that
the feed ends with the `<!-- sparkle-signatures:` comment generate_appcast
appends when it signs a feed; it does not verify the feed's own signature.
It verifies the zip's `sparkle:edSignature`
against the built app's `SUPublicEDKey` with
`scripts/verify-ed25519.swift` (CryptoKit). A secret that does not match the
public key stops the job before the DMG: shipping it would leave every user
with an app that refuses all updates. The ad-hoc build writes no feed.

For a local Xcode 26.3 build, install the Rust targets
`aarch64-apple-darwin` and `x86_64-apple-darwin`, then run:

```sh
ADDICT_MAC_UNSIGNED=1 scripts/release-macos.sh 0.6.0 "$TMPDIR/mac-release"
```

This uses ad-hoc signing and writes the zip, an unsigned DMG and their
checksums, and no feed, after checking the version fields, the Sparkle
settings, the slices, signature, hardened runtime and entitlements. The script removes its build folder on
exit; to see the version fields of the build, mount the DMG it wrote:

```sh
hdiutil attach -nobrowse -readonly -mountpoint "$TMPDIR/addict-dmg" "$TMPDIR/mac-release/Addict-0.6.0.dmg"
plutil -p "$TMPDIR/addict-dmg/Addict.app/Contents/Info.plist"
hdiutil detach "$TMPDIR/addict-dmg"
```

## When a tag run fails

A failed check or upload leaves the Release as a draft. An interrupted
upload may leave some assets on the draft; a retry replaces them before
publishing. Then:

- If the failure is not in the code (a network error, a runner problem),
  re-run the failed run in Actions (**Re-run failed jobs**). It builds the
  same commit and uploads to the same draft, then publishes after success.
  A failure to publish also leaves the completed draft retryable.
- If the fix needs a commit, merge it to `main` and ship it as the next patch
  version through the next release pull request.

A tag is never moved or deleted, and its Release is not deleted either.

The existing `v0.3.0` release was published before this fix and is immutable
with no uploaded assets. Re-running its old workflow cannot repair it, and
a rerun uses the workflow from its original commit. Ship the fix and app
assets through the next patch release. Its successful build artifacts remain
available from run `44132391755` until their retention expires; these are
workflow artifacts, not published release assets.

## The dry run

Started by hand, the workflow is a dry run. It needs the workflow on `main`
first, since GitHub offers a manual start only for workflows on the default
branch. Start it on a branch that contains this workflow, one cut from or
rebased on `main` after the merge: the run uses the workflow files of that
branch, and an older branch has no `release.yml`, and its `ci.yml` cannot be
called:

```sh
gh workflow run release.yml --ref <branch>
```

A dry run runs the same guard, checks and Mac artifact jobs. Its assets
go to the draft release `dry-run`, which it creates when missing. A draft
has no tag, so a dry run never creates a tag, never publishes, and never
touches a `vX.Y.Z` or `indexes-v<N>` release. Each dry run replaces the draft's assets with its
own, the DMG, zip, feed, Flatpak, source tarball and AppImage assets above, deletes every
other asset, and records its branch, commit and run in the notes.
All dry runs, from any branch, share one concurrency group, so a dry run
waits for the running one rather than uploading over it; a newer waiting dry
run cancels an older waiting one.
If a release named `dry-run` is published rather than a draft, the dry run
refuses to upload.

To check a dry run (about 2.8 GiB to download, and as much again to
reassemble the sources):

```sh
gh release download dry-run --dir dry-run --clobber
cd dry-run
sha256sum --check Addict-*-x86_64.flatpak.sha256
flatpak install --user Addict-*-x86_64.flatpak
sha256sum --check --strict addict-*-vendored.tar.xz.sha256
ls addict-*-vendored.tar.xz  # addict-<version of Cargo.toml>-vendored.tar.xz
tar -xJf addict-*-vendored.tar.xz
(cd addict-*/ && CARGO_HOME=$(mktemp -d) cargo build --offline --locked -p addict-app)
sha256sum --check --strict Addict-*-x86_64.AppImage.sha256
sha256sum --check --strict Addict-*-x86_64.AppImage.sources.tar.sha256
cat Addict-*-x86_64.AppImage.sources.tar.[0-9][0-9] | tar -x
(cd Addict-*-x86_64.AppImage.sources && sha256sum --check --strict SHA256SUMS)
ls Addict-*-x86_64.AppImage.sources | grep -vc '^SHA256SUMS$'  # 195 for 0.1.1
chmod +x Addict-*-x86_64.AppImage && ./Addict-*-x86_64.AppImage
```

A second dry run leaves the same asset names on the draft, once each.

To check the DMG as a user gets it, on both the Intel and the Apple silicon
Mac: open the `dry-run` draft on GitHub in Safari (a draft is visible to
the repository's maintainers only), download `Addict-<version>.dmg` and its
`.sha256`, and check the checksum with `shasum -a 256 -c`. Open the DMG,
drag Addict to Applications and launch it: Gatekeeper shows no warning
beyond the usual "downloaded from the Internet" confirmation, and About
shows the version. `mac-gatekeeper`'s log of the run shows the DMG and the
app inside it as `source=Notarized Developer ID`. The draft also holds
`appcast.xml`, whose enclosure URL names the `dry-run` release and the zip,
and the zip itself. The in-app update from such a feed is checked by hand,
as `macos/Tests/README.md` describes.

To delete the draft when it is no longer needed (the next dry run creates it
again):

```sh
gh release delete dry-run --yes
```

## Tests

`scripts/release-tests.sh` runs locally and in CI's job `workflows`, with no
network and no GitHub access. It needs Python 3.11+ with PyYAML, `git` and
`xz`. It checks:

- the guard `scripts/release-ref.sh` over the tag names above;
- in the workflow files: the release trigger is exactly the tag filter
  `v[0-9]+.[0-9]+.[0-9]+`, release-please enables draft and explicit tag
  creation and tracks every workspace crate in `Cargo.lock`, CI's push has
  a branch filter and its Mac job skips Release, and the upload job needs
  `guard`, `ci`, `source`, `mac-app` and `mac-gatekeeper` with no `if:`
  (so a failed check skips it) and downloads the Mac artifact, naming the
  DMG `Addict-<version>.dmg` and the zip `Addict-<version>-macos-universal.zip`,
  uploading the DMG, the zip, their checksums and `appcast.xml` before the
  Linux files. It also checks the concurrency group, that
  only upload has `contents: write`, that the source and Mac jobs have
  `contents: read`, that secret references are limited to `mac-app` and
  release-please, and that `SPARKLE_ED_PRIVATE_KEY` appears only in
  `mac-app`'s credential step, which the build reads as a file the cleanup
  step always removes;
- the `mac-app` credential step from `release.yml`, with each of the seven
  secrets empty in turn. Each failure names the missing secret before any
  signing setup and prints no secret values. With stub tools, a Developer
  ID Application identity passes, writing the Sparkle key to a file only
  the runner can read, and an Apple Development one stops with a named
  error;
- that release-please writes `macos/Addict/Info.plist` with the generic
  updater, that its `CFBundleShortVersionString` and `CFBundleVersion`
  equal the version in `Cargo.toml`, and that the release-please marker is
  on exactly those two lines, and that the file holds the Sparkle feed URL,
  `SURequireSignedFeed`, `SUEnableAutomaticChecks` and `SUPublicEDKey`;
- `scripts/release-macos.sh`, `scripts/check-macos-app.sh` and
  `scripts/check-macos-dmg.sh` on Linux with stub Apple tools; the stub DMG
  is a zip whose signing, staple and quarantine markers are extra members.
  Tag and dry runs exercise the version check, accepted notarization,
  stapling, re-signing of nested code before the app, the DMG built from
  the stapled app with a link to `/Applications`, then signed, notarized,
  stapled and checked, and the downloaded artifact's checksums, quarantine
  and Gatekeeper checks for the app, the DMG and the app inside the DMG.
  The ad-hoc build writes the zip, the DMG and their checksums and checks
  both slices and hardened runtime, with no signing or notarization. A
  built short version or build number that differs from the release, or
  is missing, stops before signing and names the field and both values.
  Rejected notarization of the app or the DMG prints the submission log and
  stops before stapling it or writing artifacts. A downloaded DMG that is
  not stapled, that Gatekeeper does not report as notarized, or that does
  not match its checksum fails before the upload. A signature from another
  team, a missing slice, missing hardened runtime or unexpected entitlement
  fails before submission and identifies the binary and the problem. The
  stub build embeds a `Sparkle.framework` with its XPC services,
  `Updater.app` and `Autoupdate`, all re-signed before the framework. A
  fake `generate_appcast` reads the key on standard input and signs the zip
  so that only the matching public key verifies it with a fake `swift`:
  tag and dry runs hand off `appcast.xml` offering the zip at the release's
  URL, and the key never appears in the output or the calls. A wrong or
  missing feed URL, signed-feed or scheduled-check key, a Sparkle version
  other than 2.10.1 and a test-feed binary each stop both modes before
  signing; an empty or malformed `SUPublicEDKey`, a missing or unreadable
  key file, a missing or wrong `RELEASE`, and a key that does not match
  `SUPublicEDKey` each stop a signed build. The ad-hoc build writes no feed;
- `scripts/release-upload.sh`, the upload job's logic, against a stub `gh`
  that keeps its releases in a temporary directory and records its calls:
  a draft version published only after the final upload, retries after upload
  and publication failures, published releases refused before mutation, dry
  runs with and without an older draft, a missing Release and an unexpected
  `gh` error; and
  with many files, one upload call per file in the order given;
- `scripts/release-source.sh` on a fixture git repository with one crate,
  with a stub `cargo` (a real `cargo vendor` needs the network) whose
  `vendor` writes one fake crate and whose `metadata` records where it ran:
  the tarball and its checksum (one top directory, owner 0 and the commit
  time on every member, no untracked file, the crate in `vendor/`, the
  relative `.cargo/config.toml`, the offline check in the unpacked tarball
  with an empty `CARGO_HOME`), the same bytes from two runs, and the
  refusals that write nothing: a git source in `Cargo.lock`, a tracked
  `.cargo/config.toml` or `.cargo/config`, a tracked `vendor/`, and a
  failing offline check; a `Cargo.lock` with the sparse crates.io index
  passes;
- `scripts/release-appimage-assets.sh` and the upload job's two AppImage
  steps, read from `release.yml`, on a small fixture handoff, the fixture
  source tarball and a fixture Mac artifact: a complete handoff (every
  asset uploaded, the DMG and its checksum first, then the zip, its checksum
  and the feed, then the Flatpak and the source tarball, the image and its
  checksum last, every name
  only `A-Za-z0-9._-` and under 2 GiB, the parts reassembling to a set that
  passes `SHA256SUMS`), refusal after publication, a dry run after an older
  one that remains unpublished, and the
  refusals that upload nothing: a source removed, a source and its
  `SHA256SUMS` line removed, a source not in the inventory, a corrupt source,
  a corrupt image, a missing metadata file, a corrupt handoff tar, a corrupt
  or missing DMG, a corrupt zip, a missing feed, and an asset too large
  under a lowered limit.
