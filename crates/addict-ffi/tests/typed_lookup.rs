mod support;

use std::{
    sync::{Arc, mpsc},
    thread,
    time::{Duration, Instant},
};

use addict_ffi::{
    LookupController, LookupEvent, LookupRenderer, LookupSnapshot, PanelEffect, Permission,
    PlatformCapabilities, ProfilePaths, StartupFacts,
};

struct Renderer(mpsc::Sender<(thread::ThreadId, LookupSnapshot, Vec<PanelEffect>)>);

impl LookupRenderer for Renderer {
    fn render(&self, snapshot: LookupSnapshot, effects: Vec<PanelEffect>) {
        let _ = self.0.send((thread::current().id(), snapshot, effects));
    }
}

#[test]
fn typed_lookup_uses_the_index_and_renders_on_the_controller_thread() {
    let temp = tempfile::tempdir().unwrap();
    let profile = temp.path().join("profile");
    support::prepare_profile(&profile).unwrap();

    let (send, receive) = mpsc::channel();
    let owner = LookupController::start(
        ProfilePaths {
            config: profile.join("config").to_str().unwrap().to_owned(),
            data: profile.join("data").to_str().unwrap().to_owned(),
            cache: profile.join("cache").to_str().unwrap().to_owned(),
        },
        PlatformCapabilities {
            has_capture: false,
            read_before_show: true,
            back_shortcut: "⌘[".to_owned(),
            forward_shortcut: "⌘]".to_owned(),
        },
        StartupFacts {
            accessibility: Permission::NotDetermined,
            screen_recording: Permission::NotDetermined,
            starts_at_login: false,
        },
        Arc::new(Renderer(send)),
    )
    .unwrap();

    for event in [
        LookupEvent::Reopened,
        LookupEvent::FieldEdited {
            text: "bank".to_owned(),
            replaced: false,
        },
        LookupEvent::FieldSubmitted,
        LookupEvent::DismissPressed,
        LookupEvent::PanelClosed,
    ] {
        assert!(owner.dispatch(event));
    }

    let deadline = Instant::now() + Duration::from_secs(5);
    let expected = [PanelEffect::ShowPanel, PanelEffect::HidePanel];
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
        effects.extend(panel_effects);
        assert!(expected.starts_with(&effects));
        let definition_found = snapshot.article.is_some_and(|article| {
            article.headword.as_deref() == Some("bank")
                && article
                    .definitions
                    .iter()
                    .any(|definition| definition == "the ground alongside a river")
        });
        if effects == expected && definition_found {
            assert_eq!(snapshot.field_text, "bank");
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
