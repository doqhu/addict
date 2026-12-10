#!/usr/bin/env bash
# Build the Release app, then notarize and package it for workflow handoff:
# the stapled app as a zip, and as Addict-<version>.dmg, itself signed,
# notarized and stapled, each with its .sha256, and the Sparkle feed
# appcast.xml that offers the zip, signed with the EdDSA key in the file
# SPARKLE_KEY_PATH, for the release RELEASE (the tag v<version> or dry-run).
# ADDICT_MAC_UNSIGNED=1 builds the zip and the DMG ad hoc, with no signing,
# notarization, Gatekeeper checks or feed.
set -euo pipefail

if [[ $# != 2 || ! ${1:-} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "usage: $0 <version> <out-dir>" >&2
    exit 2
fi

version=$1
unsigned=${ADDICT_MAC_UNSIGNED:-0}
if [[ "$unsigned" != 1 ]]; then
    for name in MACOS_SIGN_IDENTITY MACOS_TEAM_ID MACOS_KEYCHAIN ASC_KEY_PATH ASC_KEY_ID ASC_ISSUER_ID \
        SPARKLE_KEY_PATH RELEASE; do
        if [[ -z "${!name:-}" ]]; then
            printf '::error::Missing required environment variable %s\n' "$name" >&2
            exit 1
        fi
    done
    if [[ ! -s "$ASC_KEY_PATH" || ! -r "$ASC_KEY_PATH" || ! -r "$MACOS_KEYCHAIN" ]]; then
        echo "::error::ASC_KEY_PATH and MACOS_KEYCHAIN must point to readable signing files." >&2
        exit 1
    fi
    if [[ ! -s "$SPARKLE_KEY_PATH" || ! -r "$SPARKLE_KEY_PATH" ]]; then
        echo "::error::SPARKLE_KEY_PATH must point to a readable, non-empty EdDSA key file." >&2
        exit 1
    fi
    if [[ "$RELEASE" != dry-run && "$RELEASE" != "v$version" ]]; then
        printf '::error::RELEASE is %s, not v%s or dry-run.\n' "$RELEASE" "$version" >&2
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

# Sparkle: the feed, its signature requirement and scheduled checks come from
# the app's Info.plist only, and the framework is the pinned release. A build
# with the test-feed condition reads ADDICT_UPDATE_FEED and is never shipped.
sparkle_keys=(
    SUFeedURL https://github.com/doqhu/addict/releases/latest/download/appcast.xml
    SURequireSignedFeed true
    SUEnableAutomaticChecks true
)
for ((i = 0; i < ${#sparkle_keys[@]}; i += 2)); do
    key=${sparkle_keys[i]} expected=${sparkle_keys[i + 1]}
    found=$(plutil -extract "$key" raw -o - "$app/Contents/Info.plist" 2>/dev/null) || found='(missing)'
    if [[ "$found" != "$expected" ]]; then
        printf '::error::%s of the built app is %s, not %s.\n' "$key" "$found" "$expected" >&2
        exit 1
    fi
done
sparkle="$app/Contents/Frameworks/Sparkle.framework"
found=$(plutil -extract CFBundleShortVersionString raw -o - "$sparkle/Resources/Info.plist" 2>/dev/null) ||
    found='(missing)'
if [[ "$found" != 2.10.1 ]]; then
    printf '::error::The built app embeds Sparkle.framework %s, not 2.10.1.\n' "$found" >&2
    exit 1
fi
if grep -aq ADDICT_UPDATE_FEED "$app/Contents/MacOS/Addict"; then
    echo "::error::The built app reads ADDICT_UPDATE_FEED: it was built with ADDICT_TEST_FEED." >&2
    exit 1
fi
public_key=$(plutil -extract SUPublicEDKey raw -o - "$app/Contents/Info.plist" 2>/dev/null) || public_key=
if [[ "$unsigned" != 1 ]] && ! python3 -c '
import base64, binascii, sys
try:
    sys.exit(len(base64.b64decode(sys.argv[1], validate=True)) != 32)
except binascii.Error:
    sys.exit(1)' "$public_key"; then
    echo "::error::SUPublicEDKey of the built app is not the base64 of a 32-byte EdDSA public key; paste the key generate_keys prints (docs/release.md)." >&2
    exit 1
fi

if [[ "$unsigned" != 1 ]]; then
    # Xcode signs ad hoc. An identity override would also apply to SwiftPM's
    # automatically signed resource bundles, which Xcode rejects. Re-sign the
    # nested code, deepest first, then the app: frameworks, bundles and
    # libraries, and inside Sparkle.framework its XPC services (keeping the
    # Downloader's entitlements), Updater.app and Autoupdate. Directories
    # only for those, so the framework's top-level symlinks are not signed
    # twice.
    sign=(codesign --force --options runtime --timestamp --keychain "$MACOS_KEYCHAIN" --sign "$MACOS_SIGN_IDENTITY")
    while IFS= read -r -d '' nested; do
        if [[ "$nested" == *.xpc ]]; then
            "${sign[@]}" --preserve-metadata=entitlements "$nested"
        else
            "${sign[@]}" "$nested"
        fi
    done < <(find "$app/Contents" -mindepth 2 -depth \( -name '*.framework' -o -name '*.bundle' -o -name '*.dylib' \
        -o -type d \( -name '*.xpc' -o -name '*.app' \) -o -type f -path '*/Sparkle.framework/Versions/*/Autoupdate' \) -print0)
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

if [[ "$unsigned" != 1 ]]; then
    # The feed offers the stapled zip from the release's assets. With
    # SURequireSignedFeed set, generate_appcast signs both the archive and
    # the feed. The private key reaches it on standard input only.
    feed="$work/feed"
    mkdir -- "$feed"
    cp -- "$work/$zip" "$feed/"
    download="https://github.com/doqhu/addict/releases/download/$RELEASE/"
    "$work/xcode/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" --ed-key-file - \
        --download-url-prefix "$download" -o "$work/appcast.xml" "$feed" < "$SPARKLE_KEY_PATH"
    # The one enclosure's URL and EdDSA signature, tab-separated, and whether
    # the feed itself is signed.
    if ! enclosure=$(python3 - "$work/appcast.xml" <<'PY'
import sys
import xml.etree.ElementTree as tree

sparkle = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
text = open(sys.argv[1], encoding="utf-8").read()
enclosures = tree.fromstring(text).findall("./channel/item/enclosure")
if len(enclosures) != 1 or "<!-- sparkle-signatures:" not in text:
    sys.exit(1)
print("%s\t%s" % (enclosures[0].get("url", ""), enclosures[0].get(sparkle + "edSignature", "")))
PY
    ); then
        echo "::error::appcast.xml does not hold exactly one signed enclosure in a signed feed." >&2
        exit 1
    fi
    url=${enclosure%%$'\t'*} signature=${enclosure#*$'\t'}
    if [[ "$url" != "$download$zip" ]]; then
        printf '::error::appcast.xml offers %s, not %s.\n' "$url" "$download$zip" >&2
        exit 1
    fi
    # The key in CI must be the key the app trusts, or no installed copy
    # could ever accept an update.
    if ! swift scripts/verify-ed25519.swift "$public_key" "$work/$zip" "$signature"; then
        echo "::error::The signature of $zip does not verify with SUPublicEDKey of the built app: SPARKLE_ED_PRIVATE_KEY is not the key the app trusts." >&2
        exit 1
    fi
fi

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
handoff=("$work/$zip" "$work/$zip.sha256" "$work/$dmg" "$work/$dmg.sha256")
if [[ "$unsigned" != 1 ]]; then
    handoff+=("$work/appcast.xml")
fi
mv -- "${handoff[@]}" "$out/"
