//! The macOS slice of the controller contract. The Swift shell sends facts and
//! events, and receives a complete render batch from the controller thread.

use std::sync::{Arc, OnceLock};

use addict_controller as controller;
use addict_core::dirs::Dirs;

uniffi::setup_scaffolding!();

mod about;
mod article;
mod capture;
mod effects;
mod events;
mod file_choice;
mod interface;
mod key_store;
mod login_item;
mod playback;
mod recognize;
mod selection;
mod snapshot;
mod types;

pub use about::*;
pub use article::*;
pub use capture::*;
pub use effects::*;
pub use events::*;
pub use file_choice::*;
pub use interface::*;
pub use key_store::*;
pub use login_item::*;
pub use playback::*;
pub use recognize::*;
pub use selection::*;
pub use snapshot::*;
pub use types::*;

#[derive(uniffi::Record)]
pub struct ProfilePaths {
    // Keep these Rustdoc-only so they do not change the generated Swift source.
    #[cfg_attr(
        doc,
        doc = "`None` means there is no directory for file-backed settings, first-run choices or the DeepL key file."
    )]
    pub config: Option<String>,
    #[cfg_attr(
        doc,
        doc = "`None` means there is no directory to open, install or import dictionary indexes."
    )]
    pub data: Option<String>,
    #[cfg_attr(
        doc,
        doc = "`None` means there is no directory for the translation cache or cached recordings."
    )]
    pub cache: Option<String>,
}

#[derive(uniffi::Record)]
pub struct PlatformCapabilities {
    pub name: String,
    pub key_location_hint: String,
    pub key_store_hint: Option<String>,
    pub shortcuts_hint: Option<String>,
    pub has_capture: bool,
    pub read_before_show: bool,
    pub ocr_languages: Vec<Language>,
    pub install_hints: InstallHints,
    pub back_shortcut: String,
    pub forward_shortcut: String,
    pub first_run: FirstRunWording,
}
#[derive(Default, uniffi::Record)]
pub struct FirstRunWording {
    pub shortcuts_body: String,
    pub read_fallback: String,
    pub capture_fallback: String,
    pub permission_note: Option<String>,
    pub home: String,
}

impl From<FirstRunWording> for controller::FirstRunWording {
    fn from(value: FirstRunWording) -> Self {
        let FirstRunWording {
            shortcuts_body,
            read_fallback,
            capture_fallback,
            permission_note,
            home,
        } = value;
        Self {
            shortcuts_body,
            read_fallback,
            capture_fallback,
            permission_note,
            home,
        }
    }
}

#[derive(Default, uniffi::Record)]
pub struct InstallHints {
    pub en: InstallHint,
    pub es: InstallHint,
    pub ca: InstallHint,
    pub ru: InstallHint,
}
#[derive(uniffi::Record)]
pub struct StartupFacts {
    pub accessibility: Permission,
    pub screen_recording: Permission,
    pub key: Option<KeyRead>,
    pub recording: bool,
    pub release: String,
    pub login_item: Option<LoginItemShown>,
    pub bindings: Option<Bindings>,
    /// What `start_interface` returned.
    pub interface: Interface,
}
/// Production dictionary release endpoint. Tests can supply a local endpoint in StartupFacts.
#[uniffi::export]
pub fn dictionary_release_base_url() -> String {
    addict_engine::download::BASE_URL.to_owned()
}

#[uniffi::export]
pub fn shell_quit_limit_ms() -> u64 {
    controller::deadlines::SHELL_QUIT_LIMIT
        .as_millis()
        .try_into()
        .expect("shell quit limit fits in u64 milliseconds")
}

#[cfg(feature = "fault-injection")]
#[uniffi::export]
pub fn inject_controller_panic(controller: &LookupController) -> bool {
    controller.0.inject_panic()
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
        let ProfilePaths {
            config,
            data,
            cache,
        } = profile;
        let dirs = Dirs {
            config: config.map(Into::into),
            data: data.map(Into::into),
            cache: cache.map(Into::into),
        };
        let PlatformCapabilities {
            name,
            key_location_hint,
            key_store_hint,
            shortcuts_hint,
            read_before_show,
            has_capture,
            ocr_languages,
            install_hints: InstallHints { en, es, ca, ru },
            back_shortcut,
            forward_shortcut,
            first_run,
        } = capabilities;
        let platform = controller::Platform {
            first_run: first_run.into(),
            name,
            key_location_hint,
            key_store_hint,
            shortcuts_hint,
            read_before_show,
            has_capture,
            ocr_languages: ocr_languages.into_iter().map(Into::into).collect(),
            install_hints: controller::InstallHints {
                en: en.into(),
                es: es.into(),
                ca: ca.into(),
                ru: ru.into(),
            },
            shortcut_names: controller::ShortcutNames {
                back: back_shortcut,
                forward: forward_shortcut,
            },
        };
        let StartupFacts {
            accessibility,
            screen_recording,
            key,
            recording,
            release,
            login_item,
            bindings,
            interface,
        } = facts;
        let facts = controller::StartFacts {
            key: key.map(Into::into),
            recording,
            release,
            permissions: controller::Permissions {
                accessibility: accessibility.into(),
                screen_recording: screen_recording.into(),
            },
            login_item: login_item.map(Into::into),
            bindings: bindings.map(Into::into),
            interface: interface.into(),
        };
        // An image enters the controller only through `dispatch`, which Swift
        // can call once `start` has returned, so the dispatcher is set before
        // any Recognize effect can be refused.
        let dispatcher = Arc::new(OnceLock::<controller::Dispatcher>::new());
        let refusals = Arc::clone(&dispatcher);
        let owner = controller::start(
            dirs,
            platform,
            facts,
            move |state: controller::ViewState, effects: Vec<controller::Effect>| {
                let effects = effects
                    .into_iter()
                    .filter_map(|effect| {
                        PanelEffect::try_from(effect)
                            .map_err(|ending| {
                                if let Some(dispatcher) = refusals.get() {
                                    dispatcher.dispatch(ending);
                                }
                            })
                            .ok()
                    })
                    .collect();
                renderer.render(state.into(), effects);
            },
        )
        .map_err(|error| StartupError::Controller {
            message: error.to_string(),
        })?;
        let _ = dispatcher.set(owner.dispatcher());
        Ok(Arc::new(Self(owner)))
    }

    pub fn dispatch(&self, event: LookupEvent) -> bool {
        self.0.dispatch(event.into())
    }
}
