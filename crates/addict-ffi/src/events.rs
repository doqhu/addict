use addict_engine::view;

use crate::{
    ArticleId, CaptureResult, English, FileChoiceResult, InputSource, KeyRead, KeyStoreResult,
    Language, LoginItemResult, LoginItemShown, Permission, PlaybackResult, RecognizeResult,
    SelectionResult, ShortcutState, Timing, controller,
};
#[derive(uniffi::Enum)]
pub enum LookupEvent {
    Woke,
    CopyPressed,
    DismissPressed,
    Reopened,
    PanelClosed,
    QuitRequested,
    RestartPressed,
    FieldCleared,
    FieldSubmitted,
    Back,
    Forward,
    SettingsOpened,
    ClearCachePressed,
    RetryPressed,
    ConfigurePressed,
    DownloadPressed,
    ImportPressed,
    FileChosen {
        id: u64,
        result: FileChoiceResult,
    },
    AskAgain,
    PermissionChanged {
        accessibility: Permission,
        screen_recording: Permission,
    },
    OpenPressed {
        url: String,
    },
    PlayPressed {
        article: ArticleId,
        url: String,
    },
    Played {
        id: u64,
        result: PlaybackResult,
    },
    FieldEdited {
        text: String,
        replaced: bool,
        source: Option<InputSource>,
    },
    CapturePressed {
        activation_token: Option<String>,
    },
    PickerStarted {
        id: u64,
    },
    AreaCaptured {
        id: u64,
        result: CaptureResult,
        capture_ms: Option<u64>,
    },
    TextRecognized {
        id: u64,
        result: RecognizeResult,
        timing: Timing,
    },
    ReadPressed {
        sequence: u64,
    },
    LookUpCopiedText {
        sequence: u64,
    },
    SelectionRead {
        id: u64,
        result: SelectionResult,
    },
    WordChosen {
        text: u64,
        index: u64,
    },
    SenseChosen {
        article: ArticleId,
        index: u64,
    },
    GlossChosen {
        article: ArticleId,
        index: u64,
    },
    SynonymChosen {
        article: ArticleId,
        word: String,
    },
    LookUpEnglish {
        article: ArticleId,
        index: u64,
        word: String,
    },
    ReadingChosen {
        language: Language,
    },
    MyLanguageChosen {
        language: Language,
    },
    SetPressed {
        language: Language,
    },
    SetReadingSource {
        source: Option<InputSource>,
    },
    EnglishChosen {
        english: English,
    },
    InterfaceChosen {
        choice: crate::InterfaceChoice,
    },
    AtOnceChosen {
        on: bool,
    },
    SaveKey {
        key: KeyEntry,
    },
    KeyChanged {
        key: KeyRead,
    },
    RemoveKeyPressed,
    KeyRemoved {
        id: u64,
        result: KeyStoreResult,
    },
    KeyStored {
        id: u64,
        result: KeyStoreResult,
    },
    LoginItemToggled {
        on: bool,
    },
    LoginItemSet {
        id: u64,
        result: LoginItemResult,
        runner_missing: bool,
    },
    LoginItemRead {
        shown: Option<LoginItemShown>,
        runner_missing: bool,
    },
    ShortcutChanged {
        state: ShortcutState,
    },
    OfferPresented {
        id: u64,
    },
    OfferContinuePressed {
        id: u64,
    },
    OfferBackPressed {
        id: u64,
    },
    OfferStartPressed {
        id: u64,
    },
    OfferDownloadPressed {
        id: u64,
    },
    OfferNotNowPressed {
        id: u64,
    },
    OfferCancelPressed {
        id: u64,
        name: Option<String>,
    },
    DefinitionAction {
        article: ArticleId,
        choice: ArticleChoice,
    },
}
impl From<LookupEvent> for controller::Event {
    fn from(value: LookupEvent) -> Self {
        match value {
            LookupEvent::Woke => Self::Woke,
            LookupEvent::CopyPressed => Self::CopyPressed,
            LookupEvent::DismissPressed => Self::DismissPressed,
            LookupEvent::Reopened => Self::Reopened,
            LookupEvent::PanelClosed => Self::PanelClosed,
            LookupEvent::QuitRequested => Self::QuitRequested,
            LookupEvent::RestartPressed => Self::RestartPressed,
            LookupEvent::FieldCleared => Self::FieldCleared,
            LookupEvent::FieldSubmitted => Self::FieldSubmitted,
            LookupEvent::Back => Self::Back,
            LookupEvent::Forward => Self::Forward,
            LookupEvent::SettingsOpened => Self::SettingsOpened,
            LookupEvent::ClearCachePressed => Self::ClearCachePressed,
            LookupEvent::RetryPressed => Self::RetryPressed,
            LookupEvent::ConfigurePressed => Self::ConfigurePressed,
            LookupEvent::DownloadPressed => Self::DownloadPressed,
            LookupEvent::ImportPressed => Self::ImportPressed,
            LookupEvent::FileChosen { id, result } => Self::FileChosen {
                id: id.into(),
                result: result.into(),
            },
            LookupEvent::AskAgain => Self::AskAgain,
            LookupEvent::PermissionChanged {
                accessibility,
                screen_recording,
            } => Self::PermissionChanged(controller::Permissions {
                accessibility: accessibility.into(),
                screen_recording: screen_recording.into(),
            }),
            LookupEvent::OpenPressed { url } => Self::OpenPressed { url },
            LookupEvent::PlayPressed { article, url } => Self::PlayPressed {
                article: article.into(),
                url,
            },
            LookupEvent::Played { id, result } => Self::Played {
                id: id.into(),
                result: result.into(),
            },
            LookupEvent::FieldEdited {
                text,
                replaced,
                source,
            } => Self::FieldEdited {
                text,
                replaced,
                source: source.map(Into::into),
            },
            LookupEvent::CapturePressed { activation_token } => {
                Self::CapturePressed { activation_token }
            }
            LookupEvent::PickerStarted { id } => Self::PickerStarted { id: id.into() },
            LookupEvent::AreaCaptured {
                id,
                result,
                capture_ms,
            } => Self::AreaCaptured {
                id: id.into(),
                result: result.into(),
                capture_ms,
            },
            LookupEvent::TextRecognized { id, result, timing } => Self::TextRecognized {
                id: id.into(),
                result: result.into(),
                timing: timing.into(),
            },
            LookupEvent::ReadPressed { sequence } => Self::ReadPressed { sequence },
            LookupEvent::LookUpCopiedText { sequence } => Self::LookUpCopiedText { sequence },
            LookupEvent::SelectionRead { id, result } => Self::SelectionRead {
                id: id.into(),
                result: result.into(),
            },
            LookupEvent::WordChosen { text, index } => Self::WordChosen {
                text,
                index: index as usize,
            },
            LookupEvent::SenseChosen { article, index } => Self::SenseChosen {
                article: article.into(),
                index: index as usize,
            },
            LookupEvent::GlossChosen { article, index } => Self::GlossChosen {
                article: article.into(),
                index: index as usize,
            },
            LookupEvent::SynonymChosen { article, word } => Self::SynonymChosen {
                article: article.into(),
                word,
            },
            LookupEvent::LookUpEnglish {
                article,
                index,
                word,
            } => Self::LookUpEnglish {
                article: article.into(),
                index: index as usize,
                word,
            },
            LookupEvent::ReadingChosen { language } => Self::ReadingChosen(language.into()),
            LookupEvent::MyLanguageChosen { language } => Self::MyLanguageChosen(language.into()),
            LookupEvent::SetPressed { language } => Self::SetPressed(language.into()),
            LookupEvent::SetReadingSource { source } => {
                Self::SetReadingSource(source.map(Into::into))
            }
            LookupEvent::EnglishChosen { english } => Self::EnglishChosen(english.into()),
            LookupEvent::InterfaceChosen { choice } => Self::InterfaceChosen(choice.into()),
            LookupEvent::AtOnceChosen { on } => Self::AtOnceChosen(on),
            LookupEvent::SaveKey { key } => Self::SaveKey(key.into()),
            LookupEvent::KeyChanged { key } => Self::KeyChanged(key.into()),
            LookupEvent::RemoveKeyPressed => Self::RemoveKeyPressed,
            LookupEvent::KeyRemoved { id, result } => Self::KeyRemoved {
                id: id.into(),
                result: result.into(),
            },
            LookupEvent::KeyStored { id, result } => Self::KeyStored {
                id: id.into(),
                result: result.into(),
            },
            LookupEvent::LoginItemToggled { on } => Self::LoginItemToggled(on),
            LookupEvent::LoginItemSet {
                id,
                result,
                runner_missing,
            } => Self::LoginItemSet {
                id: id.into(),
                result: result.into(),
                runner_missing,
            },
            LookupEvent::LoginItemRead {
                shown,
                runner_missing,
            } => Self::LoginItemRead {
                shown: shown.map(Into::into),
                runner_missing,
            },
            LookupEvent::ShortcutChanged { state } => Self::ShortcutChanged(state.into()),
            LookupEvent::OfferPresented { id } => Self::OfferPresented(id.into()),
            LookupEvent::OfferContinuePressed { id } => Self::OfferContinuePressed(id.into()),
            LookupEvent::OfferBackPressed { id } => Self::OfferBackPressed(id.into()),
            LookupEvent::OfferStartPressed { id } => Self::OfferStartPressed(id.into()),
            LookupEvent::OfferDownloadPressed { id } => Self::OfferDownloadPressed(id.into()),
            LookupEvent::OfferNotNowPressed { id } => Self::OfferNotNowPressed(id.into()),
            LookupEvent::OfferCancelPressed { id, name } => {
                Self::OfferCancelPressed(id.into(), name)
            }
            LookupEvent::DefinitionAction { article, choice } => Self::DefinitionAction {
                article: article.into(),
                choice: choice.into(),
            },
        }
    }
}

