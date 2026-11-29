# macOS contract and Intel check

Install Xcode 26.3 and the `aarch64-apple-darwin` and `x86_64-apple-darwin`
Rust targets. From the repository root, generate the bridge, build the universal
app, then run the hosted test on the Mac's native architecture.

```sh
scripts/build-xcframework.sh
xcodebuild -project macos/Addict.xcodeproj -scheme Addict -configuration Release \
  -derivedDataPath target/macos-app -arch arm64 -arch x86_64 build
xcodebuild -project macos/Addict.xcodeproj -scheme Addict \
  -destination 'platform=macOS' -parallel-testing-enabled NO test
lipo -archs macos/Bridge/Generated/AddictFFI.xcframework/macos-arm64_x86_64/libaddict_ffi.a
lipo -archs target/macos-app/Build/Products/Release/Addict.app/Contents/MacOS/Addict
```

Both `lipo` commands should list `arm64` and `x86_64`.

The hosted test copies the generated fixture into a fresh temporary profile.
To run the manual acceptance check on an Intel Mac, quit any running copy of
Addict from Activity Monitor, then use a separate fixture profile.

```sh
fixture_root=$(mktemp -d)
cargo run --locked -p addict-ffi --example macos-fixture -- "$fixture_root/profile"
ADDICT_FIXTURE_PROFILE="$fixture_root/profile" \
  target/macos-app/Build/Products/Release/Addict.app/Contents/MacOS/Addict
```

1. Open a new TextEdit document and place a caret in it.
2. Choose **Show** from Addict's menu-bar item. Confirm TextEdit stays frontmost
   and the lookup field accepts typing immediately.
3. Type `bank` and confirm the panel shows “the ground alongside a river”.
4. Press Esc, then type another word. Confirm the panel hides and TextEdit gets
   the word at the original caret without a click.

Stop the fixture app with Ctrl-C in the terminal. The fixture directory is
disposable. Record the Mac model, macOS version and result separately from CI.

## Compare the fixture on Linux and macOS

On Linux, quit the running Addict instance and generate the same disposable
fixture. The symlinks place the fixture files where the Linux shell reads them.

```sh
fixture_root=$(mktemp -d)
cargo run --locked -p addict-ffi --example macos-fixture -- "$fixture_root/profile"
for kind in config data cache; do
  mkdir -p "$fixture_root/xdg/$kind"
  ln -s "$fixture_root/profile/$kind" "$fixture_root/xdg/$kind/addict"
done
XDG_CONFIG_HOME="$fixture_root/xdg/config" \
XDG_DATA_HOME="$fixture_root/xdg/data" \
XDG_CACHE_HOME="$fixture_root/xdg/cache" \
  cargo run --locked -p addict-app --bin addict
```

- Type `bank` on both systems. Compare the headword, the offline answer
  `берег`, the translation pill `банк`, both definitions, and the
  pronunciations. Expand the other pronunciation and play the first one.
  The offline fixture recording is a short tone.
- Choose “the ground alongside a river”. Follow the `shore` synonym. Use
  Back and Forward, then repeat with ⌘[ and ⌘], a two-finger horizontal swipe,
  and mouse side buttons. Verify the history ends disable the respective
  action.
- Type `café bank ó соло́`. Click `bank` and then a word containing an accent.
  Check that the word you click is bold and that the displayed lookup follows it.
- Switch macOS between Light and Dark Appearance while the panel is open.
  Check the title bar, field, language switch, article, answer and warning colors.
- Enable VoiceOver and tab through the populated panel. Check the field,
  history buttons, current reading language, Capture, sentence words,
  pronunciation controls, sense rows and pills. Check the labels and the
  disabled, selected and expanded states. Expand pronunciations and the
  synonym sections. Tab to the revealed controls, listen to their individual
  labels, then collapse the sections and verify the controls leave the tab order.
- With the panel open over TextEdit, press Esc and type. Check that the text
  goes to the original TextEdit caret without a click.

## Check the fatal restart

In a disposable checkout, make two temporary edits to `AppDelegate.swift`.
First, copy the `private extension LookupSnapshot { func withPanelState … }`
block from the end of `macos/Tests/LookupBridgeTests.swift` to the end of the
file. The generated bridge records are immutable, so a snapshot is changed by
building a copy. Then add the following just before `panel.apply(snapshot)` in
the renderer callback. Build a Debug app and launch it with the separate
fixture profile above.

```swift
#if DEBUG
if ProcessInfo.processInfo.environment["ADDICT_FIXTURE_FATAL"] == "1", snapshot.article != nil {
    panel.apply(snapshot.withPanelState(fatal: Fatal(
        heading: "Addict encountered an error", text: "Restart Addict to continue.", restart: "Restart"
    )))
    return
}
#endif
```

Set `ADDICT_FIXTURE_FATAL=1` alongside `ADDICT_FIXTURE_PROFILE` for the first
launch. Record its PID in Activity Monitor. Choose **Show** and type `bank`.
Check that the fatal heading, message and **Restart** replace the panel body.
Press **Restart** once. Confirm the old PID exits and a new Addict process
appears. Choose **Show** in the new process and look up `bank` again. The
restart passes the fixture profile to the new process, which should show the
normal fixture article. Quit the fixture app and discard the temporary edit.

Record the comparison and Mac interaction results under the story plan's
Implementation Notes. Include the machine, macOS version and input devices
used.
