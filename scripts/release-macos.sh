#!/usr/bin/env bash
# Build the Release app, then notarize and package it for workflow handoff:
# the stapled app as a zip, and as Addict-<version>.dmg, itself signed,
# notarized and stapled, each with its .sha256. ADDICT_MAC_UNSIGNED=1 builds
# both ad hoc, with no signing, notarization or Gatekeeper checks.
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
# release-please writes both version fields of macos/Addict/Info.plist; a
# build that does not carry the release version is never signed or shipped.
for key in CFBundleShortVersionString CFBundleVersion; do
    found=$(plutil -extract "$key" raw -o - "$app/Contents/Info.plist" 2>/dev/null) || found='(missing)'
    if [[ "$found" != "$version" ]]; then
        printf '::error::%s of the built app is %s, not the release version %s.\n' "$key" "$found" "$version" >&2
        exit 1
    fi
done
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

# notarize FILE: submits FILE and waits; on anything but Accepted prints the
# submission log and stops.
notarize() {
    local file=$1 name response submit_code=0 status id
    name=$(basename -- "$file")
    local -a auth=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
    response="$work/notarization-$name.plist"
    xcrun notarytool submit "$file" "${auth[@]}" --wait --output-format plist \
        > "$response" || submit_code=$?
    status=$(plutil -extract status raw -o - "$response" 2>/dev/null) || status=unknown
    if [[ "$submit_code" != 0 || "$status" != Accepted ]]; then
        printf '::error::Notarization of %s did not complete successfully (status: %s, exit: %s).\n' \
            "$name" "$status" "$submit_code" >&2
        if id=$(plutil -extract id raw -o - "$response" 2>/dev/null); then
            if xcrun notarytool log "$id" "${auth[@]}" "$work/notarization-log.json"; then
                cat "$work/notarization-log.json" >&2
            fi
        fi
        exit 1
    fi
    echo "Notarization status: $status ($name)"
}

if [[ "$unsigned" != 1 ]]; then
    ditto -c -k --keepParent "$app" "$work/submission.zip"
    notarize "$work/submission.zip"
    xcrun stapler staple "$app"
    scripts/check-macos-app.sh "$app"
fi

zip="Addict-$version-macos-universal.zip"
ditto -c -k --keepParent "$app" "$work/$zip"

# The DMG holds the stapled app and a link to /Applications. Signed, it is
# signed, notarized and stapled too, so its first open passes offline.
dmg="Addict-$version.dmg"
stage="$work/dmg"
mkdir -- "$stage"
ditto "$app" "$stage/Addict.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname Addict -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$work/$dmg"
if [[ "$unsigned" != 1 ]]; then
    codesign --timestamp --keychain "$MACOS_KEYCHAIN" --sign "$MACOS_SIGN_IDENTITY" "$work/$dmg"
    notarize "$work/$dmg"
    xcrun stapler staple "$work/$dmg"
    scripts/check-macos-dmg.sh "$work/$dmg"
fi

(cd -- "$work" && shasum -a 256 "$zip" > "$zip.sha256" && shasum -a 256 "$dmg" > "$dmg.sha256")
mv -- "$work/$zip" "$work/$zip.sha256" "$work/$dmg" "$work/$dmg.sha256" "$out/"