// Events only travel into Rust. Check the controller side exhaustively too,
// so adding an event or extending a payload calls for a bridge decision.
const _: fn(controller::Event) = |event| {
    use controller::Event::*;
    match event {
        Woke
        | CopyPressed
        | DismissPressed
        | Reopened
        | PanelClosed
        | QuitRequested
        | RestartPressed
        | FieldCleared
        | FieldSubmitted
        | Back
        | Forward
        | SettingsOpened
        | ClearCachePressed
        | RetryPressed
        | ConfigurePressed
        | DownloadPressed
        | ImportPressed
        | AskAgain
        | ReadingChosen(_)
        | MyLanguageChosen(_)
        | SetPressed(_)
        | SetReadingSource(_)
        | EnglishChosen(_)
        | InterfaceChosen(_)
        | AtOnceChosen(_)
        | RemoveKeyPressed
        | SaveKey(_)
        | KeyChanged(_)
        | LoginItemToggled(_)
        | ShortcutChanged(_)
        | OfferPresented(_)
        | OfferContinuePressed(_)
        | OfferBackPressed(_)
        | OfferStartPressed(_)
        | OfferDownloadPressed(_)
        | OfferNotNowPressed(_)
        | OfferCancelPressed(_, _)
        | PermissionChanged(controller::Permissions {
            accessibility: _,
            screen_recording: _,
        })
        | OpenPressed { url: _ }
        | PlayPressed { article: _, url: _ }
        | Played { id: _, result: _ }
        | FieldEdited {
            text: _,
            replaced: _,
            source: _,
        }
        | CapturePressed {
            activation_token: _,
        }
        | PickerStarted { id: _ }
        | AreaCaptured {
            id: _,
            result: _,
            capture_ms: _,
        }
        | TextRecognized {
            id: _,
            result: _,
            timing: _,
        }
        | ReadPressed { sequence: _ }
        | LookUpCopiedText { sequence: _ }
        | SelectionRead { id: _, result: _ }
        | WordChosen { text: _, index: _ }
        | SenseChosen {
            article: _,
            index: _,
        }
        | GlossChosen {
            article: _,
            index: _,
        }
        | SynonymChosen {
            article: _,
            word: _,
        }
        | LookUpEnglish {
            article: _,
            index: _,
            word: _,
        }
        | KeyRemoved { id: _, result: _ }
        | KeyStored { id: _, result: _ }
        | LoginItemSet {
            id: _,
            result: _,
            runner_missing: _,
        }
        | LoginItemRead {
            shown: _,
            runner_missing: _,
        }
        | FileChosen { id: _, result: _ }
        | DefinitionAction {
            article: _,
            choice: _,
        } => {}
    }
};

