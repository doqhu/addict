#[allow(dead_code)]
#[path = "../../addict-engine/src/download/stub.rs"]
mod stub;
mod support;

use std::{
    path::Path,
    sync::{Arc, mpsc},
    thread,
    time::{Duration, Instant},
};

use addict_ffi::{
    CaptureFailure, CaptureResult, ForeignImage, InputSource, Language, LookupController,
    LookupEvent, LookupRenderer, LookupSnapshot, OcrFailure, PanelEffect, Permission,
    PlatformCapabilities, ProfilePaths, ReadMode, RecognizeResult, SelectionFailure,
    SelectionResult, SelectionText, StartupFacts, Timing, WindowState,
};

type Batch = (thread::ThreadId, LookupSnapshot, Vec<PanelEffect>);
struct Renderer(mpsc::Sender<Batch>);

impl LookupRenderer for Renderer {
    fn render(&self, snapshot: LookupSnapshot, effects: Vec<PanelEffect>) {
        let _ = self.0.send((thread::current().id(), snapshot, effects));
    }
}

fn start(profile: &Path, capture: bool) -> (Arc<LookupController>, mpsc::Receiver<Batch>) {
    support::prepare_profile(profile).unwrap();
    start_at_release(profile, capture, String::new())
}

fn start_at_release(
    profile: &Path,
    capture: bool,
    release: String,
) -> (Arc<LookupController>, mpsc::Receiver<Batch>) {
    let (send, receive) = mpsc::channel();
    let owner = LookupController::start(
        ProfilePaths {
            config: Some(profile.join("config").to_str().unwrap().to_owned()),
            data: Some(profile.join("data").to_str().unwrap().to_owned()),
            cache: Some(profile.join("cache").to_str().unwrap().to_owned()),
        },
        PlatformCapabilities {
            name: "macOS".into(),
            key_store_hint: None,
            shortcuts_hint: None,
            key_location_hint: "Keychain".into(),
            ocr_languages: vec![Language::En],
            install_hints: Default::default(),
            has_capture: capture,
            read_before_show: true,
            back_shortcut: "⌘[".to_owned(),
            forward_shortcut: "⌘]".to_owned(),
            first_run: addict_ffi::FirstRunWording {
                shortcuts_body:
                    "They work in every app. Keep these or click one and press new keys.".into(),
                read_fallback: "the Selection or clipboard shortcut".into(),
                capture_fallback: "the Screen region shortcut".into(),
                permission_note: Some("The first time, macOS asks to allow Addict.".into()),
                home: "Addict lives in the menu bar.".into(),
            },
        },
        StartupFacts {
            accessibility: Permission::NotDetermined,
            screen_recording: Permission::NotDetermined,
            key: Some(addict_ffi::KeyRead::Failed {
                failure: addict_ffi::KeyReadFailure::Missing,
            }),
            login_item: None,
            recording: false,
            release,
            bindings: None,
            interface: addict_ffi::Interface {
                choice: addict_ffi::InterfaceChoice::System,
                system: addict_ffi::Language::En,
            },
        },
        Arc::new(Renderer(send)),
    )
    .unwrap();
    (owner, receive)
}

