//! The controller contract shared by the Linux and macOS shells.

use addict_core::failure::login_item::LoginItemShown;

use super::*;

pub(super) fn linux_platform() -> Platform {
    let install_hint = |code| InstallHint {
        engine: Some(format!(
            "sudo dnf install tesseract tesseract-langpack-{code}"
        )),
        data: Some(format!("sudo dnf install tesseract-langpack-{code}")),
    };
    Platform {
        name: "Linux".into(),
        first_run: FirstRunWording {
            shortcuts_body: "They work in every app.".into(),
            read_fallback: "the Selection or clipboard shortcut".into(),
            capture_fallback: "the Screen region shortcut".into(),
            permission_note: None,
            home: "Addict lives in the tray.".into(),
        },
        read_before_show: false,
        has_capture: true,
        ocr_languages: Language::ALL.to_vec(),
        install_hints: InstallHints {
            en: install_hint("eng"),
            es: install_hint("spa"),
            ca: install_hint("cat"),
            ru: install_hint("rus"),
        },
        shortcut_names: ShortcutNames {
            back: "Alt+Left".into(),
            forward: "Alt+Right".into(),
        },
        key_store_hint: None,
        shortcuts_hint: None,
        key_location_hint: "Set an absolute XDG_CONFIG_HOME or HOME to locate addict/deepl.key."
            .into(),
    }
}

pub(super) fn mac_platform() -> Platform {
    Platform {
        name: "macOS".into(),
        first_run: FirstRunWording {
            shortcuts_body: "They work in every app. Keep these or click one and press new keys.".into(),
            permission_note: Some("The first time, macOS asks to allow Addict: Accessibility for reading the selection, Screen Recording for reading an area. Addict reads only what you select or draw, on this Mac.".into()),
            home: "Addict lives in the menu bar.".into(),
            ..linux_platform().first_run
        },
        read_before_show: true,
        has_capture: true,
        ocr_languages: Language::ALL.to_vec(),
        install_hints: InstallHints {
            ca: InstallHint {
                engine: None,
                data: Some("Install Catalan data in the app.".into()),
            },
            ..InstallHints::default()
        },
        shortcut_names: ShortcutNames {
            back: "⌥←".into(),
            forward: "⌥→".into(),
        },
        key_store_hint: None,
        shortcuts_hint: None,
        key_location_hint: "Find the DeepL key in Keychain.".into(),
    }
}

pub(super) fn linux_facts() -> StartFacts {
    StartFacts {
        key: None,
        recording: false,
        release: String::new(),
        permissions: Permissions {
            accessibility: Permission::Granted,
            screen_recording: Permission::Granted,
        },
        login_item: None,
        bindings: None,
        interface: Default::default(),
    }
}

impl FakeShell {
    fn with_contract(dirs: Dirs, platform: Platform, facts: StartFacts) -> Self {
        let (send, renders) = mpsc::channel();
        let controller = start(dirs, platform, facts, move |view, effects| {
            send.send((view, effects)).unwrap();
        })
        .unwrap();
        Self {
            controller,
            renders,
            revision: 0,
        }
    }

    pub(super) fn contract_ready(platform: Platform) -> (Self, ViewState) {
        let mut shell = Self::with_contract(Dirs::default(), platform, linux_facts());
        let view =
            shell.wait_for(|view| view.downloads.indexes.is_some() && view.settings.languages_read);
        (shell, view)
    }
}

#[test]
fn linux_start_keeps_the_initial_snapshot_and_reports_granted_permissions() {
    let mut shell = FakeShell::with_contract(Dirs::default(), linux_platform(), linux_facts());
    let (view, effects) = shell.next();
    assert!(effects.is_empty());
    assert_eq!(
        view,
        ViewState {
            revision: 1,
            permissions: linux_facts().permissions,
            back_tooltip: "Back (Alt+Left)".into(),
            forward_tooltip: "Forward (Alt+Right)".into(),
            key_location: KeyLocation::Hint(linux_platform().key_location_hint),
            ..ViewState::default()
        }
    );

    let temp = super::downloads::TestDir::new();
    let config = temp.dirs().config;
    let key_file = config.as_ref().unwrap().join("deepl.key");
    let mut shell = FakeShell::with_contract(
        Dirs {
            config,
            ..Dirs::default()
        },
        linux_platform(),
        linux_facts(),
    );
    assert_eq!(shell.next().0.key_location, KeyLocation::File(key_file));
}

