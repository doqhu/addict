use std::{ffi::OsString, os::unix::ffi::OsStringExt, path::PathBuf, sync::Arc};

use addict_controller as controller;
use addict_core::failure::{
    Ended, capture, file_choice, key_store, login_item, playback, recognize, selection,
};
use addict_engine::{evidence, view};
use addict_ffi as bridge;

#[test]
fn result_families_keep_shell_failures_and_controller_endings_distinct() {
    for result in [
        Err(Ended::Shell(selection::SelectionFailure::Unavailable)),
        Err(Ended::Shell(selection::SelectionFailure::CopyUnverified)),
        Err(Ended::DeadlinePassed),
        Err(Ended::Unfinished),
        Ok(controller::SelectionText {
            selection: Some(String::new()),
            clipboard: None,
        }),
        Ok(controller::SelectionText {
            selection: None,
            clipboard: Some("bank".into()),
        }),
    ] {
        assert_eq!(
            Result::from(bridge::SelectionResult::from(result.clone())),
            result
        );
    }
    for result in [
        Err(Ended::Shell(capture::CaptureFailure::Ended)),
        Err(Ended::Shell(capture::CaptureFailure::Unavailable)),
        Err(Ended::DeadlinePassed),
        Err(Ended::Unfinished),
    ] {
        assert_eq!(
            Result::from(bridge::CaptureResult::from(result.clone())),
            result
        );
    }
    for result in [
        Err(Ended::Shell(recognize::OcrFailure::Unavailable)),
        Err(Ended::DeadlinePassed),
        Err(Ended::Unfinished),
        Ok("recognition fixture".to_owned()),
    ] {
        assert_eq!(
            Result::from(bridge::RecognizeResult::from(result.clone())),
            result
        );
    }
    for result in [
        Err(Ended::Shell(key_store::KeyStoreFailure::Failed(
            "store".into(),
        ))),
        Err(Ended::DeadlinePassed),
        Err(Ended::Unfinished),
        Ok(()),
    ] {
        assert_eq!(
            Result::from(bridge::KeyStoreResult::from(result.clone())),
            result
        );
    }
    for result in [
        Err(Ended::Shell(login_item::StartupFailure::Unavailable)),
        Err(Ended::DeadlinePassed),
        Err(Ended::Unfinished),
        Ok(login_item::StartupEnd::NotRevoked {
            save: "save".into(),
            revoke: login_item::StartupFailure::NoAnswer,
        }),
    ] {
        assert_eq!(
            Result::from(bridge::LoginItemResult::from(result.clone())),
            result
        );
    }
    for result in [Err(playback::PlaybackFailure::Network), Ok(())] {
        assert_eq!(
            Result::from(bridge::PlaybackResult::from(result.clone())),
            result
        );
    }

    let native_path = PathBuf::from(OsString::from_vec(b"/tmp/fixture-\xff".to_vec()));
    let id = u64::MAX;
    for result in [
        Err(file_choice::FileChoiceFailure::NotLocal),
        Ok(native_path),
    ] {
        let event = bridge::LookupEvent::FileChosen {
            id,
            result: bridge::FileChoiceResult::from(result.clone()),
        };
        let controller::Event::FileChosen {
            id: actual_id,
            result: actual,
        } = event.into()
        else {
            panic!("expected file-choice result");
        };
        assert_eq!(u64::from(actual_id), id);
        assert_eq!(actual, result);
    }
}

#[test]
fn copied_text_keeps_its_intent_mode_and_source_across_the_bridge() {
    use addict_core::input::{Source, WindowState};

    let sequence = u64::MAX - 1;
    assert!(matches!(
        controller::Event::from(bridge::LookupEvent::LookUpCopiedText { sequence }),
        controller::Event::LookUpCopiedText { sequence: actual } if actual == sequence
    ));
    let effect = controller::Effect::ReadSelection {
        id: u64::MAX.into(),
        read_sequence: sequence,
        mode: controller::ReadMode::ClipboardOnly,
    };
    assert!(matches!(
        bridge::PanelEffect::try_from(effect).unwrap(),
        bridge::PanelEffect::ReadSelection {
            id: u64::MAX,
            read_sequence,
            mode: bridge::ReadMode::ClipboardOnly,
        } if read_sequence == sequence
    ));
    let source = bridge::InputSource::from(Source::Copied);
    assert_eq!(source, bridge::InputSource::Copied);
    assert_eq!(Source::from(source), Source::Copied);
    for state in [
        WindowState::Waiting {
            source: Source::Copied,
        },
        WindowState::Dictionary {
            source: Source::Copied,
        },
        WindowState::Contextual {
            source: Source::Copied,
        },
    ] {
        assert_eq!(WindowState::from(bridge::WindowState::from(state)), state);
    }
}

struct Image(u64);

impl bridge::ForeignImage for Image {
    fn identity(&self) -> u64 {
        self.0
    }
}