#[derive(uniffi::Enum)]
pub enum KeyEntry {
    Entered { key: String },
    Invalid,
    Io { os_error: i32 },
}

impl From<KeyEntry> for Result<addict_deepl::key::Secret, addict_deepl::key::WriteError> {
    fn from(v: KeyEntry) -> Self {
        match v {
            KeyEntry::Entered { key } => addict_deepl::key::Secret::new(&key),
            KeyEntry::Invalid => Err(addict_deepl::key::WriteError::Invalid),
            KeyEntry::Io { os_error } => Err(addict_deepl::key::WriteError::Io(
                std::io::Error::from_raw_os_error(os_error).kind(),
            )),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ArticleChoice {
    Sense { index: u64 },
    Gloss { index: u64 },
}
impl From<ArticleChoice> for view::Choice {
    fn from(value: ArticleChoice) -> Self {
        match value {
            ArticleChoice::Sense { index } => Self::Sense(index as usize),
            ArticleChoice::Gloss { index } => Self::Gloss(index as usize),
        }
    }
}
impl From<view::Choice> for ArticleChoice {
    fn from(value: view::Choice) -> Self {
        match value {
            view::Choice::Sense(index) => Self::Sense {
                index: index as u64,
            },
            view::Choice::Gloss(index) => Self::Gloss {
                index: index as u64,
            },
        }
    }
}