#[test]
fn known_os_state_is_in_the_first_settings_snapshot() {
    let bindings = Bindings {
        clipboard: Some("⌘⇧R".into()),
        screenshot: Some("⌘⇧S".into()),
    };
    let shown = LoginItemShown {
        on: true,
        legacy: false,
    };
    let mut shell = FakeShell::with_contract(
        Dirs::default(),
        mac_platform(),
        StartFacts {
            login_item: Some(shown),
            bindings: Some(bindings.clone()),
            ..linux_facts()
        },
    );
    let (first, effects) = shell.next();
    assert_eq!(first.revision, 1);
    assert!(effects.is_empty());
    assert!(first.settings.login_on);
    assert!(first.settings.login_confirmed);
    assert!(first.settings.login_sensitive);
    assert_eq!(first.settings.binding, addict_engine::view::Binding::Bound);
    assert_eq!(first.settings.bindings, bindings);

    let (mut reported, _) = FakeShell::contract_ready(mac_platform());
    reported.dispatch(Event::LoginItemRead {
        shown: Some(shown),
        runner_missing: false,
    });
    reported.next();
    reported.dispatch(Event::ShortcutChanged(ShortcutState::Bound(bindings)));
    let (after, _) = reported.next();
    assert_eq!(first.settings.login_on, after.settings.login_on);
    assert_eq!(
        first.settings.login_confirmed,
        after.settings.login_confirmed
    );
    assert_eq!(
        first.settings.login_sensitive,
        after.settings.login_sensitive
    );
    assert_eq!(first.settings.login_line, after.settings.login_line);
    assert_eq!(first.settings.binding, after.settings.binding);
    assert_eq!(first.settings.bindings, after.settings.bindings);
}

#[test]
fn permissions_change_only_the_snapshot() {
    let (mut shell, before) = FakeShell::contract_ready(mac_platform());
    let permissions = Permissions {
        accessibility: Permission::Denied,
        screen_recording: Permission::NotDetermined,
    };
    shell.dispatch(Event::PermissionChanged(permissions));
    let (after, effects) = shell.next();
    assert!(effects.is_empty());
    assert_eq!(
        after,
        ViewState {
            revision: before.revision + 1,
            permissions,
            ..before
        }
    );
}

#[test]
fn wake_only_advances_the_revision() {
    let (mut shell, before) = FakeShell::contract_ready(mac_platform());
    shell.dispatch(Event::Woke);
    let (after, effects) = shell.next();
    assert!(effects.is_empty());
    assert_eq!(
        after,
        ViewState {
            revision: before.revision + 1,
            ..before
        }
    );
}

fn press_capture(shell: &FakeShell) {
    shell.dispatch(Event::CapturePressed {
        activation_token: None,
    });
}

fn fail_ocr(shell: &mut FakeShell, failure: OcrFailure) -> ViewState {
    press_capture(shell);
    let (_, effects) = shell.next();
    let [Effect::CaptureArea { id, .. }] = effects.as_slice() else {
        panic!("expected capture, got {effects:?}");
    };
    shell.dispatch(Event::AreaCaptured {
        id: *id,
        result: Ok(ImageRef::new(())),
        capture_ms: None,
    });
    let (_, effects) = shell.next();
    let [Effect::PresentCapture { .. }, Effect::Recognize { id, .. }] = effects.as_slice() else {
        panic!("expected recognition, got {effects:?}");
    };
    shell.dispatch(Event::TextRecognized {
        id: *id,
        result: Err(Ended::Shell(failure)),
        timing: Timing::default(),
    });
    shell.next().0
}

#[test]
fn copy_writes_the_displayed_install_hint_only_while_it_is_shown() {
    let (mut shell, _) = FakeShell::contract_ready(linux_platform());
    shell.quiet(Event::CopyPressed);
    let view = fail_ocr(&mut shell, OcrFailure::EngineMissing);
    let text = "sudo dnf install tesseract tesseract-langpack-eng";
    assert_eq!(view.source_copy.as_deref(), Some(text));
    assert_eq!(
        view.source_failure.as_deref(),
        Some(
            "Tesseract is not installed. Install it with: sudo dnf install tesseract tesseract-langpack-eng"
        )
    );
    shell.dispatch(Event::CopyPressed);
    assert_eq!(
        shell.next().1,
        [Effect::WriteClipboard { text: text.into() }]
    );
    shell.dispatch(Event::FieldCleared);
    assert!(shell.next().0.source_copy.is_none());
    shell.quiet(Event::CopyPressed);
}

#[test]
fn only_http_and_https_links_open() {
    let (mut shell, _) = FakeShell::contract_ready(linux_platform());
    for url in [
        "http://example.com/",
        "https://example.com/",
        "HTTPS://example.com/",
    ] {
        shell.dispatch(Event::OpenPressed { url: url.into() });
        assert_eq!(shell.next().1, [Effect::OpenUrl { url: url.into() }]);
    }
    for url in [
        "file:///tmp/a",
        "mailto:user@example.com",
        "https.example.com",
        "https+custom://host/",
    ] {
        shell.quiet(Event::OpenPressed { url: url.into() });
    }
}

