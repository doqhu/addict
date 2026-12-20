//! What the Settings window says about its state: the startup switch, the
//! cache and the DeepL key, and the shortcut bindings. The controller makes
//! these texts; the shells only put them on screen. Every text here is pure,
//! and none of them holds the key.

use addict_core::failure::{
    Ended,
    key_store::KeyStoreFailure,
    login_item::{StartupEnd, StartupFailure},
};
use addict_core::translation::{English, Source};
use addict_core::{i18n::Msg, msg, tr};
use addict_deepl::key::{KeyError, WriteError};

use super::{Binding, failure_reason};
use crate::cache::Footprint;

/// The line under a switch that a legacy entry keeps on.
pub const STARTUP_LEGACY: Msg = msg!(
    "An older login entry is active and may open the window at \
     login. Turn this off and on again to replace it."
);

/// The line when a change passed its limit, which covers the whole job: the
/// portal may have acted already, or may still.
pub const STARTUP_TIMED_OUT: Msg = msg!(
    "The Background portal did not answer in time, and the \
     change may still take effect. Turn this off and on again to repair it."
);

/// The line when the state could not be read in time.
pub const STARTUP_UNREAD: Msg = msg!("The saved startup state could not be read.");

/// The line when the runner of the startup jobs is gone.
pub const STARTUP_NO_RUNNER: Msg = msg!("Startup cannot be changed: the runner is not available.");

/// The line for a failure of the portal.
fn startup_failure_text(failure: &StartupFailure) -> String {
    tr!(
        "Startup was not changed: {reason}.",
        reason = failure_reason(failure)
    )
}

/// What the switch shows, and the line under it, after a change that started
/// from the confirmed state `last`. Never on without a confirmation.
pub fn startup_end_text(end: &StartupEnd, last: bool) -> (bool, String) {
    match end {
        StartupEnd::Done(on) => (*on, String::new()),
        StartupEnd::NotAsked(reason) => (
            last,
            tr!("Startup was not changed: {reason}.", reason = reason),
        ),
        StartupEnd::Failed(failure) => (last, startup_failure_text(failure)),
        StartupEnd::Revoked { save } => (
            false,
            tr!(
                "Startup was turned back off, as its state could not be saved: {save}.",
                save = save
            ),
        ),
        StartupEnd::NotRevoked { save, revoke } => (
            false,
            tr!(
                "Startup could not be saved ({save}) and could not be turned back off ({revoke}): \
                 addict may still start at login. Turn this on and off again to repair it.",
                save = save,
                revoke = failure_reason(revoke)
            ),
        ),
        StartupEnd::DisabledUnsaved { save } => (
            false,
            format!(
                "Startup is off, but this could not be saved: {save}. This switch may show on \
                 next time."
            ),
        ),
    }
}

/// The line when the portal could not run the change at all.
pub fn startup_unfinished_text() -> String {
    "Startup was not changed: the request did not run.".to_owned()
}

/// Where the size of the cache stands, as the window says it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CacheState {
    /// The size is being read.
    Checking,
    /// The cache holds this.
    Read(Footprint),
    /// The size could not be read: no runner, a timeout or a panic.
    Unknown,
}

/// The line of the size of the cache. No wildcard arm: a new state does not
/// compile until it is given its line.
pub fn cache_text(state: CacheState) -> String {
    match state {
        CacheState::Checking => tr!("Checking the cache…").to_owned(),
        CacheState::Read(footprint) if footprint.rows == 0 => tr!("The cache is empty.").to_owned(),
        CacheState::Read(footprint) => {
            tr!("The cache holds {size}.", size = size_text(footprint.bytes))
        }
        CacheState::Unknown => tr!("The size of the cache could not be read.").to_owned(),
    }
}