#[test]
fn typed_lookup_uses_the_index_and_renders_on_the_controller_thread() {
    let temp = tempfile::tempdir().unwrap();
    let (owner, receive) = start(&temp.path().join("profile"), false);
    for event in [
        LookupEvent::Reopened,
        LookupEvent::FieldEdited {
            text: "bank".to_owned(),
            replaced: false,
            source: None,
        },
        LookupEvent::FieldSubmitted,
        LookupEvent::DismissPressed,
        LookupEvent::PanelClosed,
    ] {
        assert!(owner.dispatch(event));
    }

    let deadline = Instant::now() + Duration::from_secs(5);
    let expected = ["show", "hide"];
    let mut effects = Vec::new();
    let mut revision = 0;
    loop {
        let (callback_thread, snapshot, panel_effects) = receive
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
            .expect("render batch within five seconds");
        assert_ne!(callback_thread, thread::current().id());
        revision += 1;
        assert_eq!(snapshot.revision, revision);
        assert_eq!(snapshot.field_revision, 0);
        assert_eq!(
            snapshot.field_placeholder,
            addict_engine::view::FIELD_PLACEHOLDER.tr()
        );
        effects.extend(panel_effects.into_iter().filter_map(|effect| match effect {
            PanelEffect::ShowPanel {
                read_sequence: None,
            } => Some("show"),
            PanelEffect::HidePanel => Some("hide"),
            _ => None,
        }));
        assert!(expected.starts_with(&effects));
        let definition_found = snapshot.article.as_ref().is_some_and(|article| {
            article.headword.as_deref() == Some("bank")
                && article
                    .definitions
                    .iter()
                    .any(|definition| definition == "the ground alongside a river")
        });
        let offline_answer = snapshot.answer.as_ref().is_some_and(|answer| {
            answer
                .word
                .as_ref()
                .is_some_and(|word| word.state == addict_ffi::OnlineState::Translated)
        });
        if effects == expected && definition_found && offline_answer {
            assert_eq!(snapshot.field_text, "bank");
            assert_eq!(
                snapshot.article.unwrap().contents.pronunciation_more,
                Some(addict_engine::view::show_more(1))
            );
            assert_eq!(
                snapshot.panel_labels.synonym_preview,
                addict_engine::view::SYNONYM_PREVIEW as u64
            );
            assert_eq!(
                snapshot.panel_labels.show_less,
                addict_engine::view::SHOW_LESS.tr()
            );
            let answer = snapshot.answer.expect("offline answer");
            assert_eq!(answer.word.unwrap().text, "берег");
            assert_eq!(answer.pills, ["банк"]);
            assert_eq!(answer.source, addict_engine::view::OFFLINE_SOURCE.tr());
            break;
        }
    }

    drop(owner);
    receive.try_iter().for_each(drop);
    assert!(matches!(
        receive.try_recv(),
        Err(mpsc::TryRecvError::Disconnected)
    ));
}

struct FixtureImage;

impl ForeignImage for FixtureImage {
    fn identity(&self) -> u64 {
        902
    }
}

