//! The language of the interface kept across restarts: one line, `system`,
//! `en`, `es`, `ca` or `ru`, in the file `interface-language` of the
//! product's configuration directory.
//!
//! The shell reads the file once, before it builds its first window, as the
//! texts of the window depend on it; unlike the other settings it cannot
//! come later. It is written on the runner each time the row of Settings
//! changes, and holds from the next start. A file that is missing, cannot be
//! read or holds anything else is `system`: the language of the desktop.

use std::{
    fs::{self, File},
    io::{self, Read},
    path::{Path, PathBuf},
};

use addict_core::{i18n, translation::Source};

/// The name of the file inside the configuration directory.
const FILE: &str = "interface-language";

/// The content of the file for the language of the desktop.
const SYSTEM: &str = "system";

/// How many bytes of the file are read.
const LIMIT: u64 = 64;

/// What the user chose: the language of the desktop, or one language.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum InterfaceChoice {
    #[default]
    System,
    Language(Source),
}

impl InterfaceChoice {
    /// Every choice, in the order of the list in Settings.
    pub const ALL: [InterfaceChoice; 5] = [
        InterfaceChoice::System,
        InterfaceChoice::Language(Source::En),
        InterfaceChoice::Language(Source::Es),
        InterfaceChoice::Language(Source::Ca),
        InterfaceChoice::Language(Source::Ru),
    ];

    fn code(self) -> &'static str {
        match self {
            Self::System => SYSTEM,
            Self::Language(language) => language.code(),
        }
    }

    fn of_code(code: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|choice| choice.code() == code)
    }
}

/// What a start found: the choice in the file and the desktop's language.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Interface {
    pub choice: InterfaceChoice,
    pub system: Source,
}

impl Interface {
    /// Reads the choice in the configuration directory `config` and sets the
    /// language of the process. `locales` are the desktop's, the preferred
    /// first. A shell calls this once, before its first window.
    pub fn start<'a>(config: Option<&Path>, locales: impl IntoIterator<Item = &'a str>) -> Self {
        let interface = Self {
            choice: read(path(config).as_deref()),
            system: i18n::of_locales(locales),
        };
        i18n::set_language(interface.language());
        interface
    }

    /// The language that the choice means.
    pub fn language(self) -> Source {
        match self.choice {
            InterfaceChoice::System => self.system,
            InterfaceChoice::Language(language) => language,
        }
    }
}

/// The file of the choice, or `None` when no configuration directory was
/// supplied. Nothing is read here.
pub fn path(config: Option<&Path>) -> Option<PathBuf> {
    Some(config?.join(FILE))
}

/// The choice the file at `path` holds.
pub fn read(path: Option<&Path>) -> InterfaceChoice {
    path.and_then(|path| read_code(path).ok())
        .and_then(|content| InterfaceChoice::of_code(content.trim()))
        .unwrap_or_default()
}

/// The first bytes of the regular file at `path`, as text.
fn read_code(path: &Path) -> io::Result<String> {
    // Before opening: opening a pipe would wait for its writer.
    if !fs::metadata(path)?.is_file() {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    let mut content = String::new();
    File::open(path)?.take(LIMIT).read_to_string(&mut content)?;
    Ok(content)
}

/// Writes `choice` to the file at `path` as one line, making its directory
/// when there is none. This writes a file, so it runs on the runner.
pub fn write(path: Option<&Path>, choice: InterfaceChoice) -> io::Result<()> {
    let path = path.ok_or(io::ErrorKind::NotFound)?;
    if let Some(directory) = path.parent() {
        fs::create_dir_all(directory)?;
    }
    fs::write(path, format!("{}\n", choice.code()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_written_choice_is_read_back_and_anything_else_is_the_system() {
        let dir = tempfile::tempdir().expect("the directory of the test");
        let file = path(Some(&dir.path().join("addict")));
        assert_eq!(read(None), InterfaceChoice::System);
        assert_eq!(read(file.as_deref()), InterfaceChoice::System);
        for choice in InterfaceChoice::ALL {
            write(file.as_deref(), choice).expect("written");
            assert_eq!(read(file.as_deref()), choice);
        }
        for content in ["fr\n", "", "ES\n", "es ca\n"] {
            fs::write(file.as_deref().expect("a path"), content).expect("write");
            assert_eq!(
                read(file.as_deref()),
                InterfaceChoice::System,
                "{content:?}"
            );
        }
        assert!(write(None, InterfaceChoice::System).is_err());
    }

    #[test]
    fn a_chosen_language_wins_over_the_system() {
        let mut interface = Interface {
            choice: InterfaceChoice::System,
            system: Source::Ca,
        };
        assert_eq!(interface.language(), Source::Ca);
        interface.choice = InterfaceChoice::Language(Source::En);
        assert_eq!(interface.language(), Source::En);
    }
}
