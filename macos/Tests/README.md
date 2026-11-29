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
