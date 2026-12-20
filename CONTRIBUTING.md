# Contributing to addict

Thank you for your interest in addict. Bug reports, ideas and pull requests
are welcome.

## Reporting a problem

Open an issue on GitHub. Say what you did, what you expected and what
happened, and add:

- your distribution and its version, and your desktop (GNOME, KDE Plasma)
  with its version;
- how you installed addict: from source (with the commit) or from a
  package;
- what addict printed on the terminal, if you started it from one.

Do not paste your DeepL key, and check that a screenshot does not show it.

## Proposing a change

For anything larger than a small fix, open an issue first, so we can agree on
the change before you spend time on it. Then:

1. Fork the repository and make a branch from `main`.
2. Make the change, with tests for new behaviour.
3. Run the checks below.
4. Open a pull request that says what the change does and why.

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/):
`feat(window): …`, `fix(ocr): …`, `docs: …`, `ci: …`, with a short subject
in the imperative.

The messages also drive the releases. On every push to `main`,
[release-please](https://github.com/googleapis/release-please) keeps a release
pull request open: `fix` raises the patch version, `feat` the minor version,
and, before 1.0, a breaking change (`feat!:`) the minor version too. The pull
request sets the version in `Cargo.toml`, `Cargo.lock` and the MetaInfo, and
writes `CHANGELOG.md`, so do not edit those by hand. Merging it tags the release
and publishes it on GitHub. The tag then starts the release workflow, which
runs the CI checks and, only when they pass, attaches these assets to that
release (`<version>` is the version without the `v`; the names and checks are
in [docs/release.md](docs/release.md)):

- `Addict-<version>-x86_64.flatpak` and its `.sha256`: the Flatpak bundle;
- `Addict-<version>-x86_64.AppImage` and its `.sha256`, with the build files
  `.build.txt`, `.inputs.lock.json`, `.rpms.txt`, `.layout.txt`,
  `.notices.json` and `.components.sha256`, and the corresponding sources of
  the AppImage's components as `.sources.tar.00`, `.sources.tar.01`, ... with
  `.sources.tar.sha256`;
- `addict-<version>-vendored.tar.xz` and its `.sha256`: the tagged tree with
  its crates vendored, for building offline.

The README's install steps use these names, so change them together.

### AI-assisted contributions

Code, docs or other content written with an AI tool are welcome, if you
disclose it: add a `Co-Authored-By` trailer that names the tool or model to
each commit with such content, for example

```
Co-Authored-By: Claude <noreply@anthropic.com>
```

You are responsible for what you submit: read it, test it and be ready to
explain it. The project's own use of AI is described in
[AI-DISCLOSURE.md](AI-DISCLOSURE.md), and Flathub requires it to stay
accurate.

## Building and checking

Build addict as the [README](README.md#build-from-source) says. Before you
open a pull request, run:

```sh
scripts/check.sh
```

It runs `cargo fmt --check`, `cargo clippy` with warnings as errors, a build
of the product without the test features, all the tests, and separate checks
of `addict-engine` and `addict-controller`. The dependency guard keeps GTK
out of the shared crates and Linux adapters out of the engine and controller.
The source guards use Python 3.11 or later. They flag explicit `HOME` and
`XDG_*` reads in production Rust below the shell and `target_os` predicates
in the controller. Some tests run Tesseract, so
install it with its English and Russian data. The portal and forwarded-launch tests also
need `dbus-run-session` and `dbus-daemon` (`sudo dnf install dbus-daemon` on
Fedora). They create isolated session buses and do not use your desktop portal.

### Texts and translations

The texts of both apps are written in English in the sources, through `tr!`,
`trn!` or `msg!` in Rust and `tr` in Swift. The Spanish, Catalan and Russian
ones are in `crates/addict-core/locale`. After you add or change a text, run

```sh
cargo test -p addict-core --test catalogs -- --ignored
```

It adds the new texts to the three catalogs and removes the unused ones. Fill
in the empty entries: `scripts/check.sh` fails while one is missing. To correct
a translation, edit only its `msgstr`.

CI on GitHub runs the format and lint checks, the tests, `reuse lint`, a
secret scan of the whole history, the tests of the release trigger and upload
script (`scripts/release-tests.sh`), and builds the Flatpak and checks it with
`flatpak-builder-lint`. It also runs the guards and standalone checks via
`scripts/check.sh guard`. Run `scripts/check.sh`
locally for a product build without test features. CI runs on pull requests and pushes
to `main`. Changes limited to Markdown at the root, under `docs/` or directly
in `macos/Tests/`, and the screenshot in `docs/`, run only the secret and
license checks on pull requests and skip CI on `main`. Use "Run workflow"
on the CI workflow's Actions page for a full run on any branch.

To lint the Flatpak locally as CI and Flathub do, use the lint build and the
`flatpak-builder-lint` commands in the header of
`packaging/flatpak/io.github.doqhu.Addict.yml`, not its `--install` build.
The lint build uses `--mirror-screenshots-url` and
`--compose-url-policy=full`, as Flathub's build does; without them, the
`builddir` and `repo` lints fail on `appstream-external-screenshot-url` and
`appstream-remote-icon-not-mirrored`.

The Flatpak build has no network, so it takes the crates from
`packaging/flatpak/cargo-sources.json`. If your change touches `Cargo.lock`,
regenerate that file with `scripts/flatpak-sources.sh` (it needs
`flatpak-cargo-generator` from flatpak-builder-tools) and commit it too.
Regenerate the list of the crates' licenses the same way, with
`scripts/crate-licenses.sh` (it needs `cargo-about` 0.9.3), and commit
`packaging/licenses/crate-licenses.txt`. CI regenerates both files and fails
when either differs from the committed one.

Before you try a Flatpak you built from `packaging/flatpak`, run
`addict uninstall` and quit the running addict, as the
[README](README.md#build-from-source) says.

The experimental x86_64 AppImage has a separate pinned build and packaging
checks. See [AppImage build and isolated desktop acceptance](docs/appimage-build.md).
Its download and typed-translation desktop checks are required before claiming
that an artifact works on a target distribution.

## The workspace

- `crates/addict-core` -- the product identity and the domain types.
- `crates/addict-platform` -- the desktop adapters: portals, screen capture
  and Tesseract recognition.
- `crates/addict-dictionary` -- the dictionary index format, its reader and
  the importers of each dictionary source.
- `crates/addict-deepl` -- the DeepL client and its key file.
- `crates/addict-engine` -- the logic of the program without its widgets:
  the texts of the window, the manual path, lookups, online requests,
  downloads, the cache, the history, the evidence and the job runner. It
  must not depend on GTK, GDK, gio or glib, nor on `addict-platform`, `ashpd`,
  `zbus` or `ksni`; `scripts/check.sh` guards it, so a second frontend can
  reuse it.
- `crates/addict-controller` -- the platform-independent event loop, view
  snapshots, product deadlines and shared runner. It owns the field, offline
  lookups and their superseding, the shown result with its chosen sense or
  gloss, the definition state, and the Back/Forward history.
- `crates/addict-app` -- the `addict` program: the resident process, the
  window and the commands.

Only `addict-app` may depend on GTK.

## License

addict is licensed under the MIT License. By contributing, you agree that
your contribution is licensed under it too. `REUSE.toml` covers every file,
so a new file needs no license header. Data from another source needs its own
entry in `crates/addict-dictionary/src/sources.rs`, which `CREDITS` is
generated from. Any other file with third-party content, such as a screenshot
that shows dictionary text, needs its own annotation in `REUSE.toml`; so does
a file whose format asks for another license, such as the MetaInfo
(CC0-1.0).