#[test]
fn dismissal_hides_the_panel_and_close_needs_no_effect() {
    let (mut shell, _) = FakeShell::contract_ready(linux_platform());
    shell.dispatch(Event::DismissPressed);
    assert_eq!(shell.next().1, [Effect::HidePanel]);
    shell.quiet(Event::PanelClosed);
}

#[test]
fn platforms_without_capture_disable_the_control_and_ignore_the_press() {
    let (mut shell, view) = FakeShell::contract_ready(Platform {
        has_capture: false,
        ..linux_platform()
    });
    assert!(!view.capture_sensitive);
    shell.quiet(Event::CapturePressed {
        activation_token: None,
    });
}

#[test]
fn unoffered_language_says_which_data_is_missing_without_capturing() {
    let (mut shell, _) = FakeShell::contract_ready(Platform {
        ocr_languages: vec![Language::En],
        ..mac_platform()
    });
    shell.dispatch(Event::ReadingChosen(Language::Ca));
    shell.wait_for(|view| view.settings.reading == Language::Ca);
    press_capture(&shell);
    let (view, effects) = shell.next();
    assert!(matches!(
        effects.as_slice(),
        [Effect::PresentCapture { retry: true, .. }]
    ));
    assert!(view.capture_sensitive);
    assert_eq!(
        view.source_failure.as_deref(),
        Some(
            "Catalan OCR data is not installed. Install it with: Install Catalan data in the app."
        )
    );
    assert_eq!(
        view.source_copy.as_deref(),
        Some("Install Catalan data in the app.")
    );
}

#[test]
fn identical_ocr_events_only_vary_the_platform_wording() {
    let (mut linux, _) = FakeShell::contract_ready(linux_platform());
    let (mut mac, _) = FakeShell::contract_ready(mac_platform());
    for shell in [&mut linux, &mut mac] {
        shell.dispatch(Event::ReadingChosen(Language::Ca));
        shell.wait_for(|view| view.settings.reading == Language::Ca);
    }
    let linux = fail_ocr(&mut linux, OcrFailure::LanguageMissing);
    let mac = fail_ocr(&mut mac, OcrFailure::LanguageMissing);
    assert_eq!(
        linux.source_failure.as_deref(),
        Some(
            "Catalan OCR data is not installed. Install it with: sudo dnf install tesseract-langpack-cat"
        )
    );
    assert_eq!(
        linux.source_copy.as_deref(),
        Some("sudo dnf install tesseract-langpack-cat")
    );
    assert_eq!(
        mac.source_failure.as_deref(),
        Some(
            "Catalan OCR data is not installed. Install it with: Install Catalan data in the app."
        )
    );
    assert_eq!(
        mac.source_copy.as_deref(),
        Some("Install Catalan data in the app.")
    );
    assert_eq!(
        linux.key_location,
        KeyLocation::Hint(linux_platform().key_location_hint)
    );
    assert_eq!(
        mac.key_location,
        KeyLocation::Hint(mac_platform().key_location_hint)
    );
    assert_eq!(linux.back_tooltip, "Back (Alt+Left)");
    assert_eq!(linux.forward_tooltip, "Forward (Alt+Right)");
    assert_eq!(mac.back_tooltip, "Back (⌥←)");
    assert_eq!(mac.forward_tooltip, "Forward (⌥→)");
    assert_eq!(
        mac,
        ViewState {
            source_failure: mac.source_failure.clone(),
            source_copy: mac.source_copy.clone(),
            key_location: mac.key_location.clone(),
            back_tooltip: mac.back_tooltip.clone(),
            forward_tooltip: mac.forward_tooltip.clone(),
            ..linux
        }
    );
}

#[test]
fn a_bundled_engine_or_language_has_no_command_to_copy() {
    let (mut shell, _) = FakeShell::contract_ready(mac_platform());
    for (failure, message) in [
        (OcrFailure::EngineMissing, "Tesseract is not installed."),
        (
            OcrFailure::LanguageMissing,
            "English OCR data is not installed.",
        ),
    ] {
        let view = fail_ocr(&mut shell, failure);
        assert_eq!(view.source_failure.as_deref(), Some(message));
        assert!(view.source_copy.is_none());
        shell.quiet(Event::CopyPressed);
    }
}

