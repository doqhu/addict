# macOS contract and Intel check

Install Xcode 26.3 and the `aarch64-apple-darwin` and `x86_64-apple-darwin`
Rust targets. Put `cmake` on `PATH` to build the bundled OCR engine. On the
Intel test Mac, use `pip3 install --user cmake` and add
`$(python3 -m site --user-base)/bin` to `PATH`, including in SSH sessions.
From the repository root, generate the bridge and OCR XCFrameworks, build the
universal app, then run the hosted tests on the Mac's native architecture.

```sh
scripts/build-xcframework.sh
xcodebuild -project macos/Addict.xcodeproj -scheme Addict -configuration Release \
  -derivedDataPath target/macos-app -arch arm64 -arch x86_64 build
xcodebuild -project macos/Addict.xcodeproj -scheme Addict \
  -destination 'platform=macOS' -parallel-testing-enabled NO test
lipo -archs macos/Bridge/Generated/AddictFFI.xcframework/macos-arm64_x86_64/libaddict_ffi.a
lipo -archs macos/Vendor/Tesseract/Generated/Tesseract.xcframework/macos-arm64_x86_64/libtesseract-combined.a
lipo -archs target/macos-app/Build/Products/Release/Addict.app/Contents/MacOS/Addict
```

All three `lipo` commands should list `arm64` and `x86_64`.

The hosted tests copy the generated fixture into a fresh temporary profile.
For desktop acceptance on Intel and Apple silicon, quit any running copy of
Addict, then launch the Release app with a separate fixture profile.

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

Choose **Quit Addict** when you finish with the app. The fixture directory is
disposable. Record the Mac model, macOS version and result separately from CI.

## Check Catalan OCR on both Macs

1. Open `_bmad-output/initiative-macos-native/experiment-mac-spike-1/probe/ocr-page.html`
   in Safari. Choose Catalan in Addict, press ⌃⌥⇧A, and draw a rectangle around
   the three Catalan paragraphs. Check that the field shows `col·locar`,
   `aquarel·les`, `il·lusió`, `àvia` and `veïns` with those exact spellings.
2. Open **About Addict → Credits** and check the OCR section for Tesseract,
   Leptonica and tessdata with their licenses.
3. Check that the bundle's `Contents/Resources/tessdata` contains only
   `Latin.traineddata` from tessdata_fast 4.1.0. Run `shasum -a 256` on the
   file and compare the digest with
   `6dbdaf8ecc6c40f025c2648bf3b3f3fbffe073e1fd2df2047fde2e2b2f020d53`.
4. On Intel, repeat the Catalan capture with the signed CI build and check
   Console for library-validation errors from Addict.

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
  The offline fixture recording is a short tone. Check that the expanded
  pronunciations and synonym pills start at the left edge of the article.
- Check that the “more” chip is the last item of the headword line and of the
  synonym pills, as on Linux, and that a click anywhere on the chip, not only
  its chevron, expands and collapses.
- In the field, check ⌘A, ⌘C, ⌘X, ⌘V and ⌘Z, then ⌘⇧Z.
- With real Catalan or Spanish dictionaries installed, look up a word with a
  recording in that language, for example `tinc`. Expand the pronunciations and
  play one. It should fetch and play on both systems.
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

## Check the status menu and app lifecycle

On each Mac, use the Release app and fixture profile above.

1. Open the status menu. Confirm the order is **Show**, **Settings…**,
   **Check for Updates…**, **About Addict**, **Quit Addict**, with no
   **Update available…** item. In a build whose `SUPublicEDKey` is still
   empty, **Check for Updates…** is disabled and no Sparkle alert appears;
   with the key, it is enabled. Confirm opening the menu or About prompts
   for no permissions.
2. Open **About Addict** twice and confirm that one window comes to the front.
   Check the summary “A contextual dictionary for your desktop.”, version,
   license and repository link. In **Credits**, scroll through all sections
   and open a link in a credit. Press Esc and reopen About. On Linux, compare
   the About summary and the names, credits and licenses in each section.
   The last section, **Software** (Sparkle), is Mac-only and absent on Linux.