#[test]
fn controller_ignores_a_superseded_read_and_accepts_capture_and_recognition_results() {
    let temp = tempfile::tempdir().unwrap();
    let (owner, receive) = start(&temp.path().join("profile"), true);
    let deadline = Instant::now() + Duration::from_secs(5);
    let mut revision = 0;
    let mut next = || {
        let (_, snapshot, effects) = receive
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
            .unwrap();
        revision += 1;
        assert_eq!(snapshot.revision, revision);
        (snapshot, effects)
    };
    let dispatch = |event| assert!(owner.dispatch(event));

    let first = u64::MAX - 4;
    let second = first + 1;
    dispatch(LookupEvent::ReadPressed { sequence: first });
    dispatch(LookupEvent::ReadPressed { sequence: second });
    let first_id = loop {
        let (snapshot, effects) = next();
        if let [
            PanelEffect::ReadSelection {
                id,
                read_sequence,
                mode: ReadMode::Selection,
            },
        ] = effects.as_slice()
        {
            assert_eq!((*read_sequence, snapshot.read_sequence), (first, first));
            break *id;
        }
    };
    let second_id = loop {
        let (snapshot, effects) = next();
        if let [
            PanelEffect::Cancel { id: cancelled },
            PanelEffect::ReadSelection {
                id,
                read_sequence,
                mode: ReadMode::Selection,
            },
        ] = effects.as_slice()
        {
            assert_eq!(*cancelled, first_id);
            assert_eq!((*read_sequence, snapshot.read_sequence), (second, second));
            break *id;
        }
    };
    assert_ne!(first_id, second_id);
    dispatch(LookupEvent::SelectionRead {
        id: first_id,
        result: SelectionResult::Success {
            text: SelectionText {
                selection: Some("obsolete".into()),
                clipboard: None,
            },
        },
    });
    dispatch(LookupEvent::SelectionRead {
        id: second_id,
        result: SelectionResult::Failed {
            failure: SelectionFailure::Unavailable,
        },
    });
    let selection_error = loop {
        let (snapshot, _) = next();
        assert!(snapshot.field_text.is_empty());
        if let Some(error) = snapshot.source_failure {
            break error;
        }
    };

    dispatch(LookupEvent::CapturePressed {
        activation_token: Some("unavailable".into()),
    });
    let capture_id = loop {
        let (_, effects) = next();
        if let [
            PanelEffect::CaptureArea {
                id,
                read_sequence,
                activation_token,
            },
        ] = effects.as_slice()
        {
            assert_eq!(*read_sequence, second);
            assert_eq!(activation_token.as_deref(), Some("unavailable"));
            break *id;
        }
    };
    dispatch(LookupEvent::AreaCaptured {
        id: capture_id,
        result: CaptureResult::Failed {
            failure: CaptureFailure::Unavailable,
        },
        capture_ms: None,
    });
    let capture_error = loop {
        let (snapshot, effects) = next();
        if matches!(
            effects.as_slice(),
            [PanelEffect::PresentCapture { retry: true, .. }]
        ) {
            break snapshot.source_failure.unwrap();
        }
    };
    assert_ne!(capture_error, selection_error);

    dispatch(LookupEvent::CapturePressed {
        activation_token: None,
    });
    let image_id = loop {
        let (_, effects) = next();
        if let [
            PanelEffect::CaptureArea {
                id,
                activation_token: None,
                ..
            },
        ] = effects.as_slice()
        {
            break *id;
        }
    };
    assert_ne!(image_id, capture_id);
    let image: Arc<dyn ForeignImage> = Arc::new(FixtureImage);
    let weak = Arc::downgrade(&image);
    dispatch(LookupEvent::AreaCaptured {
        id: image_id,
        result: CaptureResult::Success { image },
        capture_ms: Some(19),
    });
    let recognize_id = loop {
        let (_, effects) = next();
        if let [
            PanelEffect::PresentCapture { retry: false, .. },
            PanelEffect::Recognize {
                id,
                image,
                language,
                read_sequence,
            },
        ] = effects.as_slice()
        {
            assert!(Arc::ptr_eq(image, &weak.upgrade().unwrap()));
            assert_eq!(image.identity(), 902);
            assert_eq!(*language, Language::En);
            assert_eq!(*read_sequence, second);
            break *id;
        }
    };
    assert!(weak.upgrade().is_none());
    assert_ne!(recognize_id, image_id);
    dispatch(LookupEvent::TextRecognized {
        id: recognize_id,
        result: RecognizeResult::Failed {
            failure: OcrFailure::Unavailable,
        },
        timing: Timing {
            capture_ms: None,
            recognition_ms: None,
            child_peak_rss_bytes: None,
        },
    });
    loop {
        let (snapshot, effects) = next();
        if matches!(
            effects.as_slice(),
            [PanelEffect::PresentCapture { retry: true, .. }]
        ) {
            let error = snapshot.source_failure.unwrap();
            assert_ne!(error, capture_error);
            assert_ne!(error, selection_error);
            assert!(snapshot.field_text.is_empty());
            break;
        }
    }
}