#[test]
fn mac_settings_use_the_platform_store_without_a_key_file() {
    use addict_deepl::key::{KeyError, Secret};

    let platform = Platform {
        key_store_hint: Some("Saved in the Keychain.".into()),
        shortcuts_hint: Some("Shortcut hint".into()),
        ..mac_platform()
    };
    let (mut shell, view) = FakeShell::contract_ready(platform);
    assert_eq!(
        view.key_location,
        KeyLocation::Hint("Saved in the Keychain.".into())
    );
    assert_eq!(
        view.settings.shortcuts_hint.as_deref(),
        Some("Shortcut hint")
    );
    shell.dispatch(Event::SaveKey(Ok(Secret::new("fixture:fx").unwrap())));
    let (_, effects) = shell.next();
    let [Effect::StoreKey { id, key }] = effects.as_slice() else {
        panic!("one store effect without a config path: {effects:?}");
    };
    shell.dispatch(Event::KeyChanged(Ok(key.clone())));
    shell.dispatch(Event::KeyStored {
        id: *id,
        result: Ok(()),
    });
    shell.wait_for(|view| view.settings.key_removable && view.settings.key_entry_clears == 1);

    shell.dispatch(Event::RemoveKeyPressed);
    let (_, effects) = shell.next();
    let [Effect::RemoveKey { id }] = effects.as_slice() else {
        panic!("one removal effect: {effects:?}");
    };
    shell.dispatch(Event::KeyChanged(Err(KeyError::Missing)));
    shell.dispatch(Event::KeyRemoved {
        id: *id,
        result: Ok(()),
    });
    shell.wait_for(|view| !view.settings.key_removable && view.settings.key_line.is_empty());
}

#[test]
fn first_run_shortcuts_follow_platform_wording_and_live_bindings() {
    use super::downloads::{TestDir, listing, stub};
    use addict_dictionary::release::Published;

    for mut platform in [linux_platform(), mac_platform()] {
        let mac = platform.name == "macOS";
        let temp = TestDir::new();
        let server = stub(vec![Published::of("oewn", b"entry")], []);
        platform.has_capture = mac;
        let (send, renders) = std::sync::mpsc::channel();
        let controller = start(
            temp.dirs(),
            platform,
            StartFacts {
                release: server.base_url(),
                ..linux_facts()
            },
            move |view, effects| {
                send.send((view, effects)).unwrap();
            },
        )
        .unwrap();
        let mut shell = FakeShell {
            controller,
            renders,
            revision: 0,
        };
        let id = listing(&mut shell).downloads.offer.unwrap().id;
        shell.dispatch(Event::OfferContinuePressed(id));
        let current = shell.wait_for(|view| {
            view.downloads.offer.as_ref().is_some_and(|offer| {
                offer.phase
                    == OfferPhase::Listing {
                        step: Some(FirstRunStep::Shortcuts),
                    }
            })
        });
        let text = current.downloads.offer.unwrap().first_run.unwrap();
        assert_eq!(
            text.shortcuts_body,
            if mac {
                "They work in every app. Keep these or click one and press new keys."
            } else {
                "They work in every app."
            }
        );
        assert_eq!(text.shortcuts.len(), if mac { 2 } else { 1 });
        assert_eq!(text.shortcuts[0].binding, "Binding the shortcut…");
        shell.dispatch(Event::ShortcutChanged(ShortcutState::Bound(Bindings {
            clipboard: Some("⌃⌥A".into()),
            screenshot: Some("⌃⌥⇧A".into()),
        })));
        let bound = shell.wait_for(|view| view.settings.bindings.clipboard.is_some());
        let text = bound.downloads.offer.unwrap().first_run.unwrap();
        assert_eq!(text.shortcuts[0].title, "Selection or clipboard");
        assert_eq!(
            text.shortcuts[0].description,
            "Reads the selected text, or the copied text"
        );
        assert_eq!(text.shortcuts[0].binding, "⌃⌥A");
        assert_eq!(
            text.how_it_works[0],
            "Select a word or a sentence in any app and press ⌃⌥A. The article opens here, and your app keeps its focus. Esc hides it."
        );
        if mac {
            assert_eq!(text.shortcuts[1].title, "Screen region (OCR)");
            assert_eq!(
                text.shortcuts[1].description,
                "Reads text from an area you draw"
            );
            assert_eq!(text.shortcuts[1].binding, "⌃⌥⇧A");
            assert_eq!(
                text.how_it_works[1],
                "Press ⌃⌥⇧A and draw a rectangle to read text from images, videos or PDFs."
            );
            assert_eq!(
                text.how_it_works[2],
                "The first time, macOS asks to allow Addict: Accessibility for reading the selection, Screen Recording for reading an area. Addict reads only what you select or draw, on this Mac."
            );
            assert_eq!(
                text.ready_line,
                "Addict lives in the menu bar. Press ⌃⌥A on any word to start."
            );
        } else {
            assert_eq!(text.how_it_works.len(), 1);
        }
    }
}
