//! The language of the interface, for the texts that only the Mac app has.

use std::{collections::HashMap, fmt::Display, path::Path};

use addict_core::i18n;
use addict_engine::ui_language;

use crate::Language;

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum InterfaceChoice {
    System,
    Chosen { language: Language },
}

impl From<ui_language::InterfaceChoice> for InterfaceChoice {
    fn from(value: ui_language::InterfaceChoice) -> Self {
        match value {
            ui_language::InterfaceChoice::System => Self::System,
            ui_language::InterfaceChoice::Language(language) => Self::Chosen {
                language: language.into(),
            },
        }
    }
}

impl From<InterfaceChoice> for ui_language::InterfaceChoice {
    fn from(value: InterfaceChoice) -> Self {
        match value {
            InterfaceChoice::System => Self::System,
            InterfaceChoice::Chosen { language } => Self::Language(language.into()),
        }
    }
}

/// What the start found: the kept choice and the language of the system.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Interface {
    pub choice: InterfaceChoice,
    pub system: Language,
}

impl From<Interface> for ui_language::Interface {
    fn from(Interface { choice, system }: Interface) -> Self {
        Self {
            choice: choice.into(),
            system: system.into(),
        }
    }
}

/// Sets the language of every text from the choice in the directory `config`
/// and the preferred languages of the system. Call it once, before the first
/// text is asked for, and pass the answer in `StartupFacts`.
#[uniffi::export]
pub fn start_interface(config: Option<String>, locales: Vec<String>) -> Interface {
    let ui_language::Interface { choice, system } = ui_language::Interface::start(
        config.as_deref().map(Path::new),
        locales.iter().map(String::as_str),
    );
    Interface {
        choice: choice.into(),
        system: system.into(),
    }
}

/// The code of the language that the texts are in: `en`, `es`, `ca` or `ru`.
#[uniffi::export]
pub fn interface_code() -> String {
    i18n::language().code().to_owned()
}

/// Every choice, in the order of the list in Settings.
#[uniffi::export]
pub fn interface_choices() -> Vec<InterfaceChoice> {
    ui_language::InterfaceChoice::ALL.map(Into::into).into()
}

/// The translation of a text of the Mac app, with each value in place of its
/// `{name}`. The app calls it through `tr`, whose literals the test
/// `catalogs` of addict-core reads.
#[uniffi::export]
pub fn translate(key: String, values: HashMap<String, String>) -> String {
    let values: Vec<(&str, &dyn Display)> = values
        .iter()
        .map(|(name, value)| (name.as_str(), value as &dyn Display))
        .collect();
    i18n::fill(&i18n::tr_text(&key), &values)
}
