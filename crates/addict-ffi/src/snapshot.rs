use std::os::unix::ffi::OsStrExt;

use addict_engine::view;

use crate::{
    Article, ArticleChoice, ArticleId, Bindings, English, InputSource, KeyReadFailure, Language,
    Listed, Permission, controller,
};
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum WindowState {
    Empty,
    Waiting { source: InputSource },
    Dictionary { source: InputSource },
    Contextual { source: InputSource },
}
impl From<addict_core::input::WindowState> for WindowState {
    fn from(value: addict_core::input::WindowState) -> Self {
        match value {
            addict_core::input::WindowState::Empty => Self::Empty,
            addict_core::input::WindowState::Waiting { source } => Self::Waiting {
                source: source.into(),
            },
            addict_core::input::WindowState::Dictionary { source } => Self::Dictionary {
                source: source.into(),
            },
            addict_core::input::WindowState::Contextual { source } => Self::Contextual {
                source: source.into(),
            },
        }
    }
}
impl From<WindowState> for addict_core::input::WindowState {
    fn from(value: WindowState) -> Self {
        match value {
            WindowState::Empty => Self::Empty,
            WindowState::Waiting { source } => Self::Waiting {
                source: source.into(),
            },
            WindowState::Dictionary { source } => Self::Dictionary {
                source: source.into(),
            },
            WindowState::Contextual { source } => Self::Contextual {
                source: source.into(),
            },
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum KeyState {
    Checking,
    Free,
    Pro,
    Refused { failure: KeyReadFailure },
}
impl From<view::KeyState> for KeyState {
    fn from(value: view::KeyState) -> Self {
        match value {
            view::KeyState::Checking => Self::Checking,
            view::KeyState::Free => Self::Free,
            view::KeyState::Pro => Self::Pro,
            view::KeyState::Refused(failure) => Self::Refused {
                failure: failure.into(),
            },
        }
    }
}
impl From<KeyState> for view::KeyState {
    fn from(value: KeyState) -> Self {
        match value {
            KeyState::Checking => Self::Checking,
            KeyState::Free => Self::Free,
            KeyState::Pro => Self::Pro,
            KeyState::Refused { failure } => Self::Refused(failure.into()),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum Binding {
    Attempting,
    Bound,
    NotBound { detail: String },
}
impl From<view::Binding> for Binding {
    fn from(value: view::Binding) -> Self {
        match value {
            view::Binding::Attempting => Self::Attempting,
            view::Binding::Bound => Self::Bound,
            view::Binding::NotBound { detail } => Self::NotBound { detail },
        }
    }
}
impl From<Binding> for view::Binding {
    fn from(value: Binding) -> Self {
        match value {
            Binding::Attempting => Self::Attempting,
            Binding::Bound => Self::Bound,
            Binding::NotBound { detail } => Self::NotBound { detail },
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum OnlineState {
    Translated,
    Pending,
    Failed,
}
impl From<view::OnlineState> for OnlineState {
    fn from(value: view::OnlineState) -> Self {
        match value {
            view::OnlineState::Translated => Self::Translated,
            view::OnlineState::Pending => Self::Pending,
            view::OnlineState::Failed => Self::Failed,
        }
    }
}
impl From<OnlineState> for view::OnlineState {
    fn from(value: OnlineState) -> Self {
        match value {
            OnlineState::Translated => Self::Translated,
            OnlineState::Pending => Self::Pending,
            OnlineState::Failed => Self::Failed,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum OnlineKind {
    Word,
    Lone,
    Sentence,
}
impl From<view::OnlineKind> for OnlineKind {
    fn from(value: view::OnlineKind) -> Self {
        match value {
            view::OnlineKind::Word => Self::Word,
            view::OnlineKind::Lone => Self::Lone,
            view::OnlineKind::Sentence => Self::Sentence,
        }
    }
}
impl From<OnlineKind> for view::OnlineKind {
    fn from(value: OnlineKind) -> Self {
        match value {
            OnlineKind::Word => Self::Word,
            OnlineKind::Lone => Self::Lone,
            OnlineKind::Sentence => Self::Sentence,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum IndexState {
    Open,
    Missing,
    Unreadable,
}
impl From<addict_engine::dictionaries::State> for IndexState {
    fn from(value: addict_engine::dictionaries::State) -> Self {
        match value {
            addict_engine::dictionaries::State::Open => Self::Open,
            addict_engine::dictionaries::State::Missing => Self::Missing,
            addict_engine::dictionaries::State::Unreadable => Self::Unreadable,
        }
    }
}
impl From<IndexState> for addict_engine::dictionaries::State {
    fn from(value: IndexState) -> Self {
        match value {
            IndexState::Open => Self::Open,
            IndexState::Missing => Self::Missing,
            IndexState::Unreadable => Self::Unreadable,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum QueueState {
    Queued,
    Installed,
    Cancelled,
    Running { received: u64 },
    Failed { detail: String },
}
impl From<view::first_run::RowState> for QueueState {
    fn from(value: view::first_run::RowState) -> Self {
        match value {
            view::first_run::RowState::Queued => Self::Queued,
            view::first_run::RowState::Installed => Self::Installed,
            view::first_run::RowState::Cancelled => Self::Cancelled,
            view::first_run::RowState::Running { received } => Self::Running { received },
            view::first_run::RowState::Failed(detail) => Self::Failed { detail },
        }
    }
}
impl From<QueueState> for view::first_run::RowState {
    fn from(value: QueueState) -> Self {
        match value {
            QueueState::Queued => Self::Queued,
            QueueState::Installed => Self::Installed,
            QueueState::Cancelled => Self::Cancelled,
            QueueState::Running { received } => Self::Running { received },
            QueueState::Failed { detail } => Self::Failed(detail),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum PlaybackState {
    Fetching,
    Playing,
    Ended { credit: Option<String> },
    Failed { detail: String },
}
impl From<controller::PlaybackState> for PlaybackState {
    fn from(value: controller::PlaybackState) -> Self {
        match value {
            controller::PlaybackState::Fetching => Self::Fetching,
            controller::PlaybackState::Playing => Self::Playing,
            controller::PlaybackState::Ended { credit } => Self::Ended { credit },
            controller::PlaybackState::Failed(detail) => Self::Failed { detail },
        }
    }
}
impl From<PlaybackState> for controller::PlaybackState {
    fn from(value: PlaybackState) -> Self {
        match value {
            PlaybackState::Fetching => Self::Fetching,
            PlaybackState::Playing => Self::Playing,
            PlaybackState::Ended { credit } => Self::Ended { credit },
            PlaybackState::Failed { detail } => Self::Failed(detail),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Footprint {
    pub rows: u64,
    pub bytes: u64,
}
impl From<Footprint> for addict_engine::cache::Footprint {
    fn from(value: Footprint) -> Self {
        let Footprint { rows, bytes } = value;
        Self { rows, bytes }
    }
}
impl From<addict_engine::cache::Footprint> for Footprint {
    fn from(value: addict_engine::cache::Footprint) -> Self {
        let addict_engine::cache::Footprint { rows, bytes } = value;
        Self { rows, bytes }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CacheState {
    Checking,
    Unknown,
    Read { footprint: Footprint },
}
impl From<view::CacheState> for CacheState {
    fn from(value: view::CacheState) -> Self {
        match value {
            view::CacheState::Checking => Self::Checking,
            view::CacheState::Unknown => Self::Unknown,
            view::CacheState::Read(footprint) => Self::Read {
                footprint: footprint.into(),
            },
        }
    }
}
impl From<CacheState> for view::CacheState {
    fn from(value: CacheState) -> Self {
        match value {
            CacheState::Checking => Self::Checking,
            CacheState::Unknown => Self::Unknown,
            CacheState::Read { footprint } => Self::Read(footprint.into()),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Settings {
    pub my_language: Language,
    pub reading: Language,
    pub english: English,
    pub english_shown: bool,
    pub at_once: bool,
    pub interface: crate::InterfaceChoice,
    pub interface_restart: bool,
    pub languages_read: bool,
    pub my_chosen: u64,
    pub key: KeyState,
    pub key_line: String,
    pub key_text: String,
    pub key_placeholder: String,
    pub key_place: String,
    pub key_removable: bool,
    pub shortcuts_hint: Option<String>,
    pub cache_text: String,
    pub import_text: String,
    pub import_busy: bool,
    pub key_entry_clears: u64,
    pub cache: CacheState,
    pub cache_line: String,
    pub login_on: bool,
    pub login_confirmed: bool,
    pub login_sensitive: bool,
    pub login_line: String,
    pub runner_missing: bool,
    pub binding: Binding,
    pub bindings: Bindings,
    pub rebinding: bool,
    pub status_line: String,
}
impl Settings {
    fn from_view(
        value: controller::SettingsView,
        location: &controller::KeyLocation,
        import: &view::file_choice::ImportState,
    ) -> Self {
        use view::settings::*;
        let controller::SettingsView {
            my_language,
            reading,
            english,
            english_shown,
            at_once,
            interface,
            interface_restart,
            languages_read,
            my_chosen,
            key,
            key_line,
            key_removable,
            external_key_store,
            shortcuts_hint,
            key_entry_clears,
            cache,
            cache_line,
            login_on,
            login_confirmed,
            login_sensitive,
            login_line,
            runner_missing,
            binding,
            bindings,
            rebinding,
            status_line,
        } = value;
        Self {
            my_language: my_language.into(),
            reading: reading.into(),
            english: english.into(),
            english_shown,
            at_once,
            interface: interface.into(),
            interface_restart,
            languages_read,
            my_chosen,
            key: key.into(),
            key_text: if external_key_store {
                keychain_key_text(key)
            } else {
                key_text(key)
            }
            .into(),
            key_placeholder: key_placeholder(key).into(),
            key_place: match location {
                controller::KeyLocation::File(path) => saved_in_text(Some(path)),
                controller::KeyLocation::Hint(hint) => hint.clone(),
            },
            key_removable,
            shortcuts_hint,
            cache_text: cache_text(cache),
            import_text: import.text(),
            import_busy: import.busy(),
            key_line,
            key_entry_clears,
            cache: cache.into(),
            cache_line,
            login_on,
            login_confirmed,
            login_sensitive,
            login_line,
            runner_missing,
            binding: binding.into(),
            bindings: bindings.into(),
            rebinding,
            status_line,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SettingsLabels {
    pub my_language: String,
    pub my_language_hint: String,
    pub english_spelling: String,
    pub at_once: String,
    pub at_once_hint: String,
    pub start_at_login: String,
    pub deep_l_key: String,
    pub save_key: String,
    pub remove_key: String,
    pub key_note: String,
    pub cache: String,
    pub clear_cache: String,
    pub download_dictionaries: String,
    pub read_shortcut: String,
    pub capture_shortcut: String,
    pub shortcut_conflict: String,
    pub import_label: String,
    pub import_button: String,
    pub import_title: String,
    pub interface_language: String,
    pub interface_hint: String,
    pub interface_restart: String,
    /// One name for each of `interface_choices()`, in that order.
    pub interface_names: Vec<String>,
    pub my_language_names: Vec<String>,
    pub english_names: Vec<String>,
}

impl SettingsLabels {
    fn shared() -> Self {
        use view::{file_choice::*, settings::*};
        Self {
            my_language: MY_LANGUAGE.tr().into(),
            my_language_hint: MY_LANGUAGE_HINT.tr().into(),
            english_spelling: ENGLISH_SPELLING.tr().into(),
            at_once: AT_ONCE_NAME.tr().into(),
            at_once_hint: AT_ONCE_HINT.tr().into(),
            start_at_login: START_AT_LOGIN.tr().into(),
            deep_l_key: DEEP_L_KEY.tr().into(),
            save_key: SAVE_KEY.tr().into(),
            remove_key: REMOVE_KEY.tr().into(),
            key_note: KEY_NOTE.tr().into(),
            cache: CACHE.tr().into(),
            clear_cache: CLEAR_CACHE.tr().into(),
            download_dictionaries: DOWNLOAD_DICTIONARIES.tr().into(),
            read_shortcut: READ_SHORTCUT.tr().into(),
            capture_shortcut: CAPTURE_SHORTCUT.tr().into(),
            shortcut_conflict: SHORTCUT_CONFLICT.tr().into(),
            import_label: IMPORT_LABEL.tr().into(),
            import_button: IMPORT_BUTTON.tr().into(),
            import_title: IMPORT_TITLE.tr().into(),
            interface_language: INTERFACE_LANGUAGE.into(),
            interface_hint: INTERFACE_HINT.into(),
            interface_restart: view::fatal::RESTART.into(),
            interface_names: interface_names().map(str::to_owned).into(),
            my_language_names: my_language_names().into_iter().map(str::to_owned).collect(),
            english_names: english_names().into_iter().map(str::to_owned).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Playback {
    pub id: u64,
    pub url: String,
    pub state: PlaybackState,
}
impl From<controller::PlaybackView> for Playback {
    fn from(value: controller::PlaybackView) -> Self {
        let controller::PlaybackView { id, url, state } = value;
        Self {
            id: id.into(),
            url,
            state: state.into(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Fatal {
    pub heading: String,
    pub text: String,
    pub restart: String,
}
impl From<controller::FatalView> for Fatal {
    fn from(value: controller::FatalView) -> Self {
        let controller::FatalView {
            heading,
            text,
            restart,
        } = value;
        Self {
            heading,
            text,
            restart,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OnlineRow {
    pub label: String,
    pub line: String,
    pub state: OnlineState,
    pub word: bool,
    pub kind: OnlineKind,
    pub no_key: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AnswerLine {
    pub text: String,
    pub state: OnlineState,
}

impl From<view::AnswerLine<'_>> for AnswerLine {
    fn from((text, state): view::AnswerLine<'_>) -> Self {
        Self {
            text: text.into_owned(),
            state: state.into(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Answer {
    pub label: String,
    pub word: Option<AnswerLine>,
    pub sentence: Option<AnswerLine>,
    pub pills: Vec<String>,
    pub missing: Option<String>,
    pub source: String,
    pub whole: Option<Listed>,
    pub no_key: bool,
}

impl From<view::Answer<'_>> for Answer {
    fn from(value: view::Answer<'_>) -> Self {
        Self {
            label: value.label.into(),
            word: value.word.map(Into::into),
            sentence: value.sentence.map(Into::into),
            pills: value.pills.to_vec(),
            missing: value.missing.map(Into::into),
            source: value.source.into(),
            whole: value.whole.map(Into::into),
            no_key: value.no_key,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ReadingOption {
    pub language: Language,
    pub label: String,
    pub name: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PanelLabels {
    pub title: String,
    pub capture: String,
    pub reading: String,
    pub more_pronunciations: String,
    pub pronunciation_preview: u64,
    pub synonym_preview: u64,
    pub show_less: String,
    pub play: String,
    pub commons_file: String,
    pub no_key_line: String,
    pub no_key_hint: String,
    pub add_key: String,
    pub gloss_no_key: String,
    pub look_up_english: String,
    pub whole_word: String,
    pub form: String,
    pub analysis_dash: String,
    pub analysis_separator: String,
}

impl PanelLabels {
    fn shared() -> Self {
        Self {
            title: "Addict".into(),
            capture: view::CAPTURE_LABEL.tr().into(),
            reading: view::LANGUAGE_TOOLTIP.tr().into(),
            more_pronunciations: view::MORE_PRONUNCIATIONS.tr().into(),
            pronunciation_preview: view::PRONUNCIATION_PREVIEW as u64,
            synonym_preview: view::SYNONYM_PREVIEW as u64,
            show_less: view::SHOW_LESS.tr().into(),
            play: view::PLAY_TOOLTIP.tr().into(),
            commons_file: view::COMMONS_FILE_LABEL.tr().into(),
            no_key_line: view::NO_KEY_LINE.tr().into(),
            no_key_hint: view::NO_KEY_HINT.tr().into(),
            add_key: view::ADD_KEY_LABEL.tr().into(),
            gloss_no_key: view::GLOSS_NO_KEY.tr().into(),
            look_up_english: view::LOOK_UP_ENGLISH.tr().into(),
            whole_word: view::WHOLE_WORD_LABEL.tr().into(),
            form: view::FORM_TAG.tr().into(),
            analysis_dash: view::ANALYSIS_DASH.into(),
            analysis_separator: view::ANALYSIS_SEPARATOR.into(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum BannerAction {
    Copy { label: String },
    Retry { label: String },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PanelBanner {
    pub text: String,
    pub detail: Option<String>,
    pub action: Option<BannerAction>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct DefinitionAction {
    pub label: String,
    pub enabled: bool,
}
impl From<view::OnlineRow<'_>> for OnlineRow {
    fn from(value: view::OnlineRow<'_>) -> Self {
        let view::OnlineRow {
            label,
            line,
            state,
            word,
            kind,
            no_key,
        } = value;
        Self {
            label: label.into(),
            line: line.into(),
            state: state.into(),
            word,
            kind: kind.into(),
            no_key,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Published {
    pub name: String,
    pub format: u32,
    pub size: u64,
    pub sha256: String,
    pub title: String,
    pub size_text: String,
    pub credit: Option<String>,
}
impl From<addict_dictionary::release::Published> for Published {
    fn from(value: addict_dictionary::release::Published) -> Self {
        let size_text = view::first_run::offered_text(&value);
        let addict_dictionary::release::Published {
            name,
            format,
            size,
            sha256,
        } = value;
        let title = view::first_run::describe(&name)
            .map_or_else(|| name.clone(), |(_, title)| title.to_owned());
        let credit = view::first_run::row_credit_text(&name);
        Self {
            title,
            size_text,
            credit,
            name,
            format,
            size,
            sha256,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Imported {
    pub path: Vec<u8>,
    pub edition: String,
    pub headwords: u64,
    pub exception_forms: u64,
}
impl From<addict_dictionary::import::Imported> for Imported {
    fn from(value: addict_dictionary::import::Imported) -> Self {
        let addict_dictionary::import::Imported {
            path,
            edition,
            headwords,
            exception_forms,
        } = value;
        Self {
            path: path.as_os_str().as_bytes().to_vec(),
            edition,
            headwords: headwords as u64,
            exception_forms: exception_forms as u64,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ImportState {
    Idle,
    Choosing,
    Importing,
    Imported { index: Imported },
    Failed { detail: String },
}
impl From<view::file_choice::ImportState> for ImportState {
    fn from(value: view::file_choice::ImportState) -> Self {
        match value {
            view::file_choice::ImportState::Idle => Self::Idle,
            view::file_choice::ImportState::Choosing => Self::Choosing,
            view::file_choice::ImportState::Importing => Self::Importing,
            view::file_choice::ImportState::Imported(index) => Self::Imported {
                index: index.into(),
            },
            view::file_choice::ImportState::Failed(detail) => Self::Failed { detail },
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Indexes {
    pub definitions: IndexState,
    pub translations: IndexState,
    pub spanish: IndexState,
    pub catalan: IndexState,
    pub presence: Vec<String>,
}
impl From<addict_engine::dictionaries::Indexes> for Indexes {
    fn from(value: addict_engine::dictionaries::Indexes) -> Self {
        let addict_engine::dictionaries::Indexes {
            definitions,
            translations,
            spanish,
            catalan,
            presence,
        } = value;
        Self {
            definitions: definitions.into(),
            translations: translations.into(),
            spanish: spanish.into(),
            catalan: catalan.into(),
            presence: addict_dictionary::sources::ROWS
                .iter()
                .filter_map(|row| {
                    addict_dictionary::release::source_of(row.index)
                        .filter(|source| presence.contains(*source))
                        .map(|_| row.index.to_owned())
                })
                .collect(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct QueueRow {
    pub index: Published,
    pub state: QueueState,
    pub status_text: String,
    pub percent: u64,
    pub reason: Option<String>,
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum OfferPhase {
    Listing {
        step: Option<FirstRunStep>,
    },
    Installing,
    Ended {
        heading: String,
        text: String,
        complete: bool,
    },
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FirstRunStep {
    MyLanguage,
    Shortcuts,
    Confirm,
}

impl From<controller::FirstRunStep> for FirstRunStep {
    fn from(value: controller::FirstRunStep) -> Self {
        match value {
            controller::FirstRunStep::MyLanguage => Self::MyLanguage,
            controller::FirstRunStep::Shortcuts => Self::Shortcuts,
            controller::FirstRunStep::Confirm => Self::Confirm,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ShortcutAction {
    Read,
    Capture,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FirstRunShortcut {
    pub action: ShortcutAction,
    pub title: String,
    pub description: String,
    pub binding: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FirstRun {
    pub step_line: Option<String>,
    pub total_line: String,
    pub shortcuts_body: String,
    pub shortcuts: Vec<FirstRunShortcut>,
    pub how_it_works: Vec<String>,
    pub ready_line: String,
}

impl From<controller::FirstRunView> for FirstRun {
    fn from(value: controller::FirstRunView) -> Self {
        let controller::FirstRunView {
            step_line,
            total_line,
            shortcuts_body,
            shortcuts,
            how_it_works,
            ready_line,
        } = value;
        let shortcuts = shortcuts
            .into_iter()
            .filter_map(|row| {
                let controller::FirstRunShortcut {
                    title,
                    description,
                    binding,
                } = row;
                let action = match title {
                    title if title == view::settings::READ_SHORTCUT.tr() => ShortcutAction::Read,
                    title if title == view::settings::CAPTURE_SHORTCUT.tr() => {
                        ShortcutAction::Capture
                    }
                    _ => return None,
                };
                Some(FirstRunShortcut {
                    action,
                    title: title.into(),
                    description: description.into(),
                    binding,
                })
            })
            .collect();
        Self {
            step_line,
            total_line,
            shortcuts_body,
            shortcuts,
            how_it_works: how_it_works
                .into_iter()
                .enumerate()
                .map(|(index, point)| format!("{}. {point}", index + 1))
                .collect(),
            ready_line,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct OfferLabels {
    pub window_title: String,
    pub title: String,
    pub heading: String,
    pub eyebrow: String,
    pub language_body: String,
    pub my_language: String,
    pub my_language_hint: String,
    pub shortcuts_heading: String,
    pub shortcuts_note: String,
    /// The heading and note of the shortcuts step when it lists one shortcut.
    pub shortcut_heading: String,
    pub shortcut_note: String,
    pub how_it_works: String,
    pub body: String,
    pub installing_heading: String,
    pub installing_body: String,
    pub ready_body: String,
    pub after_failure: String,
    pub start: String,
    pub credit: String,
    pub not_now: String,
    pub close: String,
    pub cancel: String,
    pub cancel_all: String,
    pub retry: String,
    pub recovery_heading: String,
    pub continue_button: String,
    pub back: String,
    pub download: String,
}

impl OfferLabels {
    fn shared() -> Self {
        use view::first_run::*;
        Self {
            window_title: WINDOW_TITLE.tr().into(),
            title: TITLE.tr().into(),
            heading: HEADING.tr().into(),
            eyebrow: EYEBROW.tr().into(),
            language_body: LANGUAGE_BODY.tr().into(),
            my_language: MY_LANGUAGE.tr().into(),
            my_language_hint: MY_LANGUAGE_HINT.tr().into(),
            shortcuts_heading: SHORTCUTS_HEADING.tr().into(),
            shortcuts_note: SHORTCUTS_NOTE.tr().into(),
            shortcut_heading: SHORTCUT_HEADING.tr().into(),
            shortcut_note: SHORTCUT_NOTE.tr().into(),
            how_it_works: HOW_IT_WORKS.tr().into(),
            body: BODY.tr().into(),
            installing_heading: INSTALLING_HEADING.tr().into(),
            installing_body: INSTALLING_BODY.tr().into(),
            ready_body: READY_BODY.tr().into(),
            after_failure: AFTER_FAILURE.tr().into(),
            start: START.tr().into(),
            credit: CREDIT.tr().into(),
            not_now: NOT_NOW.tr().into(),
            close: CLOSE.tr().into(),
            cancel: CANCEL.tr().into(),
            cancel_all: CANCEL_ALL.tr().into(),
            retry: RETRY.tr().into(),
            recovery_heading: RECOVERY_HEADING.tr().into(),
            continue_button: CONTINUE.tr().into(),
            back: BACK.tr().into(),
            download: DOWNLOAD.tr().into(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct OfferProgress {
    pub current: String,
    pub bytes: String,
    pub counts: String,
    pub fraction: f64,
    pub step: Option<String>,
}

impl From<view::first_run::Progress> for OfferProgress {
    fn from(progress: view::first_run::Progress) -> Self {
        let view::first_run::Progress {
            current,
            bytes,
            counts,
            fraction,
            step,
        } = progress;
        Self {
            current,
            bytes,
            counts,
            fraction,
            step,
        }
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Offer {
    pub id: u64,
    pub recovery: bool,
    pub my_language: Language,
    pub listed: Vec<Published>,
    pub phase: OfferPhase,
    pub queue: Option<Vec<QueueRow>>,
    pub progress: Option<OfferProgress>,
    pub first_run: Option<FirstRun>,
    pub eyebrow: String,
}
impl From<controller::OfferView> for Offer {
    fn from(v: controller::OfferView) -> Self {
        use view::first_run::{self, RowState};

        let progress = v.queue().map(|queue| first_run::progress(queue).into());
        let queue = v.queue().map(|queue| {
            queue
                .rows()
                .iter()
                .cloned()
                .map(|(index, state)| {
                    let status_text = if !v.recovery && matches!(state, RowState::Running { .. }) {
                        first_run::INSTALLING.tr().to_owned()
                    } else {
                        state.text(index.size)
                    };
                    let percent = match &state {
                        RowState::Running { received } => first_run::percent(*received, index.size),
                        RowState::Installed => 100,
                        RowState::Queued | RowState::Failed(_) | RowState::Cancelled => 0,
                    };
                    let reason = match &state {
                        RowState::Failed(message) => {
                            Some(first_run::reason_text(&index.name, message))
                        }
                        _ => None,
                    };
                    QueueRow {
                        index: index.into(),
                        state: state.into(),
                        status_text,
                        percent,
                        reason,
                    }
                })
                .collect()
        });
        let (id, recovery, my_language, listed, phase, first_run) = v.into_parts();
        Self {
            id: id.into(),
            recovery,
            my_language: my_language.into(),
            first_run: first_run.map(Into::into),
            eyebrow: view::first_run::eyebrow_text(recovery, listed.len()),
            listed: listed.into_iter().map(Into::into).collect(),
            queue,
            progress,
            phase: match phase {
                controller::OfferPhase::Listing { step } => OfferPhase::Listing {
                    step: step.map(Into::into),
                },
                controller::OfferPhase::Installing(_) => OfferPhase::Installing,
                controller::OfferPhase::Ended {
                    heading,
                    text,
                    complete,
                } => OfferPhase::Ended {
                    heading,
                    text,
                    complete,
                },
            },
        }
    }
}
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Downloads {
    pub indexes: Option<Indexes>,
    pub offer: Option<Offer>,
    pub settings_busy: bool,
    pub settings_line: String,
    pub import: ImportState,
    pub present: u64,
}
impl From<controller::DownloadsView> for Downloads {
    fn from(value: controller::DownloadsView) -> Self {
        let controller::DownloadsView {
            indexes,
            offer,
            settings_busy,
            settings_line,
            import,
            present,
        } = value;
        Self {
            indexes: indexes.map(Into::into),
            offer: offer.map(Into::into),
            settings_busy,
            settings_line,
            import: import.into(),
            present,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ByteRange {
    pub start: u64,
    pub end: u64,
}
impl From<std::ops::Range<usize>> for ByteRange {
    fn from(v: std::ops::Range<usize>) -> Self {
        Self {
            start: v.start as u64,
            end: v.end as u64,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SentenceContext {
    pub number: u64,
    pub range: ByteRange,
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Input {
    pub word: String,
    pub sentence: Option<String>,
    pub source: InputSource,
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum KeyLocation {
    File { path: Vec<u8> },
    Hint { hint: String },
}
impl From<controller::KeyLocation> for KeyLocation {
    fn from(value: controller::KeyLocation) -> Self {
        match value {
            controller::KeyLocation::File(path) => Self::File {
                path: path.as_os_str().as_bytes().to_vec(),
            },
            controller::KeyLocation::Hint(hint) => Self::Hint { hint },
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Permissions {
    pub accessibility: Permission,
    pub screen_recording: Permission,
}
impl From<controller::Permissions> for Permissions {
    fn from(v: controller::Permissions) -> Self {
        let controller::Permissions {
            accessibility,
            screen_recording,
        } = v;
        Self {
            accessibility: accessibility.into(),
            screen_recording: screen_recording.into(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct LookupSnapshot {
    pub revision: u64,
    pub field_text: String,
    pub field_revision: u64,
    pub field_placeholder: String,
    pub source: String,
    pub status: String,
    pub article: Option<Article>,
    pub article_id: ArticleId,
    pub choice: Option<ArticleChoice>,
    pub choice_revision: u64,
    pub input_source: InputSource,
    pub window_state: WindowState,
    pub read_sequence: u64,
    pub ocr_field_revision: Option<u64>,
    pub capture_sensitive: bool,
    pub source_failure: Option<String>,
    pub source_copy: Option<String>,
    pub permissions: Permissions,
    pub key_location: KeyLocation,
    pub online: Vec<OnlineRow>,
    pub sentence: String,
    pub words: Vec<ByteRange>,
    pub chosen: Option<u64>,
    pub can_back: bool,
    pub can_forward: bool,
    pub back_tooltip: String,
    pub forward_tooltip: String,
    pub text_number: u64,
    pub reading_source: Option<InputSource>,
    pub input: Option<Input>,
    pub context: Option<SentenceContext>,
    pub looking_up: bool,
    pub answered: Option<Language>,
    pub settings: Settings,
    pub settings_labels: SettingsLabels,
    pub offer_labels: OfferLabels,
    pub downloads: Downloads,
    pub playback: Option<Playback>,
    pub fatal: Option<Fatal>,
    pub pressed: Language,
    pub panel_labels: PanelLabels,
    pub reading_options: Vec<ReadingOption>,
    pub banner: Option<PanelBanner>,
    pub answer: Option<Answer>,
    pub definition_action: Option<DefinitionAction>,
    pub lone_word_tip: Option<String>,
}
impl From<controller::ViewState> for LookupSnapshot {
    fn from(state: controller::ViewState) -> Self {
        let article_id = state.article_id().into();
        let controller::ViewState {
            revision,
            field:
                controller::Field {
                    text: field_text,
                    revision: field_revision,
                },
            read_sequence,
            ocr_field_revision,
            capture_sensitive,
            source_failure,
            source_copy,
            permissions,
            key_location,
            shown,
            choice_revision,
            online,
            window_state,
            source,
            sentence,
            words,
            chosen,
            can_back,
            can_forward,
            back_tooltip,
            forward_tooltip,
            text_number,
            reading_source,
            input,
            context,
            looking_up,
            answered,
            settings,
            downloads,
            playback,
            fatal,
        } = state;
        let labels = view::texts(window_state, source);
        let my = settings.my_language;
        let reading_options = addict_core::translation::reading_languages(my)
            .into_iter()
            .map(|language| ReadingOption {
                language: language.into(),
                label: view::language_label(language).into(),
                name: view::dictionary_language(language).into(),
            })
            .collect();
        let banner = project_banner(
            source_failure.as_deref(),
            source_copy.is_some(),
            &settings.binding,
            downloads.indexes,
            my,
        );
        let (action_visible, action_enabled) = shown.definition_action();
        let definition_action = action_visible.then(|| DefinitionAction {
            label: view::definition_action_label(my).into(),
            enabled: action_enabled,
        });
        let answer_language = shown.translating().answer_language(shown.lookup());
        let contents = shown.lookup().map(|lookup| {
            view::choice_texts(
                lookup,
                shown.choice(),
                shown.definition(),
                key_location.as_view_location(),
                shown.elsewhere(),
                shown.translating(),
            )
        });
        let answer = view::answer_texts(
            contents
                .as_ref()
                .and_then(|texts| texts.translations.as_ref()),
            &online,
            answer_language,
        )
        .map(Into::into);
        let lone_word_tip = (words.len() == 1
            && contents
                .as_ref()
                .is_some_and(|texts| texts.senses.len() > 1))
        .then(|| view::LONE_WORD_TIP.tr().into());
        let article = contents.map(|texts| Article {
            headword: input.as_ref().map(|i| i.word().to_owned()),
            message: texts
                .line
                .as_deref()
                .map(str::to_owned)
                .or_else(|| texts.elsewhere.clone()),
            definitions_label: texts.senses_label.to_owned(),
            definitions: texts
                .senses
                .iter()
                .map(|s| s.definition.to_owned())
                .collect(),
            contents: texts.into(),
        });
        let settings = Settings::from_view(settings, &key_location, &downloads.import);
        Self {
            revision,
            field_text,
            field_revision,
            field_placeholder: view::FIELD_PLACEHOLDER.tr().into(),
            source: labels.source.into(),
            status: labels.status.into(),
            article,
            article_id,
            choice: shown.choice().map(Into::into),
            choice_revision,
            pressed: shown.translating().pressed.into(),
            input_source: source.into(),
            window_state: window_state.into(),
            read_sequence,
            ocr_field_revision,
            capture_sensitive,
            source_failure,
            source_copy,
            permissions: permissions.into(),
            key_location: key_location.into(),
            online: online.into_iter().map(Into::into).collect(),
            sentence,
            words: words.into_iter().map(Into::into).collect(),
            chosen: chosen.map(|i| i as u64),
            can_back,
            can_forward,
            back_tooltip,
            forward_tooltip,
            text_number,
            reading_source: reading_source.map(Into::into),
            input: input.map(|i| Input {
                word: i.word().to_owned(),
                sentence: i.sentence().map(str::to_owned),
                source: i.source().into(),
            }),
            context: context.map(|(number, range)| SentenceContext {
                number: number as u64,
                range: range.into(),
            }),
            looking_up,
            answered: answered.map(Into::into),
            settings,
            settings_labels: SettingsLabels::shared(),
            offer_labels: OfferLabels::shared(),
            downloads: downloads.into(),
            playback: playback.map(Into::into),
            fatal: fatal.map(Into::into),
            panel_labels: PanelLabels::shared(),
            reading_options,
            banner,
            answer,
            definition_action,
            lone_word_tip,
        }
    }
}

fn project_banner(
    failure: Option<&str>,
    can_copy: bool,
    binding: &view::Binding,
    indexes: Option<addict_engine::dictionaries::Indexes>,
    my: addict_core::translation::Source,
) -> Option<PanelBanner> {
    if let Some(text) = failure {
        return Some(PanelBanner {
            text: text.into(),
            detail: None,
            action: can_copy.then(|| BannerAction::Copy {
                label: view::COPY_LABEL.tr().into(),
            }),
        });
    }
    if let Some(binding) = view::binding_texts(binding).filter(|binding| binding.retry) {
        return Some(PanelBanner {
            text: binding.text.into(),
            detail: binding.detail.map(Into::into),
            action: Some(BannerAction::Retry {
                label: view::RETRY_LABEL.tr().into(),
            }),
        });
    }
    let text = view::indexes_text(indexes?, my);
    (!text.is_empty()).then_some(PanelBanner {
        text,
        detail: None,
        action: None,
    })
}
