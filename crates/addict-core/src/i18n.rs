//! The texts of the interface in the language of the interface.
//!
//! The English text in the code is the key of its translations, which are in
//! `locale/<code>.po`. A text with no translation shows in English; the test
//! `catalogs` makes sure that there is none.
//!
//! [`tr!`](crate::tr) translates a text where it is used,
//! [`trn!`](crate::trn) one that counts something, and
//! [`msg!`](crate::msg) marks one kept in a constant, which its user
//! translates with [`Msg::tr`]. Each takes literals only, as the test reads
//! them from the sources. A key may begin with a context and `|`, for an
//! English text with two translations; the context is never shown.
//!
//! The language is one for the process: a shell sets it once, before it
//! builds its first window, and a newly chosen language waits for the next
//! start. Until then, and so in the tests, it is English. It has nothing to
//! do with My language, the language that words are explained in.

use std::{
    collections::HashMap,
    fmt,
    sync::{
        OnceLock,
        atomic::{AtomicU8, Ordering},
    },
};

use crate::translation::Source as Language;

static ACTIVE: AtomicU8 = AtomicU8::new(0);

/// Sets the language of the interface for the whole process.
pub fn set_language(language: Language) {
    let index = Language::ALL.iter().position(|known| *known == language);
    ACTIVE.store(index.unwrap_or(0) as u8, Ordering::Relaxed);
}

/// The language the interface is in.
pub fn language() -> Language {
    Language::ALL[usize::from(ACTIVE.load(Ordering::Relaxed))]
}

/// The first language of `locales` that the interface has, English if it has
/// none. A locale is a tag such as `ca`, `es-MX` or `ru_RU.UTF-8`.
pub fn of_locales<'a>(locales: impl IntoIterator<Item = &'a str>) -> Language {
    locales
        .into_iter()
        .find_map(|locale| {
            let code = locale.split(['-', '_', '.', '@']).next()?;
            Language::of_code(&code.trim().to_ascii_lowercase())
        })
        .unwrap_or_default()
}

/// A text in a constant, not translated yet. Made by [`msg!`](crate::msg).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Msg(&'static str);

impl Msg {
    #[doc(hidden)]
    pub const fn new(key: &'static str) -> Self {
        Self(key)
    }

    /// The text in the language of the interface.
    pub fn tr(self) -> &'static str {
        tr(self.0)
    }

    /// The text in `language`, whatever the interface is in.
    pub fn tr_in(self, language: Language) -> &'static str {
        tr_in(language, self.0)
    }
}

impl fmt::Display for Msg {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.tr())
    }
}

impl From<Msg> for String {
    fn from(message: Msg) -> Self {
        message.tr().to_owned()
    }
}

/// Marks a literal for translation, for a constant.
#[macro_export]
macro_rules! msg {
    ($key:literal) => {
        $crate::i18n::Msg::new($key)
    };
}

/// The translation of a literal: a `&'static str`, or a `String` when values
/// for its `{names}` follow.
#[macro_export]
macro_rules! tr {
    ($key:literal) => {
        $crate::i18n::tr($key)
    };
    ($key:literal, $($name:ident = $value:expr),+ $(,)?) => {
        $crate::i18n::fill(
            $crate::i18n::tr($key),
            &[$((stringify!($name), &$value as &dyn ::std::fmt::Display)),+],
        )
    };
}

/// The translation of a text that counts `count` things, from its English
/// singular and plural. `{count}` is the number.
#[macro_export]
macro_rules! trn {
    ($count:expr, $one:literal, $many:literal $(, $name:ident = $value:expr)* $(,)?) => {{
        let count = $count as u64;
        $crate::i18n::fill(
            $crate::i18n::trn($one, $many, count),
            &[
                ("count", &count as &dyn ::std::fmt::Display)
                $(, (stringify!($name), &$value as &dyn ::std::fmt::Display))*
            ],
        )
    }};
}

