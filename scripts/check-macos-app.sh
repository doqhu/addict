#!/usr/bin/env bash
# Verify the universal app before notarization or after downloading it.
set -euo pipefail

unsigned=0
if [[ ${1:-} == --unsigned ]]; then
    unsigned=1
    shift
fi
if [[ $# != 1 ]]; then
    echo "usage: $0 [--unsigned] <Addict.app>" >&2
    exit 2
fi

app=$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")
binary="$app/Contents/MacOS/Addict"
fail() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

tessdata="$app/Contents/Resources/tessdata"
latin_data="$tessdata/Latin.traineddata"
shopt -s dotglob nullglob
data_files=("$tessdata"/*)
shopt -u dotglob nullglob
if [[ ! -d "$tessdata" || -L "$tessdata" || ${#data_files[@]} != 1 ||
      ! -f "$latin_data" || -L "$latin_data" ]]; then
    fail "$tessdata: expected only Latin.traineddata"
fi
latin_sha256=$(shasum -a 256 "$latin_data" | cut -d ' ' -f 1) ||
    fail "$latin_data: could not read SHA-256"
if [[ "$latin_sha256" != 6dbdaf8ecc6c40f025c2648bf3b3f3fbffe073e1fd2df2047fde2e2b2f020d53 ]]; then
    fail "$latin_data: SHA-256 mismatch (got $latin_sha256)"
fi

archs=$(lipo -archs "$binary") || fail "$binary: could not read architecture slices"
if [[ "$archs" != "arm64 x86_64" && "$archs" != "x86_64 arm64" ]]; then
    fail "$binary: expected arm64 and x86_64, found: $archs"
fi
printf '%s: slices %s\n' "$binary" "$archs"
codesign --verify --deep --strict "$app" || fail "$binary: signature verification failed"

for arch in arm64 x86_64; do
    details=$(codesign -d --arch "$arch" --verbose=4 "$app" 2>&1) ||
        fail "$binary ($arch): could not read signature: $details"
    grep -Eq '^CodeDirectory .*flags=0x[[:xdigit:]]+\(([^)]*,)?runtime(,|\))' <<< "$details" ||
        fail "$binary ($arch): missing hardened runtime flag"
    printf '%s (%s): hardened runtime flag present\n' "$binary" "$arch"

    entitlements=$(codesign -d --arch "$arch" --entitlements - --xml "$app") ||
        fail "$binary ($arch): could not read entitlements"
    for entitlement in get-task-allow com.apple.security.get-task-allow com.apple.security.app-sandbox; do
        if grep -Fq "<key>$entitlement</key>" <<< "$entitlements"; then
            fail "$binary ($arch): unexpected entitlement $entitlement"
        fi
    done

    if [[ "$unsigned" == 0 ]]; then
        grep -q '^Authority=Developer ID Application: ' <<< "$details" ||
            fail "$binary ($arch): missing Developer ID Application authority"
        grep -q '^Timestamp=.' <<< "$details" ||
            fail "$binary ($arch): missing secure timestamp"
    fi
done

if [[ "$unsigned" == 0 ]]; then
    xcrun stapler validate "$app" || fail "$app: stapled ticket validation failed"
    assessment=$(spctl --assess --type execute --verbose=4 "$app" 2>&1) ||
        fail "$app: Gatekeeper assessment failed: $assessment"
    printf '%s\n' "$assessment"
    grep -Fxq 'source=Notarized Developer ID' <<< "$assessment" ||
        fail "$app: Gatekeeper did not report Notarized Developer ID"
fi