/// `bytes` in decimal units, one decimal from a kilobyte up: `1.2 MB`.
pub fn size_text(bytes: u64) -> String {
    const KB: u64 = 1_000;
    const MB: u64 = 1_000_000;
    // Integer arithmetic: tenths, rounded half up.
    let tenths = |unit: u64| (bytes * 10 + unit / 2) / unit;
    if bytes < KB {
        tr!("{bytes} bytes", bytes = bytes)
    } else if tenths(KB) < 10_000 {
        let tenths = tenths(KB);
        tr!(
            "{whole}.{tenth} kB",
            whole = tenths / 10,
            tenth = tenths % 10
        )
    } else {
        let tenths = tenths(MB);
        tr!(
            "{whole}.{tenth} MB",
            whole = tenths / 10,
            tenth = tenths % 10
        )
    }
}

/// The line after a clear of the cache: nothing on success, else why the
/// cache was not cleared.
pub fn clear_text(result: Result<(), &str>) -> String {
    match result {
        Ok(()) => String::new(),
        Err(reason) => tr!("The cache was not cleared: {reason}", reason = reason),
    }
}

/// Where the DeepL key stands, as the window says it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeyState {
    /// The startup read is still in progress.
    Checking,
    /// The source holds a key of the Free plan.
    Free,
    /// The source holds a key of the Pro plan.
    Pro,
    /// The key could not be loaded.
    Refused(KeyError),
}

impl KeyState {
    /// Projects the active key into its plan or refusal for display.
    pub fn of(source: &addict_deepl::key::KeySource) -> Self {
        match source.snapshot() {
            None => Self::Checking,
            Some(Ok(key)) if key.is_free() => Self::Free,
            Some(Ok(_)) => Self::Pro,
            Some(Err(error)) => Self::Refused(error),
        }
    }
}

/// The line of a key state. No wildcard arm: a new state does not compile
/// until it is given its line.
pub fn key_text(state: KeyState) -> &'static str {
    match state {
        KeyState::Checking => tr!("Checking…"),
        KeyState::Refused(KeyError::NoDirectory) => {
            tr!("No place for the key file: set an absolute XDG_CONFIG_HOME or HOME.")
        }
        KeyState::Free => tr!("A DeepL key of the Free plan is set."),
        KeyState::Pro => tr!("A DeepL key of the Pro plan is set."),
        KeyState::Refused(KeyError::Missing) => tr!("There is no key file."),
        KeyState::Refused(KeyError::Unreadable) => tr!("The key file cannot be read."),
        KeyState::Refused(KeyError::TooOpen) => {
            tr!("The key file must have permissions 0600; it was not read.")
        }
        KeyState::Refused(KeyError::Empty) => tr!("The key file holds no key."),
    }
}

/// The line after a save of the key: nothing on success, else why the key
/// was not saved. The reason never holds the key.
pub fn save_text(result: Result<(), &str>) -> String {
    match result {
        Ok(()) => String::new(),
        Err(reason) => tr!("The key was not saved: {reason}.", reason = reason),
    }
}

/// Why a key is not saved when the environment names no configuration
/// directory.
pub const NO_KEY_PLACE: Msg =
    msg!("there is no place for the key file: set an absolute XDG_CONFIG_HOME or HOME");

/// The key's line when the write of the key file did not answer in time:
/// it may still have been written, so nothing is claimed.
pub const SAVE_UNANSWERED: Msg =
    msg!("The save did not answer in time; the line above shows the active key state.");

/// The hint line that names where the key is saved.
pub fn saved_in_text(key_file: Option<&std::path::Path>) -> String {
    key_file.map_or_else(
        || tr!("There is no place to save the key.").to_owned(),
        |path| tr!("Saved in {path}", path = path.display()),
    )
}

