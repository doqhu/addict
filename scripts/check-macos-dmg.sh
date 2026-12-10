#!/usr/bin/env bash
# Verify the signed DMG after stapling or after downloading it: its stapled
# ticket and Gatekeeper assessment, then the app inside it, copied out with
# the quarantine attribute set, with scripts/check-macos-app.sh.
set -euo pipefail

if [[ $# != 1 ]]; then
    echo "usage: $0 <Addict.dmg>" >&2
    exit 2
fi

dmg=$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")
scripts=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
fail() {
    printf 'error: %s: %s\n' "$dmg" "$*" >&2
    exit 1
}

[[ -f "$dmg" ]] || fail "no such file"
xcrun stapler validate "$dmg" || fail "stapled ticket validation failed"
assessment=$(spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg" 2>&1) ||
    fail "Gatekeeper assessment failed: $assessment"
printf '%s\n' "$assessment"
grep -Fxq 'source=Notarized Developer ID' <<< "$assessment" ||
    fail "Gatekeeper did not report Notarized Developer ID"

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/addict-dmg.XXXXXXXX")
mount="$work/mount"
attached=0
cleanup() {
    if [[ "$attached" == 1 ]] && ! hdiutil detach -quiet "$mount"; then
        hdiutil detach -force -quiet "$mount" ||
            printf 'warning: %s: could not detach %s; it is left mounted\n' "$dmg" "$mount" >&2
    fi
    if [[ "$attached" == 0 ]] || [[ -z "$(ls -A -- "$mount" 2>/dev/null)" ]]; then
        rm -rf -- "$work"
    fi
}
trap cleanup EXIT
mkdir -- "$mount"
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$dmg" > /dev/null || fail "could not attach the image"
attached=1

[[ -d "$mount/Addict.app" ]] || fail "no Addict.app at the top of the image"
[[ -L "$mount/Applications" && "$(readlink -- "$mount/Applications")" == /Applications ]] ||
    fail "no Applications link to /Applications at the top of the image"
ditto "$mount/Addict.app" "$work/Addict.app"
xattr -w com.apple.quarantine "0081;$(printf '%x' "$(date +%s)");Addict DMG check;" "$work/Addict.app"
"$scripts/check-macos-app.sh" "$work/Addict.app" || fail "the app inside the image failed its checks"
printf '%s: stapled, notarized, and the app inside passes its checks\n' "$dmg"
