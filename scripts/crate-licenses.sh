#!/usr/bin/env bash
# Regenerates packaging/licenses/crate-licenses.txt from the Linux workspace: the
# licenses of the crates compiled into addict, which the Flatpak installs
# under share/licenses. Run it after every change to Cargo.lock. Needs
# cargo-about 0.9.3 (`cargo install --locked cargo-about@0.9.3`); another
# version may write a different file.
set -euo pipefail

cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cp -a Cargo.toml Cargo.lock crates "$work/"
python3 scripts/linux-workspace.py stage "$work"

# Offline after the fetch: the license texts come from the crate files alone,
# so the list depends on the Linux workspace dependency pins.
# Scope the notice to the Flatpak binary and its dependency graph.
cargo fetch --manifest-path "$work/Cargo.toml" --locked --quiet
cargo about generate --frozen \
    --manifest-path "$work/crates/addict-app/Cargo.toml" \
    --config packaging/licenses/about.toml \
    --output-file "$work/crate-licenses.txt" \
    packaging/licenses/crates.hbs
# Some crates' texts have CRLF line ends; git would store them as LF, and the
# committed file would then differ from a fresh run.
sed -i 's/\r$//' "$work/crate-licenses.txt"
python3 scripts/linux-workspace.py notices "$work/crate-licenses.txt"
cp -- "$work/crate-licenses.txt" packaging/licenses/crate-licenses.txt