/// The line for one outcome of a store of the key. No key text is in it.
pub fn key_store_text(failure: &Ended<KeyStoreFailure>) -> String {
    match failure {
        Ended::Shell(KeyStoreFailure::Invalid) => {
            let detail = WriteError::Invalid.to_string();
            save_text(Err(&detail))
        }
        Ended::Shell(KeyStoreFailure::NoPlace) => save_text(Err(NO_KEY_PLACE.tr())),
        Ended::Shell(KeyStoreFailure::Unavailable) => {
            save_text(Err(tr!("the runner is not available")))
        }
        Ended::Shell(KeyStoreFailure::Cancelled) => String::new(),
        Ended::Shell(KeyStoreFailure::Failed(detail)) => save_text(Err(detail)),
        Ended::DeadlinePassed => SAVE_UNANSWERED.tr().to_owned(),
        Ended::Unfinished => save_text(Err(tr!("the write did not run"))),
    }
}

/// What the window says about the shortcut: the trigger the portal bound, or
/// where the attempt stands.
pub fn trigger_text(binding: &Binding, trigger: Option<&str>) -> String {
    match (binding, trigger) {
        (Binding::Bound, Some(trigger)) if !trigger.trim().is_empty() => trigger.to_owned(),
        (Binding::Bound, _) => tr!("Unassigned. Choose a key in Configure shortcuts…").to_owned(),
        (Binding::Attempting, _) => tr!("Binding the shortcut…").to_owned(),
        (Binding::NotBound { detail }, _) => tr!("Not bound: {detail}", detail = detail),
    }
}

/// The line after the portal answered the request for its dialog.
pub fn change_text(answer: Option<&str>) -> String {
    match answer {
        None => tr!(
            "The system's dialog configures both shortcuts. Assignments update here immediately."
        )
        .to_owned(),
        Some(message) => tr!(
            "The shortcut cannot be changed from here: {message}",
            message = message
        ),
    }
}

/// Configure shortcuts needs a session, and no new binding running.
pub fn change_sensitive(bound: bool, rebinding: bool) -> bool {
    bound && !rebinding
}

/// The line while a new binding has the system's dialog open.
pub const REBINDING: Msg = msg!("Choose the keys in the system's dialog.");

/// The line when the window is shown again: empty, unless a new binding is
/// running, which is why the button is off.
pub fn reopened_status(rebinding: bool) -> &'static str {
    if rebinding { REBINDING.tr() } else { "" }
}

/// The line after a new binding ended: what the worker said, or that the keys
/// that were chosen are in place.
pub fn rebind_text(message: Option<&str>) -> String {
    message.map_or_else(|| tr!("The new keys are set.").to_owned(), str::to_owned)
}

/// The line when Configure shortcuts was pressed without a bound session.
pub const CHANGE_UNBOUND: Msg =
    msg!("Shortcut configuration needs a portal session. Retry the connection first.");

/// The class of the block of a key state.
pub fn key_tone(state: KeyState) -> &'static str {
    match state {
        KeyState::Checking => "pending",
        KeyState::Free | KeyState::Pro => "good",
        KeyState::Refused(_) => "bad",
    }
}

/// What the empty key field asks for: a set key is replaced, not entered.
pub fn key_placeholder(state: KeyState) -> &'static str {
    match key_tone(state) {
        "good" => tr!("Paste a new key to replace it"),
        _ => tr!("Paste a DeepL key"),
    }
}

/// What takes the keyboard focus when a capture ended without text.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FailedEndFocus {
    Capture,
    Retry,
}

/// The focus after a capture without text under `binding`: Capture, for the
/// retry, or Retry when it is offered. No wildcard arm: a new state does not
/// compile until it is given its focus.
pub fn failed_end_focus(binding: &Binding) -> FailedEndFocus {
    match binding {
        Binding::NotBound { .. } => FailedEndFocus::Retry,
        Binding::Attempting | Binding::Bound => FailedEndFocus::Capture,
    }
}

/// The name of a language in the my-language row. No wildcard arm: a new
/// language does not compile until it is named.
pub fn my_language_name(language: Source) -> &'static str {
    match language {
        Source::En => tr!("English"),
        Source::Es => tr!("Spanish"),
        Source::Ca => tr!("Catalan"),
        Source::Ru => tr!("Russian"),
    }
}

