//! The languages the desktop asks for, from the variables of the locale.

use std::env;

/// The locales the user prefers, the first one first.
pub fn preferred() -> Vec<String> {
    let value = |name| env::var(name).ok().filter(|value| !value.is_empty());
    from_values(
        value("LC_ALL")
            .or_else(|| value("LC_MESSAGES"))
            .or_else(|| value("LANG")),
        value("LANGUAGE"),
    )
}

/// As gettext reads them: `LANGUAGE` is a list that goes before the locale,
/// and the locale `C` turns it off.
fn from_values(locale: Option<String>, language: Option<String>) -> Vec<String> {
    let locale = locale.unwrap_or_else(|| "C".to_owned());
    if matches!(locale.split('.').next(), Some("C" | "POSIX")) {
        return vec![locale];
    }
    language
        .iter()
        .flat_map(|list| list.split(':'))
        .map(str::to_owned)
        .chain([locale.clone()])
        .collect()
}

/// Sets the language that `ADDICT_SHOT_LANGUAGE` names (`en`, `es`, `ca` or
/// `ru`) for a test that draws a window into a file.
#[cfg(test)]
pub fn set_for_shot() {
    if let Ok(code) = std::env::var("ADDICT_SHOT_LANGUAGE") {
        addict_core::i18n::set_language(addict_core::i18n::of_locales([code.as_str()]));
    }
}

#[cfg(test)]
mod tests {
    use super::from_values;

    #[test]
    fn the_language_list_goes_before_a_real_locale() {
        let values = |locale: &str, language: &str| {
            from_values(Some(locale.to_owned()), Some(language.to_owned()))
        };
        assert_eq!(values("ru_RU.UTF-8", "ca:es"), ["ca", "es", "ru_RU.UTF-8"]);
        assert_eq!(values("C.UTF-8", "ca"), ["C.UTF-8"]);
        assert_eq!(from_values(None, None), ["C"]);
    }
}