/// The translation of `key` into the language of the interface.
pub fn tr(key: &'static str) -> &'static str {
    tr_in(language(), key)
}

/// The translation of `key` into `language`.
pub fn tr_in(language: Language, key: &'static str) -> &'static str {
    find(language, key).unwrap_or_else(|| without_context(key))
}

/// As [`tr`], for a key that is not a literal of the program: one from the
/// Swift shell.
pub fn tr_text(key: &str) -> String {
    find(language(), key)
        .unwrap_or_else(|| without_context(key))
        .to_owned()
}

/// The form for `count` things in the language of the interface.
pub fn trn(one: &'static str, many: &'static str, count: u64) -> &'static str {
    trn_in(language(), one, many, count)
}

/// The form for `count` things in `language`.
pub fn trn_in(
    language: Language,
    one: &'static str,
    many: &'static str,
    count: u64,
) -> &'static str {
    catalog(language)
        .and_then(|catalog| catalog.get(one)?.get(plural_form(language, count)))
        .copied()
        .unwrap_or(without_context(if count == 1 { one } else { many }))
}

/// Puts each value in place of its `{name}`. A value is never searched for
/// names, so it can hold any text.
pub fn fill(template: &str, values: &[(&str, &dyn fmt::Display)]) -> String {
    let mut text = String::with_capacity(template.len());
    let mut rest = template;
    while let Some(open) = rest.find('{') {
        text.push_str(&rest[..open]);
        rest = &rest[open..];
        let Some(close) = rest.find('}') else { break };
        match values.iter().find(|(name, _)| *name == &rest[1..close]) {
            Some((_, value)) => text.push_str(&value.to_string()),
            None => text.push_str(&rest[..=close]),
        }
        rest = &rest[close + 1..];
    }
    text.push_str(rest);
    text
}

fn without_context(key: &str) -> &str {
    key.split_once('|').map_or(key, |(_, text)| text)
}

fn find(language: Language, key: &str) -> Option<&'static str> {
    catalog(language)?.get(key)?.first().copied()
}

/// How many plural forms `language` has.
pub fn plural_forms(language: Language) -> usize {
    match language {
        Language::En | Language::Es | Language::Ca => 2,
        Language::Ru => 3,
    }
}

/// The index of the plural form for `count`.
fn plural_form(language: Language, count: u64) -> usize {
    match language {
        Language::En | Language::Es | Language::Ca => usize::from(count != 1),
        Language::Ru => match (count % 10, count % 100) {
            (1, tens) if tens != 11 => 0,
            (2..=4, tens) if !(12..=14).contains(&tens) => 1,
            _ => 2,
        },
    }
}

/// The translations of each key: one, or one for each plural form.
pub type Catalog = HashMap<&'static str, Vec<&'static str>>;

/// The catalog of `language`, read on its first use and kept; none for
/// English, which is in the code.
pub fn catalog(language: Language) -> Option<&'static Catalog> {
    static ES: OnceLock<Catalog> = OnceLock::new();
    static CA: OnceLock<Catalog> = OnceLock::new();
    static RU: OnceLock<Catalog> = OnceLock::new();
    let (cell, po) = match language {
        Language::En => return None,
        Language::Es => (&ES, include_str!("../locale/es.po")),
        Language::Ca => (&CA, include_str!("../locale/ca.po")),
        Language::Ru => (&RU, include_str!("../locale/ru.po")),
    };
    Some(cell.get_or_init(|| parse(po)))
}