#[test]
fn clipboard_only_lookup_returns_a_copied_source_article() {
    let temp = tempfile::tempdir().unwrap();
    let (owner, receive) = start(&temp.path().join("profile"), false);
    let deadline = Instant::now() + Duration::from_secs(5);
    let next = || {
        receive
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
            .unwrap()
    };
    assert!(owner.dispatch(LookupEvent::LookUpCopiedText { sequence: 42 }));
    let id = loop {
        let (_, snapshot, effects) = next();
        if let [
            PanelEffect::ReadSelection {
                id,
                read_sequence: 42,
                mode: ReadMode::ClipboardOnly,
            },
        ] = effects.as_slice()
        {
            assert_eq!(
                snapshot.permissions.accessibility,
                Permission::NotDetermined
            );
            assert_eq!(
                snapshot.window_state,
                WindowState::Waiting {
                    source: InputSource::Copied
                }
            );
            break *id;
        }
    };
    assert!(owner.dispatch(LookupEvent::SelectionRead {
        id,
        result: SelectionResult::Success {
            text: SelectionText {
                selection: Some("shore".into()),
                clipboard: Some("bank".into())
            },
        },
    }));
    let mut shown = false;
    loop {
        let (_, snapshot, effects) = next();
        shown |= effects.iter().any(|effect| {
            matches!(
                effect,
                PanelEffect::ShowPanel {
                    read_sequence: Some(42)
                }
            )
        });
        if let Some(headword) = snapshot.article.and_then(|article| article.headword) {
            assert!(shown);
            assert_eq!(headword, "bank");
            assert_eq!(snapshot.field_text, "bank");
            assert_eq!(snapshot.source, "clipboard");
            assert_eq!(snapshot.input_source, InputSource::Copied);
            break;
        }
    }
}

#[test]
fn store_key_carries_the_entered_key_without_putting_it_in_a_snapshot() {
    use addict_ffi::KeyEntry;

    let directory = tempfile::tempdir().unwrap();
    let (controller, batches) = start(&directory.path().join("profile"), false);
    let key = "synthetic-bridge-key:fx";
    assert!(controller.dispatch(LookupEvent::SaveKey {
        key: KeyEntry::Entered { key: key.into() },
    }));
    loop {
        let (_, snapshot, effects) = batches.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(!format!("{snapshot:?}").contains(key));
        if let Some(PanelEffect::StoreKey { key: stored, .. }) = effects
            .iter()
            .find(|effect| matches!(effect, PanelEffect::StoreKey { .. }))
        {
            assert!(stored == key);
            break;
        }
    }
}

fn offer_release(root: &Path) -> stub::Stub {
    use addict_dictionary::{
        format::VERSION,
        release::{self, Manifest, Published},
    };
    use stub::Route;

    let fixture = root.join("fixture");
    support::prepare_profile(&fixture).unwrap();
    let mut routes = std::collections::HashMap::new();
    let mut indexes = Vec::new();
    for name in ["oewn", "freedict"] {
        let index = std::fs::read(fixture.join(format!("data/{name}.index"))).unwrap();
        let mut compressed = Vec::new();
        lzma_rs::xz_compress(&mut index.as_slice(), &mut compressed).unwrap();
        let published = Published::of(name, &compressed);
        routes.insert(
            format!("/{}/{}", release::tag(), published.asset()),
            Route::File(compressed),
        );
        indexes.push(published);
    }
    let manifest = Manifest {
        format: VERSION,
        indexes,
    };
    routes.insert(
        format!("/{}/{}", release::tag(), release::MANIFEST_3),
        Route::File(manifest.to_json().into_bytes()),
    );
    stub::Stub::start(routes).unwrap()
}

fn fresh_offer_profile(root: &Path) -> std::path::PathBuf {
    let profile = root.join("new-profile");
    for kind in ["config", "data", "cache"] {
        std::fs::create_dir_all(profile.join(kind)).unwrap();
    }
    profile
}

fn await_render(receive: &mpsc::Receiver<Batch>, matches: impl Fn(&Batch) -> bool) -> Batch {
    let deadline = Instant::now() + Duration::from_secs(5);
    loop {
        let batch = receive
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
            .expect("matching render batch within five seconds");
        if matches(&batch) {
            return batch;
        }
    }
}

