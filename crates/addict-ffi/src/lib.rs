//! The macOS slice of the controller contract. The Swift shell sends facts and
//! events, and receives a complete render batch from the controller thread.

use std::sync::Arc;

use addict_controller as controller;
use addict_core::dirs::Dirs;
use addict_engine::view;

uniffi::setup_scaffolding!();

#[derive(uniffi::Record)]
pub struct ProfilePaths {
    pub config: String,
    pub data: String,
    pub cache: String,
}

#[derive(uniffi::Record)]
pub struct PlatformCapabilities {
    pub has_capture: bool,
    pub read_before_show: bool,
    pub back_shortcut: String,
    pub forward_shortcut: String,
}

#[derive(uniffi::Enum)]
pub enum Permission {
    Granted,
    Denied,
    NotDetermined,
}

impl From<Permission> for controller::Permission {
    fn from(permission: Permission) -> Self {
        match permission {
            Permission::Granted => Self::Granted,
            Permission::Denied => Self::Denied,
            Permission::NotDetermined => Self::NotDetermined,
        }
    }
}

#[derive(uniffi::Record)]
pub struct StartupFacts {
    pub accessibility: Permission,
    pub screen_recording: Permission,
    pub starts_at_login: bool,
}

#[derive(uniffi::Enum)]
pub enum LookupEvent {
    Reopened,
    FieldEdited { text: String, replaced: bool },
    FieldSubmitted,
    DismissPressed,
    PanelClosed,
}

impl From<LookupEvent> for controller::Event {
    fn from(event: LookupEvent) -> Self {
        match event {
            LookupEvent::Reopened => Self::Reopened,
            LookupEvent::FieldEdited { text, replaced } => Self::FieldEdited {
                text,
                replaced,
                source: None,
            },
            LookupEvent::FieldSubmitted => Self::FieldSubmitted,
            LookupEvent::DismissPressed => Self::DismissPressed,
            LookupEvent::PanelClosed => Self::PanelClosed,
        }
    }
}

#[derive(Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PanelEffect {
    ShowPanel,
    HidePanel,
}

#[derive(Debug, uniffi::Record)]
pub struct LookupSnapshot {
    pub revision: u64,
    pub field_text: String,
    pub field_revision: u64,
    pub field_placeholder: String,
    pub source: String,
    pub status: String,
    pub article: Option<Article>,
}

#[derive(Debug, uniffi::Record)]
pub struct Article {
    pub headword: Option<String>,
    pub message: Option<String>,
    pub definitions_label: String,
    pub definitions: Vec<String>,
}

impl From<controller::ViewState> for LookupSnapshot {
    fn from(state: controller::ViewState) -> Self {
        let labels = view::texts(state.window_state, state.source);
        let article = state.shown.lookup().map(|lookup| {
            let texts = view::choice_texts(
                lookup,
                state.shown.choice(),
                state.shown.definition(),
                state.key_location.as_view_location(),
                state.shown.elsewhere(),
                state.shown.translating(),
            );
            Article {
                headword: state.input.as_ref().map(|input| input.word().to_owned()),
                message: texts.line.map(|line| line.into_owned()).or(texts.elsewhere),
                definitions_label: texts.senses_label.to_owned(),
                definitions: texts
                    .senses
                    .into_iter()
                    .map(|sense| sense.definition.to_owned())
                    .collect(),
            }
        });
        Self {
            revision: state.revision,
            field_text: state.field.text,
            field_revision: state.field.revision,
            field_placeholder: "Type or paste a word".to_owned(),
            source: labels.source.to_owned(),
            status: labels.status.to_owned(),
            article,
        }
    }
}

#[uniffi::export(with_foreign)]
pub trait LookupRenderer: Send + Sync {
    fn render(&self, snapshot: LookupSnapshot, effects: Vec<PanelEffect>);
}

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum StartupError {
    #[error("{message}")]
    Controller { message: String },
}

/// Owns the controller and its worker. Dropping the Swift handle stops both.
#[derive(uniffi::Object)]
pub struct LookupController(controller::Controller);

#[uniffi::export]
impl LookupController {
    #[uniffi::constructor]
    pub fn start(
        profile: ProfilePaths,
        capabilities: PlatformCapabilities,
        facts: StartupFacts,
        renderer: Arc<dyn LookupRenderer>,
    ) -> Result<Arc<Self>, StartupError> {
        let dirs = Dirs {
            config: Some(profile.config.into()),
            data: Some(profile.data.into()),
            cache: Some(profile.cache.into()),
        };
        let platform = controller::Platform {
            name: "macOS".to_owned(),
            key_location_hint: "Saved in the Keychain.".to_owned(),
            read_before_show: capabilities.read_before_show,
            has_capture: capabilities.has_capture,
            ocr_languages: Vec::new(),
            install_hints: controller::InstallHints::default(),
            shortcut_names: controller::ShortcutNames {
                back: capabilities.back_shortcut,
                forward: capabilities.forward_shortcut,
            },
        };
        let facts = controller::StartFacts {
            key: Some(Err(addict_deepl::key::KeyError::Missing)),
            recording: false,
            release: String::new(),
            permissions: controller::Permissions {
                accessibility: facts.accessibility.into(),
                screen_recording: facts.screen_recording.into(),
            },
            login_item: Some(addict_core::failure::login_item::LoginItemShown {
                on: facts.starts_at_login,
                legacy: false,
            }),
            bindings: None,
        };
        let owner = controller::start(
            dirs,
            platform,
            facts,
            move |state: controller::ViewState, effects: Vec<_>| {
                let panel_effects = effects
                    .into_iter()
                    .filter_map(|effect| match effect {
                        controller::Effect::ShowPanel { .. } => Some(PanelEffect::ShowPanel),
                        controller::Effect::HidePanel => Some(PanelEffect::HidePanel),
                        _ => None,
                    })
                    .collect();
                renderer.render(state.into(), panel_effects);
            },
        )
        .map_err(|error| StartupError::Controller {
            message: error.to_string(),
        })?;
        Ok(Arc::new(Self(owner)))
    }

    pub fn dispatch(&self, event: LookupEvent) -> bool {
        self.0.dispatch(event.into())
    }
}