#[test]
fn recognition_gets_the_original_image_and_preserves_effect_payloads() {
    let image: Arc<dyn bridge::ForeignImage> = Arc::new(Image(42));
    let weak = Arc::downgrade(&image);
    let event = bridge::LookupEvent::AreaCaptured {
        id: u64::MAX - 2,
        result: bridge::CaptureResult::Success { image },
        capture_ms: Some(17),
    };
    let controller::Event::AreaCaptured {
        id,
        result,
        capture_ms,
    } = event.into()
    else {
        panic!("expected capture result");
    };
    assert_eq!(u64::from(id), u64::MAX - 2);
    assert_eq!(capture_ms, Some(17));
    let image = result.unwrap();
    let bridge::CaptureResult::Success { image: round_trip } =
        bridge::CaptureResult::from(Ok(image.clone()))
    else {
        panic!("expected captured image");
    };
    assert!(Arc::ptr_eq(&round_trip, &weak.upgrade().unwrap()));
    drop(round_trip);

    let effect = controller::Effect::Recognize {
        id: (u64::MAX - 1).into(),
        image,
        language: addict_core::translation::Source::Ca,
        read_sequence: u64::MAX - 3,
    };
    let bridge::PanelEffect::Recognize {
        id,
        image,
        language,
        read_sequence,
    } = effect.try_into().unwrap()
    else {
        panic!("expected recognition effect");
    };
    assert_eq!(id, u64::MAX - 1);
    assert_eq!(read_sequence, u64::MAX - 3);
    assert_eq!(language, bridge::Language::Ca);
    assert_eq!(image.identity(), 42);
    assert!(Arc::ptr_eq(&image, &weak.upgrade().unwrap()));
    drop(image);
    assert!(weak.upgrade().is_none());

    let record = evidence::token_consumption("fixture-27", true);
    let expected = record.details().to_string();
    let bridge::PanelEffect::RecordOnline { record } =
        controller::Effect::RecordOnline(record).try_into().unwrap()
    else {
        panic!("expected evidence record");
    };
    assert_eq!(record.event, "frontend-event");
    assert_eq!(record.invocation_id.as_deref(), Some("fixture-27"));
    assert_eq!(record.details_json, expected);
}

#[test]
fn an_image_from_elsewhere_ends_its_request_instead_of_reaching_swift() {
    let elsewhere = controller::ImageRef::new(7_u8);
    let effect = controller::Effect::Recognize {
        id: (u64::MAX - 9).into(),
        image: elsewhere.clone(),
        language: addict_core::translation::Source::Ca,
        read_sequence: 3,
    };
    let Err(controller::Event::TextRecognized { id, result, timing }) =
        bridge::PanelEffect::try_from(effect)
    else {
        panic!("expected the recognition to end");
    };
    assert_eq!(u64::from(id), u64::MAX - 9);
    assert_eq!(result, Err(Ended::Shell(recognize::OcrFailure::NoImage)));
    assert_eq!(timing, Default::default());

    let bridge::CaptureResult::Failed {
        failure: bridge::CaptureFailure::NoImage,
    } = bridge::CaptureResult::from(Ok(elsewhere))
    else {
        panic!("expected a NoImage capture result");
    };
}

#[test]
fn snapshot_preserves_distinct_revisions_and_nested_state() {
    let mut snapshot = controller::ViewState {
        revision: 90,
        field: controller::Field {
            text: "mà bank".into(),
            revision: 13,
        },
        ocr_field_revision: Some(12),
        choice_revision: 19,
        text_number: 28,
        sentence: "mà bank".into(),
        words: vec![0..3, 4..8],
        chosen: Some(1),
        context: Some((2, 0..8)),
        can_back: true,
        can_forward: false,
        read_sequence: u64::MAX - 4,
        online: vec![view::OnlineRow {
            label: "Online".into(),
            line: "fixture".into(),
            state: view::OnlineState::Pending,
            word: false,
            kind: view::OnlineKind::Sentence,
            no_key: true,
        }],
        playback: Some(controller::PlaybackView {
            id: (u64::MAX - 5).into(),
            url: "file:///audio.ogg".into(),
            state: controller::PlaybackState::Ended {
                credit: Some("Audio credit".into()),
            },
        }),
        fatal: Some(controller::FatalView {
            heading: "heading".into(),
            text: "detail".into(),
            restart: "restart".into(),
        }),
        ..Default::default()
    };
    snapshot.settings.login_confirmed = true;
    snapshot.settings.bindings.clipboard = Some("Ctrl+R".into());
    snapshot.downloads.present = 17;
    snapshot.downloads.settings_line = "download line".into();

    let snapshot = bridge::LookupSnapshot::from(snapshot);
    assert_eq!(
        (
            snapshot.revision,
            snapshot.field_revision,
            snapshot.ocr_field_revision
        ),
        (90, 13, Some(12))
    );
    assert_eq!(
        (
            snapshot.choice_revision,
            snapshot.text_number,
            snapshot.read_sequence
        ),
        (19, 28, u64::MAX - 4)
    );
    assert_eq!(snapshot.field_text, "mà bank");
    assert_eq!(
        snapshot.words,
        vec![
            bridge::ByteRange { start: 0, end: 3 },
            bridge::ByteRange { start: 4, end: 8 }
        ]
    );
    assert_eq!(
        snapshot.context,
        Some(bridge::SentenceContext {
            number: 2,
            range: bridge::ByteRange { start: 0, end: 8 }
        })
    );
    assert_eq!(snapshot.chosen, Some(1));
    assert!(snapshot.can_back && !snapshot.can_forward);
    assert_eq!(snapshot.online[0].kind, bridge::OnlineKind::Sentence);
    assert!(snapshot.settings.login_confirmed);
    assert_eq!(
        snapshot.settings.bindings.clipboard.as_deref(),
        Some("Ctrl+R")
    );
    assert_eq!(snapshot.settings.bindings.screenshot, None);
    assert_eq!(
        (
            snapshot.downloads.present,
            snapshot.downloads.settings_line.as_str()
        ),
        (17, "download line")
    );
    let playback = snapshot.playback.unwrap();
    assert_eq!(playback.id, u64::MAX - 5);
    assert_eq!(
        playback.state,
        bridge::PlaybackState::Ended {
            credit: Some("Audio credit".into())
        }
    );
    assert_eq!(snapshot.fatal.unwrap().restart, "restart");
}