fn await_listing(
    receive: &mpsc::Receiver<Batch>,
    step: Option<addict_ffi::FirstRunStep>,
) -> addict_ffi::Offer {
    use addict_ffi::OfferPhase;
    await_render(receive, |(_, view, _)| {
        view.downloads
            .offer
            .as_ref()
            .is_some_and(|offer| offer.phase == OfferPhase::Listing { step })
    })
    .1
    .downloads
    .offer
    .unwrap()
}

#[test]
fn typed_first_run_steps_download_and_start() {
    use addict_engine::view::first_run::{INSTALLED, INSTALLING, RETRY, WAITING};
    use addict_ffi::{FirstRunStep::*, OfferPhase, ShortcutAction};

    let temp = tempfile::tempdir().unwrap();
    let stub = offer_release(temp.path());
    let profile = fresh_offer_profile(temp.path());
    let (owner, receive) = start_at_release(&profile, false, stub.base_url());
    let initial = await_listing(&receive, Some(MyLanguage));
    let id = initial.id;
    assert_eq!(
        initial.first_run.unwrap().step_line.as_deref(),
        Some("Step 1 of 3")
    );
    assert!(owner.dispatch(LookupEvent::OfferPresented { id }));
    let other = if initial.my_language == Language::En {
        Language::Es
    } else {
        Language::En
    };
    assert!(owner.dispatch(LookupEvent::MyLanguageChosen {
        language: other.clone()
    }));
    assert!(owner.dispatch(LookupEvent::OfferContinuePressed { id }));
    let shortcuts = await_listing(&receive, Some(Shortcuts));
    assert_eq!(shortcuts.my_language, other);
    let texts = shortcuts.first_run.unwrap();
    assert_eq!(texts.step_line.as_deref(), Some("Step 2 of 3"));
    assert_eq!(texts.shortcuts.len(), 1);
    assert_eq!(texts.shortcuts[0].action, ShortcutAction::Read);
    assert!(texts.shortcuts_body.starts_with("They work in every app."));
    let rebound = "⌃⌥B";
    assert!(owner.dispatch(LookupEvent::ShortcutChanged {
        state: addict_ffi::ShortcutState::Changed {
            bindings: addict_ffi::Bindings {
                clipboard: Some(rebound.into()),
                screenshot: None,
            },
        },
    }));
    let updated = await_listing(&receive, Some(Shortcuts));
    assert_eq!(updated.first_run.unwrap().shortcuts[0].binding, rebound);
    assert!(owner.dispatch(LookupEvent::OfferBackPressed { id }));
    assert_eq!(await_listing(&receive, Some(MyLanguage)).my_language, other);
    assert!(owner.dispatch(LookupEvent::MyLanguageChosen {
        language: Language::Ru
    }));
    assert!(owner.dispatch(LookupEvent::OfferContinuePressed { id }));
    assert!(owner.dispatch(LookupEvent::OfferContinuePressed { id }));
    let confirm = await_listing(&receive, Some(Confirm));
    assert!(confirm.progress.is_none());
    assert_eq!(confirm.listed.len(), 2);
    assert!(
        confirm
            .listed
            .iter()
            .all(|index| index.size_text == "1 MB" && index.credit.is_some())
    );
    let texts = confirm.first_run.unwrap();
    assert!(texts.total_line.contains("Russian · about 1 MB in all"));
    assert!(owner.dispatch(LookupEvent::FieldEdited {
        text: "old text".into(),
        replaced: false,
        source: None
    }));
    assert!(owner.dispatch(LookupEvent::OfferDownloadPressed { id }));
    let (_, installing, _) = await_render(&receive, |(_, view, _)| {
        view.downloads.offer.as_ref().is_some_and(|offer| {
            offer.phase == OfferPhase::Installing
                && offer
                    .queue
                    .as_ref()
                    .is_some_and(|rows| rows.iter().any(|row| row.status_text == INSTALLING.tr()))
        })
    });
    let offer = installing.downloads.offer.unwrap();
    assert_eq!(installing.offer_labels.retry, RETRY.tr());
    let progress = offer.progress.unwrap();
    assert_eq!(progress.step.as_deref(), Some("Installing 1 of 2"));
    assert!(progress.current.starts_with("Installing "));
    assert!(progress.bytes.ends_with("of 1 MB"));
    assert_eq!(progress.counts, "2 to go");
    assert!(
        offer
            .queue
            .unwrap()
            .iter()
            .any(|row| row.status_text == WAITING.tr())
    );
    let texts = offer.first_run.unwrap();
    assert_eq!(texts.how_it_works.len(), 2);
    assert!(texts.how_it_works[1].contains("macOS asks to allow Addict"));
    let (_, done, _) = await_render(&receive, |(_, view, _)| {
        view.downloads
            .offer
            .as_ref()
            .is_some_and(|offer| matches!(offer.phase, OfferPhase::Ended { complete: true, .. }))
    });
    assert!(done.downloads.present > installing.downloads.present);
    let offer = done.downloads.offer.unwrap();
    let progress = offer.progress.unwrap();
    assert_eq!(progress.fraction, 1.0);
    assert_eq!(progress.counts, "2 installed");
    assert!(progress.step.is_none());
    assert!(
        offer
            .queue
            .unwrap()
            .iter()
            .all(|row| row.status_text == INSTALLED.tr() && row.percent == 100)
    );
    assert!(
        offer
            .first_run
            .unwrap()
            .ready_line
            .starts_with("Addict lives in the menu bar.")
    );
    assert!(owner.dispatch(LookupEvent::OfferStartPressed { id }));
    let (_, started, _) = await_render(&receive, |(_, _, effects)| {
        effects
            .iter()
            .any(|effect| matches!(effect, PanelEffect::ShowPanel { .. }))
    });
    assert!(started.field_text.is_empty());
    assert!(started.downloads.offer.is_none());
}

