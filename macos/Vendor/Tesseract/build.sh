#!/usr/bin/env bash
# Build the static OCR library and its resources for the macOS app.
set -euo pipefail

tessdata_sha256=6dbdaf8ecc6c40f025c2648bf3b3f3fbffe073e1fd2df2047fde2e2b2f020d53

if [[ $(uname -s) != Darwin ]]; then
    echo "This build requires macOS and Xcode." >&2
    exit 1
fi
if ! command -v cmake >/dev/null; then
    echo "Building Tesseract requires cmake on PATH." >&2
    exit 1
fi

sha256() {
    shasum -a 256 "$1" | cut -d ' ' -f 1
}

script_hash=$(sha256 "$0")
cd -- "$(dirname -- "$0")"
generated="$PWD/Generated"
if [[ -f "$generated/.build-sha256" && $(cat "$generated/.build-sha256") == "$script_hash" &&
      -f "$generated/Tesseract.xcframework/macos-arm64_x86_64/libtesseract-combined.a" &&
      -f "$generated/Tesseract.xcframework/macos-arm64_x86_64/Headers/TesseractC/module.modulemap" &&
      -f "$generated/Tesseract-LICENSE.txt" && -f "$generated/Leptonica-LICENSE.txt" &&
      -f "$generated/tessdata/Latin.traineddata" &&
      $(sha256 "$generated/tessdata/Latin.traineddata") == "$tessdata_sha256" ]]; then
    echo "Tesseract XCFramework is up to date."
    exit 0
fi

work=$(mktemp -d "$PWD/.build-tesseract.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
output="$work/Generated"
module="$work/headers/TesseractC"
mkdir -p "$output/tessdata" "$module/tesseract" "$work/leptonica" "$work/tesseract"

download() {
    local url=$1 expected=$2 file=$3 actual
    curl --fail --location --silent --show-error --retry 3 "$url" -o "$file"
    actual=$(sha256 "$file")
    if [[ "$actual" != "$expected" ]]; then
        printf 'error: %s: SHA-256 mismatch (expected %s, got %s)\n' "${file##*/}" "$expected" "$actual" >&2
        exit 1
    fi
}

# Verify every input before extracting or compiling anything.
download https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/4.1.0/script/Latin.traineddata \
    "$tessdata_sha256" "$output/tessdata/Latin.traineddata"
download https://codeload.github.com/DanBloomberg/leptonica/tar.gz/refs/tags/1.87.0 \
    fa2b40c5caea96d1bb93a97486262aed8731b69ce25a84a6bf5d25323e33f631 "$work/leptonica.tar.gz"
download https://codeload.github.com/tesseract-ocr/tesseract/tar.gz/refs/tags/5.5.4 \
    a8dbf8b8c8ee427ff6ad1d99116502feaf59440af1adb893caf60a6576826cf4 "$work/tesseract.tar.gz"
tar -xzf "$work/leptonica.tar.gz" -C "$work/leptonica" --strip-components=1
tar -xzf "$work/tesseract.tar.gz" -C "$work/tesseract" --strip-components=1

jobs=$(sysctl -n hw.logicalcpu)
for arch in arm64 x86_64; do
    arch_work="$work/$arch"
    prefix="$arch_work/install"
    # CMake must probe the target CPU even when the build host is the other arch.
    flags=(-DCMAKE_SYSTEM_NAME=Darwin "-DCMAKE_SYSTEM_PROCESSOR=$arch" "-DCMAKE_OSX_ARCHITECTURES=$arch"
           -DCMAKE_OSX_DEPLOYMENT_TARGET=15.2 -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF)
    cmake -S "$work/leptonica" -B "$arch_work/leptonica" "${flags[@]}" \
        "-DCMAKE_INSTALL_PREFIX=$prefix" -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_PROG=OFF \
        -DENABLE_ZLIB=OFF -DENABLE_PNG=OFF -DENABLE_GIF=OFF -DENABLE_JPEG=OFF \
        -DENABLE_TIFF=OFF -DENABLE_WEBP=OFF -DENABLE_OPENJPEG=OFF
    cmake --build "$arch_work/leptonica" --parallel "$jobs"
    cmake --install "$arch_work/leptonica"

    # Tesseract cannot run its TIFF probe while cross-compiling. Leptonica's
    # TIFF stub returns 1 because the build above disabled TIFF.
    cmake -S "$work/tesseract" -B "$arch_work/tesseract" "${flags[@]}" \
        "-DLeptonica_DIR=$prefix/lib/cmake/leptonica" -DENABLE_NATIVE=OFF -DENABLE_CCACHE=OFF \
        -DBUILD_TRAINING_TOOLS=OFF -DDISABLE_ARCHIVE=ON -DDISABLE_CURL=ON -DDISABLE_TIFF=ON -DLEPT_TIFF_RESULT=1 \
        -DGRAPHICS_DISABLED=ON -DDISABLED_LEGACY_ENGINE=ON
    cmake --build "$arch_work/tesseract" --parallel "$jobs" --target libtesseract

    libtool -static -no_warning_for_no_symbols -o "$arch_work/libtesseract-combined.a" \
        "$arch_work/tesseract/libtesseract.a" "$prefix/lib/libleptonica.a"
done

library="$work/libtesseract-combined.a"
lipo -create "$work/arm64/libtesseract-combined.a" "$work/x86_64/libtesseract-combined.a" -output "$library"
lipo "$library" -verify_arch arm64 x86_64
# Xcode copies both static XCFrameworks' headers into the same include directory.
cp "$work/tesseract/include/tesseract/"{capi,export}.h "$module/tesseract/"
cat > "$module/module.modulemap" <<'EOF'
module TesseractC {
    header "tesseract/capi.h"
    export *
}
EOF
xcodebuild -create-xcframework -library "$library" -headers "$work/headers" \
    -output "$output/Tesseract.xcframework"
cp "$work/tesseract/LICENSE" "$output/Tesseract-LICENSE.txt"
cp "$work/leptonica/leptonica-license.txt" "$output/Leptonica-LICENSE.txt"
printf '%s\n' "$script_hash" > "$output/.build-sha256"

rm -rf -- "$generated"
mv -- "$output" "$generated"