/// The names of the my-language row, in the order of its choices.
pub fn my_language_names() -> Vec<&'static str> {
    Source::ALL.into_iter().map(my_language_name).collect()
}

/// The name of a spelling of English in the English spelling row. No
/// wildcard arm: a new variant does not compile until it is named.
pub fn english_name(english: English) -> &'static str {
    match english {
        English::Us => tr!("US"),
        English::Gb => tr!("British"),
    }
}

/// The name of the switch that translates a copied sentence at once.
pub const AT_ONCE_NAME: Msg = msg!("Translate sentence at once");

/// The line under it: what the switch does.
pub const AT_ONCE_HINT: Msg = msg!(
    "A sentence read by the shortcut is translated online without a \
     click on a word."
);

/// The names of the English spelling row, in the order of its choices.
pub fn english_names() -> Vec<&'static str> {
    English::ALL.into_iter().map(english_name).collect()
}

pub const INTERFACE_LANGUAGE: Msg = msg!("Interface language");
/// Under the Interface language row while the window is in another language
/// than the chosen one.
pub const INTERFACE_HINT: Msg = msg!("The new language shows after a restart.");

/// The names of the interface languages, in the order of
/// [`InterfaceChoice::ALL`](crate::ui_language::InterfaceChoice::ALL). Each language names
/// itself, so that its speaker finds it in any interface.
pub fn interface_names() -> [&'static str; 5] {
    [
        tr!("System language"),
        "English",
        "Español",
        "Català",
        "Русский",
    ]
}
pub const MY_LANGUAGE: Msg = msg!("My language");
pub const ENGLISH_SPELLING: Msg = msg!("English spelling");
pub const START_AT_LOGIN: Msg = msg!("Start at login");
pub const DEEP_L_KEY: Msg = msg!("DeepL key");
pub const SAVE_KEY: Msg = msg!("Save key");
pub const KEY_NOTE: Msg = msg!("The key is never shown back here.");
pub const CLEAR_CACHE: Msg = msg!("Clear cache");
pub const DOWNLOAD_DICTIONARIES: Msg = msg!("Download dictionaries");
pub const READ_SHORTCUT: Msg = msg!("Selection or clipboard");
pub const CAPTURE_SHORTCUT: Msg = msg!("Screen region (OCR)");
pub const SHORTCUT_CONFLICT: Msg = msg!("This shortcut is already used by Addict.");
pub const REMOVE_KEY: Msg = msg!("Remove key");
pub const CACHE: Msg = msg!("Cache");
pub use super::first_run::MY_LANGUAGE_HINT;
pub const REMOVE_UNANSWERED: Msg =
    msg!("The removal did not answer in time; the line above shows the active key state.");

pub fn keychain_key_text(state: KeyState) -> &'static str {
    match state {
        KeyState::Refused(KeyError::Missing) => tr!("There is no DeepL key."),
        KeyState::Refused(_) => tr!("The DeepL key could not be read from the Keychain."),
        _ => key_text(state),
    }
}

pub fn remove_text(failure: &Ended<KeyStoreFailure>) -> String {
    let reason = match failure {
        Ended::Shell(KeyStoreFailure::Invalid) => tr!("the request was invalid"),
        Ended::Shell(KeyStoreFailure::NoPlace) => NO_KEY_PLACE.tr(),
        Ended::Shell(KeyStoreFailure::Unavailable) => tr!("the runner is not available"),
        Ended::Shell(KeyStoreFailure::Cancelled) => return String::new(),
        Ended::Shell(KeyStoreFailure::Failed(detail)) => detail,
        Ended::DeadlinePassed => return REMOVE_UNANSWERED.tr().to_owned(),
        Ended::Unfinished => tr!("the removal did not run"),
    };
    tr!("The key was not removed: {reason}.", reason = reason)
}