/// Reads the subset of the PO format that the catalogs use: `msgid`,
/// `msgid_plural`, `msgstr` and `msgstr[n]`, each with lines that continue
/// it. The header, whose key is empty, is left out.
fn parse(po: &str) -> Catalog {
    #[derive(Default)]
    struct Entry {
        key: String,
        texts: Vec<String>,
    }
    enum At {
        Key,
        Plural,
        Text,
    }
    let mut catalog = Catalog::new();
    let mut entry = Entry::default();
    let mut at = At::Plural;
    let mut keep = |entry: Entry| {
        if !entry.key.is_empty() && entry.texts.iter().all(|text| !text.is_empty()) {
            let texts = entry.texts.into_iter().map(leak).collect();
            catalog.insert(leak(entry.key), texts);
        }
    };
    for line in po.lines().map(str::trim) {
        let (word, quoted) = match line.find('"') {
            Some(quote) if !line.starts_with('#') => (line[..quote].trim(), &line[quote..]),
            _ => continue,
        };
        match word {
            "" => {}
            "msgid" => {
                keep(std::mem::take(&mut entry));
                at = At::Key;
            }
            "msgid_plural" => at = At::Plural,
            _ => {
                entry.texts.push(String::new());
                at = At::Text;
            }
        }
        match at {
            At::Key => entry.key.push_str(&unquoted(quoted)),
            At::Plural => {}
            At::Text => {
                if let Some(text) = entry.texts.last_mut() {
                    text.push_str(&unquoted(quoted));
                }
            }
        }
    }
    keep(entry);
    catalog
}

/// A catalog lives as long as the process, as the texts of the code do.
fn leak(text: String) -> &'static str {
    Box::leak(text.into_boxed_str())
}

fn unquoted(quoted: &str) -> String {
    let inner = quoted
        .strip_prefix('"')
        .and_then(|rest| rest.strip_suffix('"'))
        .unwrap_or(quoted);
    let mut text = String::with_capacity(inner.len());
    let mut characters = inner.chars();
    while let Some(character) = characters.next() {
        match character {
            '\\' => match characters.next() {
                Some('n') => text.push('\n'),
                Some(other) => text.push(other),
                None => {}
            },
            other => text.push(other),
        }
    }
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn locales_choose_the_first_known_language() {
        for (locales, language) in [
            (&["ru_RU.UTF-8"][..], Language::Ru),
            (&["es-MX", "en-US"], Language::Es),
            (&["ca@valencia"], Language::Ca),
            (&["fr-FR", "ca-ES", "es-ES"], Language::Ca),
            (&["C.UTF-8"], Language::En),
            (&["", "de"], Language::En),
            (&[], Language::En),
        ] {
            assert_eq!(of_locales(locales.iter().copied()), language, "{locales:?}");
        }
    }

    #[test]
    fn russian_counts_have_three_forms() {
        for (count, form) in [
            (0, 2),
            (1, 0),
            (2, 1),
            (5, 2),
            (11, 2),
            (12, 2),
            (21, 0),
            (24, 1),
        ] {
            assert_eq!(plural_form(Language::Ru, count), form, "{count}");
        }
        assert_eq!(plural_form(Language::Es, 1), 0);
        assert_eq!(plural_form(Language::Ca, 0), 1);
    }

    #[test]
    fn values_replace_names_once() {
        let values: [(&str, &dyn fmt::Display); 2] = [("a", &"{b}"), ("b", &2)];
        assert_eq!(fill("{a} and {b}, {c} {", &values), "{b} and 2, {c} {");
        assert_eq!(
            crate::tr!("no text has this key {n}", n = 3),
            "no text has this key 3"
        );
        assert_eq!(crate::trn!(1_usize, "{count} x", "{count} xs"), "1 x");
        assert_eq!(crate::trn!(2_usize, "{count} x", "{count} xs"), "2 xs");
    }

    #[test]
    fn a_context_is_not_shown() {
        assert_eq!(tr_in(Language::En, "mid|English"), "English");
        assert_eq!(tr_text("mid|English"), "English");
    }

    #[test]
    fn a_catalog_is_read() {
        let catalog = parse(
            "msgid \"\"\nmsgstr \"\"\n\"Language: x\\n\"\n\n#: note \"quoted\"\nmsgid \"a \"\n\"b\"\n\
             msgstr \"say \\\"c\\\"\"\n\nmsgid \"one\"\nmsgid_plural \"many\"\nmsgstr[0] \"x\"\n\
             msgstr[1] \"y\"\n\nmsgid \"empty\"\nmsgstr \"\"\n",
        );
        assert_eq!(catalog.len(), 2);
        assert_eq!(catalog["a b"], ["say \"c\""]);
        assert_eq!(catalog["one"], ["x", "y"]);
    }
}