#[test]
fn typed_first_run_decline_persists_and_recovery_has_no_step() {
    let temp = tempfile::tempdir().unwrap();
    let stub = offer_release(temp.path());
    let profile = fresh_offer_profile(temp.path());
    let (owner, receive) = start_at_release(&profile, false, stub.base_url());
    let offer = await_listing(&receive, Some(addict_ffi::FirstRunStep::MyLanguage));
    assert!(owner.dispatch(LookupEvent::OfferNotNowPressed { id: offer.id }));
    await_render(&receive, |(_, view, _)| view.downloads.offer.is_none());
    let choice = addict_controller::first_run_choice_path(Some(&profile.join("config"))).unwrap();
    let deadline = Instant::now() + Duration::from_secs(5);
    // The file exists before its contents are written, so wait for them.
    let read = || std::fs::read_to_string(&choice).unwrap_or_default();
    while read() != "declined\n" && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(5));
    }
    assert_eq!(read(), "declined\n");
    drop(owner);

    let manifest_requests = stub.seen();
    let (owner, receive) = start_at_release(&profile, false, stub.base_url());
    let (_, mut restarted, _) =
        await_render(&receive, |(_, view, _)| view.downloads.indexes.is_some());
    // Honoring the decline may produce no render after the background check.
    let deadline = Instant::now() + Duration::from_secs(1);
    while let Ok((_, snapshot, _)) =
        receive.recv_timeout(deadline.saturating_duration_since(Instant::now()))
    {
        restarted = snapshot;
    }
    assert!(restarted.downloads.offer.is_none());
    assert_eq!(restarted.downloads.present, 0);
    assert_eq!(stub.seen(), manifest_requests);
    assert!(owner.dispatch(LookupEvent::DownloadPressed));
    let recovery = await_listing(&receive, None);
    assert!(recovery.recovery);
    assert!(recovery.first_run.is_none());
}