3. Hide the lookup panel. Open the running app from Finder, then hide the panel
   again and run the commands below. After each launch, the resident panel
   should reopen and there should be one status item. The second invocation
   should exit with status 0. Use the same fixture path in both terminals.

   ```sh
   open -n --env "ADDICT_FIXTURE_PROFILE=$fixture_root/profile" \
     target/macos-app/Build/Products/Release/Addict.app
   ADDICT_FIXTURE_PROFILE="$fixture_root/profile" \
     target/macos-app/Build/Products/Release/Addict.app/Contents/MacOS/Addict
   ```

4. Change **Settings → General → My language** and immediately choose
   **Quit Addict**. Check that the process exits within two seconds and that
   the new language is selected after relaunch with the same profile. Repeat
   a normal quit with ⌘Q while the About or Settings window is active, with
   ⌘Q while the lookup panel has the keyboard over another app, and with
   `osascript -e 'quit app "Addict"'`.

## Check the fatal restart

Use a disposable checkout and the fixture profile above. Build the bridge with
the Cargo feature and compile the app with the Swift condition that calls its
test-only entry point.

```sh
ADDICT_FFI_FEATURES=fault-injection scripts/build-xcframework.sh
xcodebuild -project macos/Addict.xcodeproj -scheme Addict -configuration Debug \
  -derivedDataPath target/macos-fault \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) ADDICT_FAULT_INJECTION' build
ADDICT_FIXTURE_PROFILE="$fixture_root/profile" ADDICT_FIXTURE_FATAL=1 \
  target/macos-fault/Build/Products/Debug/Addict.app/Contents/MacOS/Addict
```

1. Check that the panel shows the fatal heading, message and **Restart**.
   Record the PID in Activity Monitor.
2. Press **Restart** once. Confirm the old PID exits and one replacement
   Addict process and status item remain.
3. Choose **Show** and look up `bank`. The replacement should use the fixture
   profile and display the normal fixture article. Quit the fixture app.
4. Regenerate the default bridge with `scripts/build-xcframework.sh`. Confirm
   `grep -c inject_controller_panic macos/Bridge/Generated/Swift/*.swift`
   reports zero matches. Build the app without the Swift condition for the
   default Release check.

Record the Linux comparison and the Intel and Apple silicon desktop results
under the story plan's Implementation Notes. Include the machine, macOS
version and input devices used.

## Check shortcuts and permissions on both Macs

Run these checks in the desktop session on the Intel Mac and the Apple silicon
Mac. Use a disposable test account and the fixture profile above. Quit Addict
before resetting its macOS permissions and its saved request flags.

```sh
tccutil reset Accessibility io.github.doqhu.Addict
tccutil reset ScreenCapture io.github.doqhu.Addict
defaults delete io.github.doqhu.Addict AccessibilityRequested
defaults delete io.github.doqhu.Addict ScreenRecordingRequested
defaults delete io.github.doqhu.Addict KeyboardShortcuts_read
defaults delete io.github.doqhu.Addict KeyboardShortcuts_capture
```

A defaults key may already be absent on a fresh account.

1. Launch Addict. Check that no permission dialog appears and **Settings…**
   shows ⌃⌥A for **Selection or clipboard** and ⌃⌥⇧A for **Screen region
   (OCR)**. Close Settings, put the caret in TextEdit and select a word.
2. Press each shortcut. Check that the matching explainer opens over TextEdit
   and macOS displays no dialog. Press Esc on each one and type into TextEdit
   without clicking. Verify the caret receives the keys and the next shortcut
   press reopens its explainer. Resize the panel to check the illustration
   stacks under the text.
