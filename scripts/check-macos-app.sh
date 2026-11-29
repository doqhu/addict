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
