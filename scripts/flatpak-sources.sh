#!/usr/bin/env bash
# Regenerates the Linux workspace manifest, lock and vendor sources used by
# the offline Flatpak build. Run after changes to Cargo.toml or Cargo.lock.
# Needs flatpak-cargo-generator
# (flatpak-builder-tools) on PATH, or its path in FLATPAK_CARGO_GENERATOR.
set -euo pipefail

cd "$(dirname "$0")/.."

GENERATOR=${FLATPAK_CARGO_GENERATOR:-flatpak-cargo-generator}

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cp -a Cargo.toml Cargo.lock crates "$work/"
python3 scripts/linux-workspace.py stage "$work"
"$GENERATOR" "$work/Cargo.lock" -o "$work/cargo-sources.json"
cp -- "$work/Cargo.toml" packaging/flatpak/linux-Cargo.toml
cp -- "$work/Cargo.lock" packaging/flatpak/linux-Cargo.lock
cp -- "$work/cargo-sources.json" packaging/flatpak/cargo-sources.json