3. Press **Allow Accessibility…** once. Since macOS 27.3 the button is **Allow
   Access…** and the page is **System & App Protection Override**: see
   [Allow Read since macOS 27.3](#allow-read-since-macos-273). Check that the panel hides and the
   system permission dialog appears in front of every other window. Close that
   dialog without opening System Settings, then press Read again. While access
   is off, the panel should show **Turn on the switch next to Addict**. Press
   **Open System Settings**. The panel should hide and Accessibility should
   open. Turn the switch on. If macOS asks for a password, type it without
   clicking and check that it goes into the prompt, not into Addict. Return to
   TextEdit, select `bank` and press Read again. The panel should show the
   fixture article. Press Esc and check that TextEdit receives typing without
   a click.
4. Press **Allow Screen Recording…** once. Check that the panel hides and the
   system dialog is in front. Press Capture again and, with access still off,
   press **Open System Settings**. Check that the panel hides and Screen
   Recording opens. Enable Addict. If macOS asks for a password, type it
   without clicking and check that it goes into the prompt, not into Addict.
   Decline or defer any system restart, switch back to TextEdit and press
   Capture. Check whether the restart banner appears while preflight is still
   false. If it appears, click **Restart Addict** and verify the old process
   exits. With preflight granted, Capture should no longer show a permission
   explainer: it should open the rectangle picker. Follow the capture checks
   below.
5. In **Settings…**, record a different Read combo such as ⌃⌥B. Relaunch.
   Revoke Accessibility and verify that the old shortcut does nothing and the
   new shortcut opens the explainer with its own key symbols. Clear the
   Capture recorder and verify ⌃⌥⇧A does nothing after another launch.

Record both Macs' results under the story plan's Implementation Notes.

### Capture without Screen Recording on both Macs

Use the signed, notarized CI build on the Intel and Apple silicon Macs. Quit
Addict before resetting Screen Recording and the saved request flag.

```sh
tccutil reset ScreenCapture io.github.doqhu.Addict
defaults delete io.github.doqhu.Addict ScreenRecordingRequested
```

1. Launch Addict. Press ⌃⌥⇧A, dismiss the panel, then choose **Show** from the
   menu bar and click **Capture** in the panel. Both paths should show **Let
   Addict read an area of the screen** without a macOS dialog or an overlay.
2. Click **Allow Screen Recording…** and turn on Addict in System Settings.
   Defer the system restart if offered. Return to Addict and press Capture
   again if necessary. When macOS still requires a relaunch, verify that
   **Screen Recording is on. Restart Addict once so macOS lets it read the
   screen.** appears. Click **Restart Addict** and check that the replacement
   starts and the old process exits. When Addict sees the grant, the explainer
   should clear without opening the picker. Press Capture again and verify it
   reads text into the panel.
3. Revoke Screen Recording, return to Addict and try the shortcut and panel
   button. Both should offer **Open System Settings** for Screen Recording.
   Check for the explainer in place of the permission failure line and verify
   that no overlay or black or empty capture result appears.
4. With Screen Recording granted again, check the Spanish and Russian probe
   lines below and the [Catalan OCR checks](#check-catalan-ocr-on-both-macs) on
   both Macs, including `l·l` and `ï`. Check small text in a 1× mode on Intel.
   On the Apple silicon Mac, also run the [macOS 27 re-prompt check](#macos-27-rechecks).

Record both Macs' results under the story plan's Implementation Notes and the
macOS 27 observation in [macos-27-verdicts.md](macos-27-verdicts.md).

### Capture and Vision OCR on both Macs

With Screen Recording granted, open
[`probe/ocr-page.html`](../../_bmad-output/initiative-macos-native/experiment-mac-spike-1/probe/ocr-page.html)
in Safari. Use a profile with **My language** set to English so both Spanish
and Russian are available as reading languages.

1. Select **ES**, then press ⌃⌥⇧A over Safari and draw around the entire
   Spanish sample. Repeat with **RU** and the Russian sample. Verify that
   the panel shows the exact text, including accents and punctuation, with
   the source `screen capture (OCR)`. Check a rectangle near a display edge
   and repeat on a secondary display if available. Only the display under
   the pointer should dim. Try a rectangle that overlaps the lookup panel
   and check that Addict's window is absent from the capture.
2. Press Esc in the overlay. Verify “The capture was cancelled. Press Capture
   to try again.” A click without a drag should give the same result. Capture
   a blank area and verify “No text was recognized.”
3. On the Intel Mac, switch its built-in display to a 1× mode, for example
   1440 × 900 if available as a 1× mode. Capture the Spanish and Russian
   samples again and compare the text exactly. Restore the original mode.
4. On a fresh profile with default shortcuts, continue to the first-run
   shortcuts step. Verify the two rows show ⌃⌥A for Read and ⌃⌥⇧A for Capture,
   with “They work in every app. Keep these or click one and press new keys.”
   During a first-run download, verify the permission note says Addict asks
   from its explainer when Read or Capture is first used. Verify macOS shows
   no permission prompt during first run.

### macOS 27 rechecks

Record the Mac model, exact OS build, date, observed behavior and its effect
on the relevant epic in [macos-27-verdicts.md](macos-27-verdicts.md).

1. **Modifier restriction.** Try ⌥A, ⇧A and ⌥⇧A in a recorder, then compare
   with the two defaults. To distinguish recorder policy from OS registration,
   use a disposable Debug build, set each candidate with
   `KeyboardShortcuts.setShortcut(_:for:)`, and inspect
   `KeyboardShortcuts.isEnabled(for:)` after registering its handler. Try the
   binding from TextEdit and restore the defaults.
2. **Panel focus.** With the caret in TextEdit, open the Read explainer and
   check whether TextEdit remains the front app while the panel takes keyboard
   input. Press Esc and type at the caret. Repeat for Capture and for **Show**.
3. **Pasteboard prompt.** Follow the selection-read checks below. Compare
   confirmed-empty Read and the Telegram copy fallback with ⌘V in the focused
   lookup field.
   [Apple's pasteboard privacy documentation](https://developer.apple.com/documentation/Updates/AppKit#macOS-pasteboard-privacy)
4. **Screen Recording re-prompt.** Use a disposable Debug build with Screen
   Recording granted and capture a rectangle. Record any reminder or
   reauthorization prompt on first use, after relaunch, and on later dates.
   Record elapsed time since the initial grant and previous observation.
   A single session establishes behavior during that session.

## Allow Read since macOS 27.3

macOS keeps its Accessibility page for assistive apps. Other apps, Addict too,
are on **System & App Protection Override**, which has no switch per app.

1. Reset the permission as below, press Read and choose **Allow Access…**.
2. Press Read again. Check that the panel shows **Add Addict to the list**
   without the picture of a switch.
3. Press **Open System Settings**. Check that System & App Protection Override
   opens, and not Accessibility.
4. Click **+**, choose Addict, then **Override System Protections**, and confirm.
   Check that the names in Addict are the same as on the page, in each
   interface language that macOS has too.
5. Return to TextEdit, select `bank` and press Read. The panel should show the
   fixture article.
6. In the list, click Addict, turn off full control and allow only TextEdit.
   Check that Read still works in TextEdit. Select a word in Safari and press
   Read. The panel should show **Let Addict read in Safari**, and its steps
   should match the page. Repeat with Safari on **Ask First**: macOS should ask,
   and after you allow it the next Read should work.

## Check Read without Accessibility on both Macs

Use the signed, notarized CI build and a disposable desktop account on the
Intel and Apple silicon Macs. Install dictionaries that include the article for
`bank`. Quit Addict before resetting Accessibility and the saved request flag.

```sh
tccutil reset Accessibility io.github.doqhu.Addict
defaults delete io.github.doqhu.Addict AccessibilityRequested
```

1. Launch Addict, copy `bank` in TextEdit, select a different word and press
   Read. Check that the **Let Addict read what you select** explainer appears
   without a macOS dialog, copied text or a new article. Check for the hint
   “Until then, copy the text with ⌘C and look it up from the clipboard.”
2. Record the clipboard's change count using the command in the next section.
   Click **Look up copied text**. Check that the explainer clears, the field
   shows `bank`, and its article shows a source of `clipboard`. Check that the
   clipboard change count stays the same and that no clipboard banner appears.
3. Press Read again and choose **Allow Accessibility…**. Leave the switch off.
   Verify that **Turn on the switch next to Addict** offers the same hint and
   **Look up copied text**. With focus outside the lookup field, Return should
   activate the permission button in each state. Repeat the copied-text lookup
   in the switch state.
4. Grant Accessibility, return to TextEdit and verify Read on a selection.
   Revoke Accessibility, return to TextEdit and press Read. Check that the
   switch-state explainer returns with its hint and copied-text button.
5. Grant Accessibility again and complete the full selection-read acceptance
   list in the initiative's `acceptance-apps.md` using the signed build on each
   Mac. Record the OS build and outcomes in the story plan's Implementation Notes.

## Check selection reads on both Macs

Use the Release app, the fixture profile above and granted Accessibility on
the Intel and Apple silicon Macs. For the AX checks in steps 1–5, record
`NSPasteboard.general.changeCount` before and after Read from a terminal in
the test session. It should stay the same. Use clipboard text that differs
from the selected word for checks with a selection.

```sh
swift -e 'import AppKit; print(NSPasteboard.general.changeCount)'
```

1. Select `bank` in TextEdit, Chrome and Xcode. Press Read in each app and
   check for the fixture article. Press Esc and check that input returns to
   the original app without a click.
2. Select `bank` on a Safari page and press Read. Check for the fixture
   article and an unchanged pasteboard change count.
3. Quit Slack if it is running. With Addict already running, launch Slack,
   select `bank` on its first activation and press Read immediately. Check
   that the first press shows the fixture article.
4. Copy `bank` in TextEdit, then click to leave only a caret. Press Read and
   check that the panel shows the fixture article from the clipboard.
5. Select `bank` in a Notes checklist item. Press Read and check that the
   panel shows plain text without the `- [ ] ` prefix.
6. Put a distinctive text or image on the clipboard, then select `bank` in
   Telegram and press Read. Check that the fixture article appears and the
   original clipboard content still pastes correctly. Repeat with both an
   image and a text item on the pasteboard and compare their types before and
   after Read. The restore adds `org.nspasteboard.TransientType` to the first
   item.
7. In an app where ⌘C works but Accessibility provides neither a selection
   nor an enabled Copy menu item, select `bank` and press Read. Check that the
   article appears and the previous clipboard content survives. Record the
   app and OS build. The hosted tests exercise this path with a fake copier
   when no such app is available.
8. Select `bank` in Telegram, press Read and immediately switch to another
   app during Copy. Repeat until the switch overlaps the read. Check for
   “Nothing is selected or copied…” and verify that neither app's text nor
   the previous clipboard text appears in the lookup field. Check that the
   original clipboard content can still be pasted.
9. Put `bank` on the clipboard. In Pages, leave only a caret and press Read.
   Check for “Nothing is selected or copied…” and verify that `bank` still
   pastes afterward.
10. Repeat the Telegram and failure checks with a clipboard manager running.
    Verify that the clipboard still contains the original data and check
    whether the manager's history captured the temporary Copy or its restore.
    Record the manager and version with the observations.

Test a real selection in Word, VS Code, JetBrains, Firefox and Pages on both
Macs. Record the working step for each app and any observed quirk in the
initiative's `acceptance-apps.md`.

On macOS 27, record whether the pasteboard prompt appears on the confirmed
empty path or during the Telegram fallback. Record what happens after
allowing or denying it, including whether the clipboard is restored. Use a
direct AX selection in TextEdit as a comparison. Record the date, exact OS
build and pasteboard developer preview setting in
[macOS 27 verdicts](macos-27-verdicts.md).

## Check Settings and Keychain on both Macs

Run these steps on the Intel and Apple silicon Macs in a disposable macOS
account. Use a valid, disposable DeepL test key. The app uses the account's real
login item and Keychain even when launched with a fixture profile.

1. Open **Settings…** from the menu bar. Confirm the five tabs, General,
   Shortcuts, Dictionaries, DeepL and Updates, and the title of each
   selected tab. Check keyboard navigation and Esc. Open Settings with
   ⌘, from the lookup panel and confirm it returns to the last tab. Use **Add
   DeepL key…** from a lookup that offers it and confirm it opens DeepL. None
   of these entry points should request a permission.
2. Set **My language** to English, change **English spelling** and **Translate
   sentence at once**, then relaunch. Check all three settings persisted.
   Turn **Start at login** on in Addict. Turn it off in macOS Login Items,
   close and reopen Settings, and check the switch is off.
   Set **Interface language** to each language in turn and press the restart
   button. Check that Addict comes back by itself with the menu-bar menu, the
   panel, every Settings tab, About and the first-run window in that language,
   with no text cut off. Set it back to the system language at the end.
3. Rebind one shortcut and confirm the new key works from another app. In
   Dictionaries, cancel an import, then import a downloaded dictionary from
   a path with spaces. Check the import state and the download status line.
4. Paste the DeepL key with ⌘V, not the context menu, press Return, and
   check the secure field empties.
   Relaunch and confirm the key state is Free or Pro for the test key.
   Confirm the production item exists without printing its contents.

   ```sh
   security find-generic-password -s io.github.doqhu.Addict -a deepl-api-key
   ```

5. Check that the key is absent from the following locations. In Bash, read
   the key without echoing it or entering it into shell history. Use the
   pattern on standard input so the key does not appear in process arguments.
   Expect no matching filenames and no matching log lines. A missing path is
   fine on a clean account. Include paths under the fixture root too, if used.

   ```bash
   bash <<'EOF'
   IFS= read -rs -p 'Disposable DeepL key: ' settings_test_key </dev/tty || exit 1
   printf '\n'
   [[ -n "$settings_test_key" ]] || exit 1
   for p in "$HOME/Library/Application Support/addict" "$HOME/Library/Caches/addict" \
       "$HOME/Library/Preferences/io.github.doqhu.Addict.plist" \
       "$HOME/Library/Logs/DiagnosticReports"; do
       if [[ -e "$p" ]]; then
           printf '%s\n' "$settings_test_key" | grep -r -a -l -F -f - -- "$p"
       fi
   done
   grep -a -c -F -f <(printf '%s\n' "$settings_test_key") \
       <(log show --predicate 'process == "Addict"')
   unset settings_test_key
   EOF
   ```

6. Click **Remove key**, close and reopen Settings, then relaunch. Confirm the
   DeepL tab says there is no key and `security find-generic-password` reports
   that the item is missing.

Record the Mac model, macOS version and observations under the story plan's
Implementation Notes.

## Check updates on both Macs

These checks need the EdDSA key pair of [docs/release.md](../../docs/release.md#sparkle-updates):
its public key in `macos/Addict/Info.plist`, and its private key in the login
keychain of the Mac that writes the test feed. Use a disposable account on the
Intel and the Apple silicon Mac. Sparkle replaces the app in place, so work on
copies in `~/Applications`.

1. **Build N and N+1 with the test feed.** The compilation condition
   `ADDICT_TEST_FEED` lets the app read its feed from `ADDICT_UPDATE_FEED`;
   no release build has it, and `scripts/release-macos.sh` refuses a binary
   that holds the variable's name. Build N from this checkout:

   ```sh
   xcodebuild -project macos/Addict.xcodeproj -scheme Addict -configuration Release \
     -derivedDataPath target/macos-feed-n \
     SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) ADDICT_TEST_FEED' build
   ```

   Now raise both version lines of `macos/Addict/Info.plist` by hand to N+1
   (do not commit that edit), then build N+1, zip it as the release does and
   write the feed:

   ```sh
   xcodebuild -project macos/Addict.xcodeproj -scheme Addict -configuration Release \
     -derivedDataPath target/macos-feed-n1 \
     SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) ADDICT_TEST_FEED' build
   feed=$(mktemp -d)
   mkdir "$feed/archives"
   ditto -c -k --keepParent target/macos-feed-n1/Build/Products/Release/Addict.app \
     "$feed/archives/Addict-N1-macos-universal.zip"
   target/macos-feed-n/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast \
     --download-url-prefix "file://$feed/archives/" -o "$feed/appcast.xml" "$feed/archives"
   ditto target/macos-feed-n/Build/Products/Release/Addict.app ~/Applications/Addict.app
   ```

   `generate_appcast` reads the private key from the keychain here; add
   `--account addict` if the key was made with it. Restore the version lines
   afterwards (`git checkout macos/Addict/Info.plist`).

   Sparkle's relaunch after an install does not keep `ADDICT_UPDATE_FEED`, and
   without it the app reads the production feed. So before every check in the
   steps below, quit Addict and launch it with the test feed:

   ```sh
   ADDICT_UPDATE_FEED="file://$feed/appcast.xml" ~/Applications/Addict.app/Contents/MacOS/Addict
   ```
2. **The gentle reminder.** Quit any running Addict. Launch build N once and
   quit it, so Sparkle has seen a first launch, then make the last check look
   old, so the next launch checks at once, and launch it with the feed:

   ```sh
   ADDICT_UPDATE_FEED="file://$feed/appcast.xml" ~/Applications/Addict.app/Contents/MacOS/Addict
   # Quit Addict from its menu, then:
   defaults write io.github.doqhu.Addict SULastCheckTime -date '2020-01-01 00:00:00 +0000'
   ADDICT_UPDATE_FEED="file://$feed/appcast.xml" ~/Applications/Addict.app/Contents/MacOS/Addict
   ```

   Within a minute a dot appears on the menu-bar icon, VoiceOver reads
   "Addict, update available", and **Update available…** appears last in the
   status menu. No window opens on its own. **Settings → Updates** shows
   "Version N · Last checked today at …".
3. **Install.** Choose **Update available…**. Sparkle's window shows N+1;
   install it. Addict quits and relaunches as N+1 (About shows the version),
   and the dot and the item are gone. Quit the relaunched app and launch it
   with the test-feed command above, then choose **Check for Updates…** and
   **Check Now**: each reports that N+1 is up to date.
4. **Kept after the update.** The test-feed builds cannot show this: they are
   signed ad hoc, so macOS ties Accessibility and Screen Recording to each
   build and N+1 starts without them, and a local build has no quarantine
   flag for Gatekeeper to check. Release builds cannot read a test feed. Run
   this check on the first real update between two signed releases that both
   embed Sparkle: download release N's DMG in a browser, install it, grant
   Accessibility and Screen Recording, then choose **Check for Updates…** and
   install N+1. On the relaunched N+1, check that Gatekeeper shows no warning,
   Read still works on a selection (Accessibility kept) and Capture reads an
   area (Screen Recording kept). Run `spctl --assess --type execute --verbose=4`
   on the updated app and check for `source=Notarized Developer ID`.
5. **A tampered archive.** Quit Addict and reinstall build N
   (`rm -rf ~/Applications/Addict.app`, then the `ditto` line of step 1).
   Append a byte to the zip
   (`printf X >> "$feed/archives/Addict-N1-macos-universal.zip"`) without
   running `generate_appcast` again. Launch build N with the test-feed
   command above, then choose **Check for Updates…** and install. Sparkle must refuse the update with its own error, and build N
   keeps running.
6. **An unsigned feed.** Restore the zip and write the feed again. Remove the
   trailing `<!-- sparkle-signatures: … -->` comment from `appcast.xml`. Quit
   Addict, launch build N with the test-feed command above and choose
   **Check for Updates…**. Sparkle must refuse the feed (`SURequireSignedFeed`).
7. **The toggle.** Turn **Check for updates automatically** off and quit.
   Write the old `SULastCheckTime` again (step 2) and launch with the
   test-feed command above: no dot appears. Turn it on again.

Record both Macs' results, the versions used and the macOS builds under the
story plan's Implementation Notes.

## Check first-run dictionary setup on both Macs

Use a fresh disposable macOS account on each Mac with
`ADDICT_FIXTURE_PROFILE` unset. In an existing disposable account, quit Addict
and move `~/Library/Application Support/addict` aside before starting each
fresh-profile scenario.

1. Launch Addict and confirm **Welcome to Addict** opens at **Step 1 of 3**
   without a permission prompt. Change **My language**, press Return to
   continue, then go Back and confirm the selected language is retained.
2. Record a new Read shortcut on step 2. Check that the displayed binding
   updates and matches Settings. Continue and check that each dictionary has a
   size and the total names the chosen language and approximate download size.
3. Start downloading. Check the queue, progress, and **How it works**.
   Close the window with its red button or Esc during the download. Confirm
   that it reopens when installation ends and shows the ready page when all
   dictionaries installed. Press Return and check that the empty lookup panel
   opens without a permission prompt.
4. In a second fresh profile, choose **Not now** and relaunch. Confirm no
   first-run window or permission prompt appears. Open **Settings → Dictionaries**
   and request a download. Confirm recovery uses a single page without a step
   counter or Back and Continue.

Record the Intel and Apple silicon observations under Implementation Notes in
the story plan.
