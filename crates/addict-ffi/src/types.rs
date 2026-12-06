use crate::controller;
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum Language {
    En,
    Es,
    Ca,
    Ru,
}
impl From<addict_core::translation::Source> for Language {
    fn from(value: addict_core::translation::Source) -> Self {
        match value {
            addict_core::translation::Source::En => Self::En,
            addict_core::translation::Source::Es => Self::Es,
            addict_core::translation::Source::Ca => Self::Ca,
            addict_core::translation::Source::Ru => Self::Ru,
        }
    }
}
impl From<Language> for addict_core::translation::Source {
    fn from(value: Language) -> Self {
        match value {
            Language::En => Self::En,
            Language::Es => Self::Es,
            Language::Ca => Self::Ca,
            Language::Ru => Self::Ru,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum InputSource {
    Manual,
    Ocr,
    Clipboard,
    Copied,
}
impl From<addict_core::input::Source> for InputSource {
    fn from(value: addict_core::input::Source) -> Self {
        match value {
            addict_core::input::Source::Manual => Self::Manual,
            addict_core::input::Source::Ocr => Self::Ocr,
            addict_core::input::Source::Clipboard => Self::Clipboard,
            addict_core::input::Source::Copied => Self::Copied,
        }
    }
}
impl From<InputSource> for addict_core::input::Source {
    fn from(value: InputSource) -> Self {
        match value {
            InputSource::Manual => Self::Manual,
            InputSource::Ocr => Self::Ocr,
            InputSource::Clipboard => Self::Clipboard,
            InputSource::Copied => Self::Copied,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum English {
    Us,
    Gb,
}
impl From<addict_core::translation::English> for English {
    fn from(value: addict_core::translation::English) -> Self {
        match value {
            addict_core::translation::English::Us => Self::Us,
            addict_core::translation::English::Gb => Self::Gb,
        }
    }
}
impl From<English> for addict_core::translation::English {
    fn from(value: English) -> Self {
        match value {
            English::Us => Self::Us,
            English::Gb => Self::Gb,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum Permission {
    Granted,
    Denied,
    NotDetermined,
}
impl From<controller::Permission> for Permission {
    fn from(value: controller::Permission) -> Self {
        match value {
            controller::Permission::Granted => Self::Granted,
            controller::Permission::Denied => Self::Denied,
            controller::Permission::NotDetermined => Self::NotDetermined,
        }
    }
}
impl From<Permission> for controller::Permission {
    fn from(value: Permission) -> Self {
        match value {
            Permission::Granted => Self::Granted,
            Permission::Denied => Self::Denied,
            Permission::NotDetermined => Self::NotDetermined,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum KeyReadFailure {
    NoDirectory,
    Missing,
    Unreadable,
    TooOpen,
    Empty,
}
impl From<addict_deepl::key::KeyError> for KeyReadFailure {
    fn from(value: addict_deepl::key::KeyError) -> Self {
        match value {
            addict_deepl::key::KeyError::NoDirectory => Self::NoDirectory,
            addict_deepl::key::KeyError::Missing => Self::Missing,
            addict_deepl::key::KeyError::Unreadable => Self::Unreadable,
            addict_deepl::key::KeyError::TooOpen => Self::TooOpen,
            addict_deepl::key::KeyError::Empty => Self::Empty,
        }
    }
}
impl From<KeyReadFailure> for addict_deepl::key::KeyError {
    fn from(value: KeyReadFailure) -> Self {
        match value {
            KeyReadFailure::NoDirectory => Self::NoDirectory,
            KeyReadFailure::Missing => Self::Missing,
            KeyReadFailure::Unreadable => Self::Unreadable,
            KeyReadFailure::TooOpen => Self::TooOpen,
            KeyReadFailure::Empty => Self::Empty,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Bindings {
    pub clipboard: Option<String>,
    pub screenshot: Option<String>,
}
impl From<Bindings> for controller::Bindings {
    fn from(value: Bindings) -> Self {
        let Bindings {
            clipboard,
            screenshot,
        } = value;
        Self {
            clipboard,
            screenshot,
        }
    }
}
impl From<controller::Bindings> for Bindings {
    fn from(value: controller::Bindings) -> Self {
        let controller::Bindings {
            clipboard,
            screenshot,
        } = value;
        Self {
            clipboard,
            screenshot,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Timing {
    pub capture_ms: Option<u64>,
    pub recognition_ms: Option<u64>,
    pub child_peak_rss_bytes: Option<u64>,
}
impl From<Timing> for addict_engine::capture::Timing {
    fn from(value: Timing) -> Self {
        let Timing {
            capture_ms,
            recognition_ms,
            child_peak_rss_bytes,
        } = value;
        Self {
            capture_ms,
            recognition_ms,
            child_peak_rss_bytes,
        }
    }
}
impl From<addict_engine::capture::Timing> for Timing {
    fn from(value: addict_engine::capture::Timing) -> Self {
        let addict_engine::capture::Timing {
            capture_ms,
            recognition_ms,
            child_peak_rss_bytes,
        } = value;
        Self {
            capture_ms,
            recognition_ms,
            child_peak_rss_bytes,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, Default, uniffi::Record)]
pub struct InstallHint {
    pub engine: Option<String>,
    pub data: Option<String>,
}
impl From<InstallHint> for controller::InstallHint {
    fn from(value: InstallHint) -> Self {
        let InstallHint { engine, data } = value;
        Self { engine, data }
    }
}
impl From<controller::InstallHint> for InstallHint {
    fn from(value: controller::InstallHint) -> Self {
        let controller::InstallHint { engine, data } = value;
        Self { engine, data }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ShortcutState {
    Bound { bindings: Bindings },
    Changed { bindings: Bindings },
    Failed { detail: String },
    Rebinding { bindings: Bindings },
    RebindEnded { detail: Option<String> },
    ConfigureAnswered { detail: Option<String> },
}
impl From<controller::ShortcutState> for ShortcutState {
    fn from(value: controller::ShortcutState) -> Self {
        match value {
            controller::ShortcutState::Bound(bindings) => Self::Bound {
                bindings: bindings.into(),
            },
            controller::ShortcutState::Changed(bindings) => Self::Changed {
                bindings: bindings.into(),
            },
            controller::ShortcutState::Failed(detail) => Self::Failed { detail },
            controller::ShortcutState::Rebinding(bindings) => Self::Rebinding {
                bindings: bindings.into(),
            },
            controller::ShortcutState::RebindEnded(detail) => Self::RebindEnded { detail },
            controller::ShortcutState::ConfigureAnswered(detail) => {
                Self::ConfigureAnswered { detail }
            }
        }
    }
}
impl From<ShortcutState> for controller::ShortcutState {
    fn from(value: ShortcutState) -> Self {
        match value {
            ShortcutState::Bound { bindings } => Self::Bound(bindings.into()),
            ShortcutState::Changed { bindings } => Self::Changed(bindings.into()),
            ShortcutState::Failed { detail } => Self::Failed(detail),
            ShortcutState::Rebinding { bindings } => Self::Rebinding(bindings.into()),
            ShortcutState::RebindEnded { detail } => Self::RebindEnded(detail),
            ShortcutState::ConfigureAnswered { detail } => Self::ConfigureAnswered(detail),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ArticleId {
    pub text: u64,
    pub generation: u64,
}

impl From<ArticleId> for controller::ArticleId {
    fn from(v: ArticleId) -> Self {
        Self::from_parts(v.text, v.generation)
    }
}
impl From<controller::ArticleId> for ArticleId {
    fn from(v: controller::ArticleId) -> Self {
        let (text, generation) = v.parts();
        Self { text, generation }
    }
}
#[uniffi::export(with_foreign)]
pub trait ForeignImage: Send + Sync {
    fn identity(&self) -> u64;
}
#[derive(uniffi::Enum)]
pub enum KeyRead {
    Loaded { key: String },
    Failed { failure: KeyReadFailure },
}

/// A loaded key that is empty or fails validation maps to `KeyError::Empty`.
impl From<KeyRead> for Result<addict_deepl::key::Secret, addict_deepl::key::KeyError> {
    fn from(v: KeyRead) -> Self {
        match v {
            KeyRead::Loaded { key } => {
                addict_deepl::key::Secret::new(&key).map_err(|_| addict_deepl::key::KeyError::Empty)
            }
            KeyRead::Failed { failure } => Err(failure.into()),
        }
    }
}
