//! Every text of the interface has a translation in every catalog, and no
//! catalog has a text that the program does not.
//!
//! The texts are read from the sources: the literals of `tr!`, `trn!`,
//! `i18n::trn` and `msg!` in the crates, and of `tr` in the Mac app.

use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::{Path, PathBuf},
};

use addict_core::{i18n, translation::Source as Language};

const TRANSLATED: [Language; 3] = [Language::Es, Language::Ca, Language::Ru];

/// The plural of each text that has one, and where the text is first used.
type Texts = BTreeMap<String, (Option<String>, String)>;

fn repository() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn sources(dir: &Path, extension: &str, found: &mut Vec<PathBuf>) {
    for entry in fs::read_dir(dir).expect("a source directory") {
        let path = entry.expect("an entry").path();
        if path.is_dir() {
            sources(&path, extension, found);
        } else if path.extension().is_some_and(|own| own == extension) {
            found.push(path);
        }
    }
}

/// The string literal that `text` starts with, after white space, and the
/// rest of `text`.
fn literal(text: &str) -> Option<(String, &str)> {
    let text = text.trim_start().strip_prefix('"')?;
    let mut value = String::new();
    let mut characters = text.char_indices();
    while let Some((at, character)) = characters.next() {
        match character {
            '"' => return Some((value, &text[at + 1..])),
            '\\' => match characters.next()?.1 {
                'n' => value.push('\n'),
                '\n' => {
                    let rest = characters.as_str().trim_start();
                    let skipped = characters.as_str().len() - rest.len();
                    if skipped > 0 {
                        characters.nth(characters.as_str()[..skipped].chars().count() - 1);
                    }
                }
                escaped @ ('"' | '\\') => value.push(escaped),
                other => panic!("the escape \\{other} in a text: {value:?}"),
            },
            other => value.push(other),
        }
    }
    None
}

fn texts() -> Texts {
    let root = repository();
    let mut files = Vec::new();
    for entry in fs::read_dir(root.join("crates")).expect("the crates") {
        sources(
            &entry.expect("a crate").path().join("src"),
            "rs",
            &mut files,
        );
    }
    sources(&root.join("macos/Addict"), "swift", &mut files);
    files.retain(|path| !path.ends_with("addict-core/src/i18n.rs"));
    files.sort();

    let mut texts = Texts::new();
    for path in files {
        let swift = path.extension().is_some_and(|own| own == "swift");
        let source = fs::read_to_string(&path).expect("a source");
        // A comment can name a macro.
        let source: String = source
            .lines()
            .filter(|line| !line.trim_start().starts_with("//"))
            .flat_map(|line| [line, "\n"])
            .collect();
        let calls: &[&str] = if swift {
            &["tr("]
        } else {
            &["tr!(", "msg!(", "trn!(", "i18n::trn("]
        };
        for call in calls {
            for (at, _) in source.match_indices(call) {
                let before = source[..at].chars().next_back();
                if before.is_some_and(|c| c.is_alphanumeric() || c == '_') {
                    continue;
                }
                let arguments = &source[at + call.len()..];
                let (key, plural) = if call.contains("trn") {
                    // The count goes before the texts or after them.
                    let from = arguments.find('"').expect("a text to count with");
                    let (one, rest) = literal(&arguments[from..]).expect("a singular");
                    let rest = rest.trim_start().strip_prefix(',').expect("a plural");
                    (one, Some(literal(rest).expect("a plural").0))
                } else if let Some((key, _)) = literal(arguments) {
                    (key, None)
                } else if swift && arguments.starts_with("_ ") {
                    // Where the function is defined.
                    continue;
                } else {
                    panic!("{}: a text must be a literal", path.display());
                };
                let place = path
                    .strip_prefix(&root)
                    .expect("inside the repository")
                    .display()
                    .to_string();
                let (known, _) = texts.entry(key.clone()).or_insert((plural.clone(), place));
                assert_eq!(*known, plural, "{key:?} is both counted and not");
            }
        }
    }
    texts
}

/// The `{names}` of `text`.
fn names(text: &str) -> BTreeSet<&str> {
    text.split('{')
        .skip(1)
        .filter_map(|rest| rest.split_once('}'))
        .map(|(name, _)| name)
        .collect()
}

