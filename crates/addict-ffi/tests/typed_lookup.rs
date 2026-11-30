mod support;

use std::{
    path::Path,
    sync::{Arc, mpsc},
    thread,
    time::{Duration, Instant},
};

use addict_ffi::{
    CaptureFailure, CaptureResult, ForeignImage, Language, LookupController, LookupEvent,
    LookupRenderer, LookupSnapshot, OcrFailure, PanelEffect, Permission, PlatformCapabilities,
    ProfilePaths, RecognizeResult, SelectionFailure, SelectionResult, SelectionText, StartupFacts,
    Timing,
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
        },
        StartupFacts {
            accessibility: Permission::NotDetermined,
            screen_recording: Permission::NotDetermined,
            key: Some(addict_ffi::KeyRead::Failed {
                failure: addict_ffi::KeyReadFailure::Missing,
            }),
            login_item: None,
            recording: false,
            release: String::new(),
            bindings: None,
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
            addict_engine::view::FIELD_PLACEHOLDER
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
                addict_engine::view::SHOW_LESS
            );
            let answer = snapshot.answer.expect("offline answer");
            assert_eq!(answer.word.unwrap().text, "берег");
            assert_eq!(answer.pills, ["банк"]);
            assert_eq!(answer.source, addict_engine::view::OFFLINE_SOURCE);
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
        if let [PanelEffect::ReadSelection { id, read_sequence }] = effects.as_slice() {
            assert_eq!((*read_sequence, snapshot.read_sequence), (first, first));
            break *id;
        }
    };
    let second_id = loop {
        let (snapshot, effects) = next();
        if let [
            PanelEffect::Cancel { id: cancelled },
            PanelEffect::ReadSelection { id, read_sequence },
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
