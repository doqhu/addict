#!/usr/bin/env bash
# Build the Release app, then notarize and package it for workflow handoff.
set -euo pipefail

if [[ $# != 2 || ! ${1:-} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "usage: $0 <version> <out-dir>" >&2
    exit 2
fi

version=$1
unsigned=${ADDICT_MAC_UNSIGNED:-0}
if [[ "$unsigned" != 1 ]]; then
    for name in MACOS_SIGN_IDENTITY MACOS_TEAM_ID MACOS_KEYCHAIN ASC_KEY_PATH ASC_KEY_ID ASC_ISSUER_ID; do
        if [[ -z "${!name:-}" ]]; then
            printf '::error::Missing required environment variable %s\n' "$name" >&2
            exit 1
        fi
    done
    if [[ ! -s "$ASC_KEY_PATH" || ! -r "$ASC_KEY_PATH" || ! -r "$MACOS_KEYCHAIN" ]]; then
        echo "::error::ASC_KEY_PATH and MACOS_KEYCHAIN must point to readable signing files." >&2
        exit 1
    fi
fi

mkdir -p -- "$2"
out=$(cd -- "$2" && pwd)
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/addict-macos.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

scripts/build-xcframework.sh
xcodebuild -project macos/Addict.xcodeproj -scheme Addict -configuration Release \
    -derivedDataPath "$work/xcode" -arch arm64 -arch x86_64 \
    MACOSX_DEPLOYMENT_TARGET=15.2 ENABLE_HARDENED_RUNTIME=YES \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO CODE_SIGN_IDENTITY=- OTHER_CODE_SIGN_FLAGS=--timestamp=none build

app="$work/xcode/Build/Products/Release/Addict.app"
if [[ "$unsigned" != 1 ]]; then
    # Xcode signs ad hoc. An identity override would also apply to SwiftPM's
    # automatically signed resource bundles, which Xcode rejects. Re-sign the
    # nested code, deepest first, then the app.
    sign=(codesign --force --options runtime --timestamp --keychain "$MACOS_KEYCHAIN" --sign "$MACOS_SIGN_IDENTITY")
    while IFS= read -r -d '' nested; do
        "${sign[@]}" "$nested"
    done < <(find "$app/Contents" -mindepth 2 -depth \( -name '*.framework' -o -name '*.bundle' -o -name '*.dylib' \) -print0)
    "${sign[@]}" "$app"
    details=$(codesign -d --verbose=4 "$app" 2>&1)
    if ! grep -Fxq "TeamIdentifier=$MACOS_TEAM_ID" <<< "$details"; then
        echo "::error::$app is not signed by team MACOS_TEAM_ID." >&2
        exit 1
    fi
fi
# The distribution checks need a stapled ticket. Check the build before submission.
scripts/check-macos-app.sh --unsigned "$app"

if [[ "$unsigned" != 1 ]]; then
    ditto -c -k --keepParent "$app" "$work/submission.zip"
    auth=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
    response="$work/notarization.plist"
    submit_code=0
    xcrun notarytool submit "$work/submission.zip" "${auth[@]}" --wait --output-format plist \
        > "$response" || submit_code=$?
    status=$(plutil -extract status raw -o - "$response" 2>/dev/null) || status=unknown
    if [[ "$submit_code" != 0 || "$status" != Accepted ]]; then
        printf '::error::Notarization did not complete successfully (status: %s, exit: %s).\n' "$status" "$submit_code" >&2
        if id=$(plutil -extract id raw -o - "$response" 2>/dev/null); then
            if xcrun notarytool log "$id" "${auth[@]}" "$work/notarization-log.json"; then
                cat "$work/notarization-log.json" >&2
            fi
        fi
        exit 1
    fi
    echo "Notarization status: $status"
    xcrun stapler staple "$app"
    scripts/check-macos-app.sh "$app"
fi

zip="Addict-$version-macos-universal.zip"
ditto -c -k --keepParent "$app" "$work/$zip"
(cd -- "$work" && shasum -a 256 "$zip" > "$zip.sha256")
mv -- "$work/$zip" "$work/$zip.sha256" "$out/"