#[test]
fn every_text_is_translated_with_its_names() {
    let texts = texts();
    assert!(texts.len() > 300, "the sources were read");
    let mut wrong = Vec::new();
    for language in TRANSLATED {
        let code = language.code();
        let catalog = i18n::catalog(language).expect("a catalog");
        for (key, (plural, place)) in &texts {
            let Some(translations) = catalog.get(key.as_str()) else {
                wrong.push(format!("{code}: no translation of {key:?} ({place})"));
                continue;
            };
            let forms = if plural.is_some() {
                i18n::plural_forms(language)
            } else {
                1
            };
            if translations.len() != forms {
                wrong.push(format!("{code}: not {forms} forms of {key:?}"));
            }
            let expected = names(plural.as_deref().unwrap_or(key));
            for (form, text) in translations.iter().enumerate() {
                let found = names(text);
                // A form for exactly one thing may leave the number out.
                let one = plural.is_some() && form == 0 && language != Language::Ru;
                let missing = expected
                    .difference(&found)
                    .any(|name| !(one && *name == "count"));
                if missing || !found.is_subset(&expected) {
                    wrong.push(format!("{code}: other names than {expected:?} in {text:?}"));
                }
            }
        }
        for key in catalog.keys().filter(|key| !texts.contains_key(**key)) {
            wrong.push(format!("{code}: {key:?} is not in the sources"));
        }
    }
    assert!(wrong.is_empty(), "\n{}", wrong.join("\n"));
}

/// The reason of a failed download is shown without the start that names
/// the file, which `view::first_run::reason_text` takes off.
#[test]
fn a_download_failure_ends_with_its_cause() {
    for key in [
        "cannot download {name}: {cause}",
        "cannot install {name}: {cause}",
    ] {
        for language in TRANSLATED {
            let text = i18n::tr_in(language, key);
            assert!(text.ends_with("{cause}"), "{text:?}");
        }
    }
}

/// Writes the catalogs anew: the texts of the sources in order, each with
/// the translations it has. Run it after a change of a text:
/// `cargo test -p addict-core --test catalogs -- --ignored`.
#[test]
#[ignore = "writes the catalogs"]
fn write_the_catalogs() {
    let quoted = |text: &str| {
        let escaped = text
            .replace('\\', "\\\\")
            .replace('"', "\\\"")
            .replace('\n', "\\n");
        format!("\"{escaped}\"")
    };
    let mut texts: Vec<_> = texts().into_iter().collect();
    texts.sort_by(|(a, (_, at)), (b, (_, bt))| (at, a).cmp(&(bt, b)));
    for language in TRANSLATED {
        let code = language.code();
        let plurals = match language {
            Language::Ru => {
                "nplurals=3; plural=(n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && \
                 (n%100<12 || n%100>14) ? 1 : 2);"
            }
            _ => "nplurals=2; plural=(n != 1);",
        };
        let mut po = format!(
            "msgid \"\"\nmsgstr \"\"\n\"Language: {code}\\n\"\n\"MIME-Version: 1.0\\n\"\n\
             \"Content-Type: text/plain; charset=UTF-8\\n\"\n\
             \"Content-Transfer-Encoding: 8bit\\n\"\n\"Plural-Forms: {plurals}\\n\"\n"
        );
        let catalog = i18n::catalog(language).expect("a catalog");
        for (key, (plural, place)) in &texts {
            let translation = |form: usize| {
                let known = catalog.get(key.as_str()).and_then(|forms| forms.get(form));
                quoted(known.copied().unwrap_or_default())
            };
            po.push_str(&format!("\n#: {place}\nmsgid {}\n", quoted(key)));
            match plural {
                None => po.push_str(&format!("msgstr {}\n", translation(0))),
                Some(plural) => {
                    po.push_str(&format!("msgid_plural {}\n", quoted(plural)));
                    for form in 0..i18n::plural_forms(language) {
                        po.push_str(&format!("msgstr[{form}] {}\n", translation(form)));
                    }
                }
            }
        }
        let path = repository().join(format!("crates/addict-core/locale/{code}.po"));
        fs::write(path, po).expect("the catalog is written");
    }
}
