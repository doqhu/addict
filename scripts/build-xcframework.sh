#!/usr/bin/env bash
# Build the macOS bridge, its generated Swift module, the test fixture and OCR.
set -euo pipefail

cd "$(dirname "$0")/.."
root=$PWD
target=${CARGO_TARGET_DIR:-"$root/target"}
generated="$root/macos/Bridge/Generated"

if [[ $(uname -s) != Darwin ]]; then
    echo "This build requires macOS and Xcode." >&2
    exit 1
fi

export MACOSX_DEPLOYMENT_TARGET=15.2
host=$(rustc -vV | sed -n 's/^host: //p')
case "$host" in
    aarch64-apple-darwin | x86_64-apple-darwin) ;;
    *)
        echo "Unsupported Rust host: $host" >&2
        exit 1
        ;;
esac

mkdir -p "$root/macos/Bridge"
work=$(mktemp -d "$root/macos/Bridge/.build-xcframework.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/headers" "$work/Generated/Swift"

ffi_build=(cargo build --locked --release -p addict-ffi)
if [[ ${ADDICT_FFI_FEATURES:-} == fault-injection ]]; then
    ffi_build+=(--features fault-injection)
fi
for arch in aarch64-apple-darwin x86_64-apple-darwin; do
    "${ffi_build[@]}" --target "$arch" --target-dir "$target"
done
cargo build --locked -p uniffi-bindgen --target "$host" --target-dir "$target"
bindgen="$target/$host/debug/uniffi-bindgen"
metadata="$target/$host/release/libaddict_ffi.a"
config="$root/crates/addict-ffi/uniffi.toml"
"$bindgen" "$metadata" "$work/Generated/Swift" --swift-sources --metadata-no-deps --config "$config"
"$bindgen" "$metadata" "$work/headers" --headers --modulemap --module-name AddictFFI \
    --modulemap-filename module.modulemap --metadata-no-deps --config "$config"

lipo -create "$target/aarch64-apple-darwin/release/libaddict_ffi.a" \
    "$target/x86_64-apple-darwin/release/libaddict_ffi.a" -output "$work/libaddict_ffi.a"
archs=$(lipo -archs "$work/libaddict_ffi.a")
if [[ "$archs" != "arm64 x86_64" && "$archs" != "x86_64 arm64" ]]; then
    echo "Expected arm64 and x86_64 in the Rust archive, found: $archs" >&2
    exit 1
fi
xcodebuild -create-xcframework -library "$work/libaddict_ffi.a" -headers "$work/headers" \
    -output "$work/Generated/AddictFFI.xcframework"

cargo run --locked -p addict-ffi --example macos-fixture --target "$host" --target-dir "$target" -- \
    "$work/Generated/FixtureProfile"

# Keep the previous build available until all of the new outputs are ready.
rm -rf "$generated"
mv "$work/Generated" "$generated"

macos/Vendor/Tesseract/build.sh
