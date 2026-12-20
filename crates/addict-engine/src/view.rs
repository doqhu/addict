//! What the window says about its state: the source label and the status,
//! right under them the source line when a capture or the read of the
//! selection and the clipboard gave no text, then the
//! binding row when the shortcut is not bound and the line of the
//! dictionary indexes when one is missing or unreadable, then the field
//! for a word or a sentence, the text of the field with its words as links
//! and the result of the lookup of the chosen word: what is said about the
//! word, its translations among it, and the senses of the word in a list,
//! with what is said about the sense that was clicked under it and its
//! definition translated online once that is asked for, and, for a language
//! beside English, its English glosses, one of which can be chosen and
//! translated instead. In the card of the word, under its translations,
//! stand the online texts, each beside a label that says what it is: the
//! chosen word translated in its sentence, the sentence itself, or a word
//! translated without a sentence; a dim line under them names DeepL.
//!
//! The texts live here and nowhere else; `addict-core` has none. [`texts`],
//! [`binding_texts`], [`indexes_text`], [`capture_failure_text`], [`recognize_failure_text`], [`selection_failure_text`], [`NOTHING_SELECTED_TEXT`], [`too_long_text`],
//! [`sentence_markup`],
//! [`choice_texts`] and [`online_rows`] are pure, and
//! so is [`Shown`], the result with the sense chosen in it; they are tested
//! without a display. This module owns no
//! widget: `View` puts the results into its own.

pub mod about;
mod capture;
pub mod fatal;
pub mod file_choice;
pub mod first_run;
pub mod playback;
mod recognize;
mod selection;
pub mod settings;

use addict_core::{i18n::Msg, msg, tr, trn};
#[cfg(test)]
use capture::CAPTURE_RETRY;
pub use capture::capture_failure_text;
pub use recognize::recognize_failure_text;
pub use selection::selection_failure_text;
pub use settings::*;

use std::{borrow::Cow, fmt::Write as _, ops::Range, path::Path};

use addict_core::{
    dictionary::{Article, LexicalEntry, PartOfSpeech, Pos, Pronunciation, Sense},
    failure::login_item::StartupFailure,
    input::{Source, WindowState},
    translation::{English, Refusal, Request, Source as Language},
};

use addict_dictionary::{
    analysis::{Analyses, Number, Person, Shape, TenseMood},
    import::Kind,
    lookup::Grouped,
    pairs,
};

use crate::dictionaries::{IndexFile, Indexes, State};

/// The two texts of one window state.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Texts {
    /// Where the input comes from.
    pub source: &'static str,
    /// What the window is doing with it.
    pub status: &'static str,
}

/// The texts of `state`; `source` is where the text of the field came
/// from, which the label names while there is no input. No wildcard arm: a
/// new state or source does not compile until it is given its texts.
pub fn texts(state: WindowState, source: Source) -> Texts {
    match state {
        // Nothing is being read, so the window waits for the user.
        WindowState::Empty => Texts {
            source: source_label(source),
            status: tr!("waiting for input"),
        },
        WindowState::Waiting { source } => Texts {
            source: source_label(source),
            status: tr!("reading the source…"),
        },
        WindowState::Dictionary { source } => Texts {
            source: source_label(source),
            status: tr!("word without context"),
        },
        WindowState::Contextual { source } => Texts {
            source: source_label(source),
            status: tr!("word in its sentence"),
        },
    }
}

fn source_label(source: Source) -> &'static str {
    match source {
        Source::Manual => tr!("manual input"),
        Source::Ocr => tr!("screen capture (OCR)"),
        Source::Clipboard => tr!("selection or clipboard"),
        Source::Copied => tr!("clipboard"),
    }
}

/// What is known about the global shortcut.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Binding {
    /// An attempt to bind is running; its end is not known yet.
    Attempting,
    /// The shortcut is bound.
    Bound,
    /// The last attempt ended without a bound shortcut. `detail` is the
    /// worker's one-line message, shown as given.
    NotBound { detail: String },
}

/// The binding row of one binding state.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BindingTexts<'a> {
    /// The window's own line. It never names a cause.
    pub text: &'static str,
    /// The worker's message, shown below the line as given.
    pub detail: Option<&'a str>,
    /// Whether Retry can be pressed.
    pub retry: bool,
}

/// The row of `binding`, or `None` when there is nothing to say. No wildcard
/// arm: a new state does not compile until it is given its row.
pub fn binding_texts(binding: &Binding) -> Option<BindingTexts<'_>> {
    match binding {
        Binding::Bound => None,
        Binding::Attempting => Some(BindingTexts {
            text: tr!("Binding the shortcut…"),
            detail: None,
            retry: false,
        }),
        Binding::NotBound { detail } => Some(BindingTexts {
            text: tr!("The shortcut is not bound."),
            detail: Some(detail.as_str()).filter(|detail| !detail.trim().is_empty()),
            retry: true,
        }),
    }
}

/// What the button of the binding row says.
pub const RETRY_LABEL: Msg = msg!("Retry");

/// Reinstalls only the published indexes that are missing or unreadable.
const DOWNLOAD_ACTION: Msg = msg!("Settings → Download dictionaries");
/// The in-app route works through the file chooser portal in Flatpak too.
const IMPORT_ACTION: Msg = msg!("Settings → Import file…");

/// The line of the indexes: what is said about every index that is missing
/// or cannot be read, one line for each, with the action that imports its
/// file. Empty when both are open. Plain text, not markup. The index of the
/// translations gives Russian only, and only Russian mine asks it: with
/// another language `my`, it is not reported, as if it were open.
pub fn indexes_text(indexes: Indexes, my: Language) -> String {
    let indexes = match my {
        Language::Ru => indexes,
        Language::En | Language::Es | Language::Ca => Indexes {
            translations: State::Open,
            ..indexes
        },
    };
    // The Spanish index is not one of the files: the line is the same with
    // it or without it.
    if indexes.files() == Indexes::OPEN.files() {
        return String::new();
    }
    let files = indexes.files();
    if let [
        (definitions, State::Missing),
        (translations, State::Missing),
    ] = files
    {
        return tr!(
            "The dictionaries are not imported. Use {download}, or import each downloaded file through {import}: {first} and {second}.",
            download = DOWNLOAD_ACTION.tr(),
            import = IMPORT_ACTION.tr(),
            first = definitions.published,
            second = translations.published
        );
    }
    let mut text = String::new();
    for (index, (file, state)) in files.into_iter().enumerate() {
        let line = match (state, index) {
            (State::Open, _) => continue,
            (State::Missing, 0) => tr!(
                "No English definitions and synonyms: {file} is not imported. Use {download}, or import it through {import}",
                file = file.published,
                download = DOWNLOAD_ACTION.tr(),
                import = IMPORT_ACTION.tr()
            ),
            (State::Missing, _) => tr!(
                "No Russian translations: {file} is not imported. Use {download}, or import it through {import}",
                file = file.published,
                download = DOWNLOAD_ACTION.tr(),
                import = IMPORT_ACTION.tr()
            ),
            (State::Unreadable, 0) => tr!(
                "No English definitions and synonyms: {reason}",
                reason = unreadable_text(file)
            ),
            (State::Unreadable, _) => tr!(
                "No Russian translations: {reason}",
                reason = unreadable_text(file)
            ),
        };
        if !text.is_empty() {
            text.push('\n');
        }
        text.push_str(&line);
    }
    text
}

/// What is said about an index that cannot be read: its file and the
/// dictionary file to import again.
fn unreadable_text(file: IndexFile) -> String {
    tr!(
        "the index {index} cannot be read. Use {download}, or import {file} again through {import}",
        index = file.index,
        file = file.published,
        download = DOWNLOAD_ACTION.tr(),
        import = IMPORT_ACTION.tr()
    )
}

/// What the empty field says.
pub const FIELD_PLACEHOLDER: Msg = msg!("Type or paste a word, or a sentence to click a word in");

/// What the button of `language` in the switch beside the field says. No
/// wildcard arm: a new language does not compile until it is given its
/// label.
pub fn language_label(language: Language) -> &'static str {
    match language {
        Language::En => "EN",
        Language::Es => "ES",
        Language::Ca => "CA",
        Language::Ru => "RU",
    }
}

/// The tooltip of the switch of the reading language.
pub const LANGUAGE_TOOLTIP: Msg = msg!("The language of the text you read");

/// What the button beside the field says: it takes a screen capture and
/// puts the text recognized in it into the field.
pub const CAPTURE_LABEL: Msg = msg!("Capture");

/// The tooltip of the button left of the field that puts the text before
/// into it, naming its hotkey.
pub fn back_tooltip(key: &str) -> String {
    tr!("Back ({key})", key = key)
}

/// The tooltip of the button left of the field that puts the text after
/// into it, naming its hotkey.
pub fn forward_tooltip(key: &str) -> String {
    tr!("Forward ({key})", key = key)
}

/// What the source line says when neither the primary selection nor the
/// clipboard gave a line at a press: the cause, then the manual path.
pub const NOTHING_SELECTED_TEXT: Msg =
    msg!("Nothing is selected or copied. Type or paste the sentence.");

/// What the button beside a source line that names a command says: it puts
/// that command on the clipboard.
pub const COPY_LABEL: Msg = msg!("Copy");

/// What that button says once pressed, until the line changes.
pub const COPIED_LABEL: Msg = msg!("Copied");

/// Where a text too long to take was held at a press.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Held {
    /// Selected, the primary selection.
    Selection,
    /// Copied, the clipboard.
    Clipboard,
}

/// The source line for a text that was `held` and has `chars` characters as
/// one line, more than `limit`: what was too long, and how to give less.
pub fn too_long_text(held: Held, chars: usize, limit: usize) -> String {
    match held {
        Held::Selection => tr!(
            "The selected text is too long ({chars} characters; the limit is {limit}). \
             Select one sentence, or type it.",
            chars = chars,
            limit = limit
        ),
        Held::Clipboard => tr!(
            "The copied text is too long ({chars} characters; the limit is {limit}). \
             Copy one sentence, or type it.",
            chars = chars,
            limit = limit
        ),
    }
}

/// The sentence as Pango markup: the text as given, with each of `words` (byte
/// ranges of `sentence`, in order) as a link whose target is the index of the
/// word, and the `selected` word bold. `&`, `<` and `>` of the text are
/// escaped. A range that does not fit the text makes no link.
pub fn sentence_markup(sentence: &str, words: &[Range<usize>], selected: Option<usize>) -> String {
    let mut markup = String::with_capacity(sentence.len() + words.len() * 24);
    let mut at = 0;
    for (index, word) in words.iter().enumerate() {
        let (Some(between), Some(text)) = (
            sentence.get(at..word.start),
            sentence.get(word.start..word.end),
        ) else {
            continue;
        };
        push_escaped(&mut markup, between);
        // Writing to a `String` does not fail.
        let _ = write!(markup, "<a href=\"{index}\">");
        if selected == Some(index) {
            markup.push_str("<b>");
            push_escaped(&mut markup, text);
            markup.push_str("</b>");
        } else {
            push_escaped(&mut markup, text);
        }
        markup.push_str("</a>");
        at = word.end;
    }
    push_escaped(&mut markup, sentence.get(at..).unwrap_or_default());
    markup
}

/// Appends `text` with the characters that open markup replaced.
fn push_escaped(markup: &mut String, text: &str) {
    for character in text.chars() {
        match character {
            '&' => markup.push_str("&amp;"),
            '<' => markup.push_str("&lt;"),
            '>' => markup.push_str("&gt;"),
            other => markup.push(other),
        }
    }
}

/// Where the lookup of the chosen word stands.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Lookup {
    /// The lookup runs; its end is not known yet.
    Pending,
    /// The English dictionaries have this article of the word.
    Article(Article),
    /// The indexes of `language` gave this for the word, by
    /// kind: one of them at least has it.
    Grouped {
        language: Language,
        grouped: Grouped,
    },
    /// The Russian index of `language` gave these translations of a
    /// Russian word, never empty; the article is this list alone.
    FromRussian {
        language: Language,
        translations: Vec<String>,
    },
    /// The dictionary has no entry for `word`.
    NoEntry { word: String },
    /// No offline dictionary of the reading language is installed, so
    /// nothing was looked up.
    NoDictionary(Language),
    /// No index is open: there is nothing to look `word` up in.
    NotImported { word: String },
    /// No Russian index of `language` is imported, so a Russian word has
    /// nothing to be looked up in.
    NoRussianDictionary(Language),
    /// An open index could not be read, so the word has no answer.
    Unreadable(IndexFile),
    /// The lookup ended without an answer.
    Unfinished,
}

/// The line of a lookup that still runs.
const PENDING: Msg = msg!("Looking up…");

/// The line of a lookup that ended without an answer. It names no cause.
const UNFINISHED: Msg = msg!("The lookup did not finish.");

/// The name of `language` in the line of a missing dictionary. No wildcard arm: a new language does not compile until it is
/// given its name.
pub fn dictionary_language(language: Language) -> &'static str {
    match language {
        Language::En => tr!("English"),
        Language::Es => tr!("Spanish"),
        Language::Ca => tr!("Catalan"),
        Language::Ru => tr!("Russian"),
    }
}

/// The name of `language` inside a sentence, where Spanish, Catalan and
/// Russian write it in lowercase.
pub(super) fn language_in_text(language: Language) -> &'static str {
    match language {
        Language::En => tr!("mid|English"),
        Language::Es => tr!("mid|Spanish"),
        Language::Ca => tr!("mid|Catalan"),
        Language::Ru => tr!("mid|Russian"),
    }
}

/// The line above an article that `found` gave for a word the `chosen`
/// language had no entry for.
fn elsewhere_text(chosen: Language, found: Language) -> String {
    tr!(
        "Not in the {chosen} dictionaries: the {found} article.",
        chosen = language_in_text(chosen),
        found = language_in_text(found)
    )
}

/// What a lookup line of a missing dictionary says after its first
/// sentence: the two actions that install one. No final period, as the
/// other lines that end in [`IMPORT_ACTION`].
fn recovery_text() -> String {
    tr!(
        "Use {download}, or import a downloaded dictionary file through {import}",
        download = DOWNLOAD_ACTION.tr(),
        import = IMPORT_ACTION.tr()
    )
}

/// What stands below the list while no sense is chosen.
const CHOOSE_SENSE: Msg = msg!("Click a sense to see its short explanation and its synonyms.");

/// The mark above the definition of the chosen sense. It says what the text
/// is and claims no fit to the sentence.
const EXPLANATION_MARK: Msg = msg!(
    "Short explanation — the dictionary definition of the sense you chose; \
     it is not checked against the sentence:"
);

/// What the button that sends the definition of the chosen sense into `my`
/// language says. No wildcard arm.
pub fn definition_action_label(my: Language) -> &'static str {
    match my {
        Language::En => tr!("Translate definition into English"),
        Language::Es => tr!("Translate definition into Spanish"),
        Language::Ca => tr!("Translate definition into Catalan"),
        Language::Ru => tr!("Translate definition into Russian"),
    }
}

/// What stands above the online translation of the definition of the chosen
/// sense or gloss into `my` language. No wildcard arm.
fn definition_label(my: Language) -> &'static str {
    match my {
        Language::En => tr!("Online, this definition in English:"),
        Language::Es => tr!("Online, this definition in Spanish:"),
        Language::Ca => tr!("Online, this definition in Catalan:"),
        Language::Ru => tr!("Online, this definition in Russian:"),
    }
}

/// What stands before the synonyms of the chosen sense.
const SYNONYMS_LABEL: Msg = msg!("Synonyms of this sense:");

/// The line of a chosen sense without synonyms.
const NO_SYNONYMS: Msg = msg!("The dictionary gives no synonyms for this sense.");

/// What stands before the translations of a word into `target`, whether
/// the word is Russian or read in another language. They belong to the
/// word, not to a sense. No wildcard arm, as in [`definitions_label`].
fn translations_label(target: Language) -> &'static str {
    match target {
        Language::En => tr!("English, for the word as a whole:"),
        Language::Es => tr!("Spanish, for the word as a whole:"),
        Language::Ca => tr!("Catalan, for the word as a whole:"),
        Language::Ru => tr!("Russian, for the word as a whole:"),
    }
}

/// The first sentence of the line of a Russian word read with no Russian
/// index of `language` imported, as [`missing_pair`] is for the other
/// way; [`recovery_text`] follows it. No wildcard arm,
/// as in [`definitions_label`].
fn missing_from_russian(language: Language) -> &'static str {
    match language {
        Language::En => tr!("No Russian-English dictionary is imported."),
        Language::Es => tr!("No Russian-Spanish dictionary is imported."),
        Language::Ca => tr!("No Russian-Catalan dictionary is imported."),
        Language::Ru => tr!("There is no offline dictionary for Russian."),
    }
}

/// The line of an article without translations into `target`. No wildcard
/// arm, as in [`definitions_label`].
fn no_translation(target: Language) -> &'static str {
    match target {
        Language::En => tr!("The dictionary has no English translation of this word."),
        Language::Es => tr!("The dictionary has no Spanish translation of this word."),
        Language::Ca => tr!("The dictionary has no Catalan translation of this word."),
        Language::Ru => tr!("The dictionary has no Russian translation of this word."),
    }
}

/// The line of an article without senses.
const NO_DEFINITIONS: Msg = msg!("The dictionary has no English definitions of this word.");

/// What stands above the list of senses.
pub const SENSES_LABEL: Msg = msg!("English definitions");

/// What stands above the list of senses of an article from the definitions
/// index of `language`: the kind and the language. No wildcard arm: a new
/// language does not compile until it is given its label.
fn definitions_label(language: Language) -> &'static str {
    match language {
        Language::En => SENSES_LABEL.tr(),
        Language::Es => tr!("Spanish definitions"),
        Language::Ca => tr!("Catalan definitions"),
        Language::Ru => tr!("Russian definitions"),
    }
}

/// The line of an article from the definitions index of `language` without
/// senses. No wildcard arm, as in [`definitions_label`].
fn no_definitions(language: Language) -> &'static str {
    match language {
        Language::En => NO_DEFINITIONS.tr(),
        Language::Es => tr!("The dictionary has no Spanish definitions of this word."),
        Language::Ca => tr!("The dictionary has no Catalan definitions of this word."),
        Language::Ru => tr!("The dictionary has no Russian definitions of this word."),
    }
}

/// The line of a word read in `reading` whose pair with `target` has a
/// source of translations, none of which is imported. The pair of a
/// language with itself needs none, and has no line of its own. No
/// wildcard arm, as in [`definitions_label`].
fn missing_pair(reading: Language, target: Language) -> &'static str {
    match (reading, target) {
        (Language::En, Language::Es) => {
            tr!("No English-Spanish dictionary is imported (wikdict-en-es.index).")
        }
        (Language::En, Language::Ca) => {
            tr!("No English-Catalan dictionary is imported (wikdict-en-ca.index).")
        }
        (Language::En, Language::Ru) => tr!("No English-Russian dictionary is imported."),
        (Language::Es, Language::En) => tr!("No Spanish-English dictionary is imported."),
        (Language::Es, Language::Ca) => tr!("No Spanish-Catalan dictionary is imported."),
        (Language::Es, Language::Ru) => tr!("No Spanish-Russian dictionary is imported."),
        (Language::Ca, Language::En) => tr!("No Catalan-English dictionary is imported."),
        (Language::Ca, Language::Es) => tr!("No Catalan-Spanish dictionary is imported."),
        (Language::Ca, Language::Ru) => tr!("No Catalan-Russian dictionary is imported."),
        (Language::Ru, Language::En) => tr!("No Russian-English dictionary is imported."),
        (Language::Ru, Language::Es) => tr!("No Russian-Spanish dictionary is imported."),
        (Language::Ru, Language::Ca) => tr!("No Russian-Catalan dictionary is imported."),
        (Language::En, Language::En)
        | (Language::Es, Language::Es)
        | (Language::Ca, Language::Ca)
        | (Language::Ru, Language::Ru) => "",
    }
}

/// The translations into `target`, or a line naming the missing pair
/// dictionary. A word already in the target language needs no row.
fn translations_row<'a>(
    language: Language,
    grouped: &'a Grouped,
    target: Language,
) -> Option<Listed<'a>> {
    if language == target {
        return None;
    }
    let sources = pairs::translations(language, target);
    let translates = sources
        .iter()
        .any(|source| source.kind() == Kind::Translation(target));
    translates.then(|| match grouped.translations_into(target) {
        None => Listed::Missing(missing_pair(language, target)),
        Some(translations) => Listed::of(
            translations_label(target),
            translations,
            no_translation(target),
        ),
    })
}

/// Whom the shown result is for: my language and the pressed reading
/// language. The target of a word answered in a language follows from them
/// ([`Translating::target`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Translating {
    /// My language.
    pub my: Language,
    /// The reading language pressed.
    pub pressed: Language,
}

impl Default for Translating {
    /// Russian mine, as before there was a choice, and Russian pressed.
    fn default() -> Self {
        Self {
            my: Language::Ru,
            pressed: Language::Ru,
        }
    }
}

impl Translating {
    /// The language a word answered in `answered` is translated into: my
    /// language, unless the word is in my language, and then the pressed
    /// one.
    pub fn target(self, answered: Language) -> Language {
        if answered == self.my {
            self.pressed
        } else {
            self.my
        }
    }

    /// The language that names the top card's answer to `lookup` when the
    /// dictionary's translations do not: the language of a Russian word's
    /// translations, and my language for any other result, since the
    /// online word and sentence under that label are sent into my
    /// language. With Russian mine it is Russian, as before. No wildcard
    /// arm.
    pub fn answer_language(self, lookup: Option<&Lookup>) -> Language {
        match lookup {
            Some(Lookup::FromRussian { language, .. }) => *language,
            Some(
                Lookup::Article(_)
                | Lookup::Grouped { .. }
                | Lookup::Pending
                | Lookup::NoEntry { .. }
                | Lookup::NoDictionary(_)
                | Lookup::NotImported { .. }
                | Lookup::NoRussianDictionary(_)
                | Lookup::Unreadable(_)
                | Lookup::Unfinished,
            )
            | None => self.my,
        }
    }
}

/// The line of a language with no definitions index imported. No wildcard
/// arm, as in [`definitions_label`].
fn missing_definitions(language: Language) -> &'static str {
    match language {
        Language::En => tr!("No dictionary of English definitions is imported."),
        Language::Es => tr!("No dictionary of Spanish definitions is imported."),
        Language::Ca => tr!("No dictionary of Catalan definitions is imported."),
        Language::Ru => tr!("The Russian article is not downloaded."),
    }
}

/// What stands before the synonyms of the word as a whole, from a synonyms
/// index of `language`. No wildcard arm, as in [`definitions_label`].
fn word_synonyms_label(language: Language) -> &'static str {
    match language {
        Language::En => tr!("English synonyms of the word"),
        Language::Es => tr!("Spanish synonyms of the word"),
        Language::Ca => tr!("Catalan synonyms of the word"),
        Language::Ru => tr!("Russian synonyms of the word"),
    }
}

/// What stands before the synonym meanings of the word that no sense took,
/// under the senses of `language`. No wildcard arm, as in
/// [`definitions_label`].
fn more_synonyms_label(language: Language) -> &'static str {
    match language {
        Language::En => tr!("More English synonyms"),
        Language::Es => tr!("More Spanish synonyms"),
        Language::Ca => tr!("More Catalan synonyms"),
        Language::Ru => tr!("More Russian synonyms"),
    }
}

/// The line of a language with no synonyms index imported. No wildcard arm,
/// as in [`definitions_label`].
fn missing_synonyms(language: Language) -> &'static str {
    match language {
        Language::En => tr!("No dictionary of English synonyms is imported."),
        Language::Es => tr!("No dictionary of Spanish synonyms is imported."),
        Language::Ca => tr!("No dictionary of Catalan synonyms is imported."),
        Language::Ru => tr!("No dictionary of Russian synonyms is imported."),
    }
}

/// The line of a word that neither its senses nor a synonyms index give a
/// synonym for.
const NO_WORD_SYNONYMS: Msg = msg!("The dictionaries give no synonyms for this word.");

/// What stands above the English glosses of a word of another language. They
/// are English, whatever the language of the word.
const ENGLISH_LABEL: Msg = msg!("English glosses");

/// The line of a word the English glosses index has no gloss for.
const NO_GLOSS: Msg = msg!("The dictionary has no English gloss of this word.");

/// Between the lemma of an analysis line and its groups.
pub const ANALYSIS_DASH: &str = "—";

/// Between the groups of one analysis line.
pub const ANALYSIS_SEPARATOR: &str = "·";

/// What opens the article of a verb form: a line per lemma of its analyses,
/// then, for a Catalan auxiliary of the periphrastic past, the note that
/// says so. Empty without analyses.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Analysis {
    pub lines: Vec<AnalysisLine>,
    pub note: Option<String>,
}

impl Analysis {
    pub fn is_empty(&self) -> bool {
        self.lines.is_empty() && self.note.is_none()
    }
}

/// One lemma and what the form is of it: the lemma, which the window shows
/// as a link to its own article, then a group per tense and mood.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AnalysisLine {
    pub lemma: String,
    pub groups: Vec<AnalysisGroup>,
}

/// One group of an analysis line, in the parts the window styles apart:
/// the persons and numbers as a tag, the tense, then the mood, dimmer.
/// A past participle or a gerund has no persons and no mood, and an
/// imperative or a conditional has only the one word.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AnalysisGroup {
    pub persons: Option<String>,
    pub tense: Option<&'static str>,
    pub mood: Option<&'static str>,
}

impl AnalysisLine {
    /// The line as plain text, as it reads on screen:
    /// `hablar — 1st/3rd sg present subjunctive · usted/3rd sg imperative`.
    pub fn text(&self) -> String {
        let groups: Vec<String> = self.groups.iter().map(AnalysisGroup::text).collect();
        format!(
            "{} {ANALYSIS_DASH} {}",
            self.lemma,
            groups.join(&format!(" {ANALYSIS_SEPARATOR} "))
        )
    }
}

impl AnalysisGroup {
    /// The group as plain text: its parts joined by spaces.
    pub fn text(&self) -> String {
        [self.persons.as_deref(), self.tense, self.mood]
            .into_iter()
            .flatten()
            .collect::<Vec<_>>()
            .join(" ")
    }
}

/// The analysis that opens the article of a verb form; empty without one.
fn analysis(language: Language, grouped: &Grouped) -> Analysis {
    let Some(verb) = &grouped.verb else {
        return Analysis::default();
    };
    Analysis {
        lines: verb
            .analyses
            .iter()
            .map(|analyses| analysis_line(language, analyses))
            .collect(),
        note: verb.periphrastic.as_ref().map(|word| {
            tr!(
                "Also the auxiliary of the periphrastic past: {word} + infinitive = past.",
                word = word
            )
        }),
    }
}

/// The lemma and a group per tense and mood, or a past participle or a
/// gerund, in the order of the shapes, which are sorted.
fn analysis_line(language: Language, analyses: &Analyses) -> AnalysisLine {
    let mut groups = Vec::new();
    let mut shapes = analyses.shapes.iter().copied().peekable();
    while let Some(shape) = shapes.next() {
        let Shape::Finite {
            tense_mood,
            number,
            person,
        } = shape
        else {
            groups.push(AnalysisGroup {
                persons: None,
                tense: Some(nonfinite_text(shape)),
                mood: None,
            });
            continue;
        };
        let mut persons = vec![(number, person)];
        while let Some(Shape::Finite {
            tense_mood: next,
            number,
            person,
        }) = shapes.peek().copied()
        {
            if next != tense_mood {
                break;
            }
            persons.push((number, person));
            shapes.next();
        }
        let (tense, mood) = tense_mood_text(tense_mood);
        groups.push(AnalysisGroup {
            persons: Some(persons_text(language, &persons)),
            tense,
            mood,
        });
    }
    AnalysisLine {
        lemma: analyses.lemma.clone(),
        groups,
    }
}

/// The persons of one tense and mood, sorted: those of the singular, then
/// those of the plural, joined by `/`; in each the persons joined by `/`
/// and the number after them, unless every one of them is named by a
/// pronoun that says it (`usted/3rd sg`, `vos`, `1st sg/2nd pl`).
fn persons_text(language: Language, persons: &[(Number, Person)]) -> String {
    let mut chunks = Vec::new();
    for number in [Number::Singular, Number::Plural] {
        let of: Vec<Person> = persons
            .iter()
            .filter(|(own, _)| *own == number)
            .map(|(_, person)| *person)
            .collect();
        if of.is_empty() {
            continue;
        }
        let names: Vec<&str> = of
            .iter()
            .map(|person| person_text(language, *person, number))
            .collect();
        let mut chunk = names.join("/");
        if !of
            .iter()
            .all(|person| matches!(person, Person::Vos | Person::Formal))
        {
            chunk.push(' ');
            chunk.push_str(match number {
                Number::Singular => tr!("sg"),
                Number::Plural => tr!("pl"),
            });
        }
        chunks.push(chunk);
    }
    chunks.join("/")
}

/// A person as the analysis line names it; the formal second person by the
/// pronoun of `language`. No wildcard arm: a new language does not compile
/// until it is given its pronouns.
fn person_text(language: Language, person: Person, number: Number) -> &'static str {
    match person {
        Person::First => tr!("1st"),
        Person::Second => tr!("2nd"),
        Person::Third => tr!("3rd"),
        Person::Vos => tr!("vos"),
        Person::Formal => match (language, number) {
            (Language::Es, Number::Singular) => tr!("usted"),
            (Language::Es, Number::Plural) => tr!("ustedes"),
            (Language::Ca, Number::Singular) => tr!("vostè"),
            (Language::Ca, Number::Plural) => tr!("vostès"),
            // English and Russian have no analyses: the words of the tags.
            (Language::En | Language::Ru, Number::Singular) => tr!("formal sg"),
            (Language::En | Language::Ru, Number::Plural) => tr!("formal pl"),
        },
    }
}

/// A tense and mood as the analysis line names them: the tense, then the
/// mood, each when it has a word of its own.
fn tense_mood_text(tense_mood: TenseMood) -> (Option<&'static str>, Option<&'static str>) {
    let indicative = Some(tr!("indicative"));
    let subjunctive = Some(tr!("subjunctive"));
    match tense_mood {
        TenseMood::PresentIndicative => (Some(tr!("present")), indicative),
        TenseMood::PreteriteIndicative => (Some(tr!("preterite")), indicative),
        TenseMood::ImperfectIndicative => (Some(tr!("imperfect")), indicative),
        TenseMood::FutureIndicative => (Some(tr!("future")), indicative),
        TenseMood::Conditional => (Some(tr!("conditional")), None),
        TenseMood::PresentSubjunctive => (Some(tr!("present")), subjunctive),
        TenseMood::ImperfectSubjunctive => (Some(tr!("imperfect")), subjunctive),
        TenseMood::FutureSubjunctive => (Some(tr!("future")), subjunctive),
        TenseMood::Imperative => (None, Some(tr!("imperative"))),
    }
}

/// A shape without a person as the analysis line names it; a finite one
/// has its group instead.
fn nonfinite_text(shape: Shape) -> &'static str {
    match shape {
        Shape::PastParticiple => tr!("past participle"),
        Shape::Gerund => tr!("gerund"),
        Shape::Finite { .. } => "",
    }
}

/// The line of a language beside English with no English glosses index
/// imported. No wildcard arm, as in [`definitions_label`].
fn missing_english(language: Language) -> &'static str {
    match language {
        Language::En => tr!("No dictionary of English glosses is imported."),
        Language::Es => tr!("No Spanish-English dictionary is imported."),
        Language::Ca => tr!("No Catalan-English dictionary is imported."),
        Language::Ru => tr!("No Russian-English dictionary is imported."),
    }
}

/// Items under their label, or the line that says there are none.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Listed<'a> {
    /// The items as the dictionary gives them, never empty; owned when they
    /// were put together from more than one source.
    Items {
        label: &'static str,
        items: Cow<'a, [String]>,
    },
    /// The line of an empty list.
    Missing(&'static str),
}

impl<'a> Listed<'a> {
    fn of(label: &'static str, items: &'a [String], missing: &'static str) -> Self {
        Self::of_cow(label, Cow::Borrowed(items), missing)
    }

    fn of_cow(label: &'static str, items: Cow<'a, [String]>, missing: &'static str) -> Self {
        if items.is_empty() {
            Self::Missing(missing)
        } else {
            Self::Items { label, items }
        }
    }

    /// The same list, holding its own items.
    pub fn into_owned(self) -> Listed<'static> {
        match self {
            Self::Items { label, items } => Listed::Items {
                label,
                items: Cow::Owned(items.into_owned()),
            },
            Self::Missing(line) => Listed::Missing(line),
        }
    }
}

/// The synonym meanings of the word that no sense took, or the
/// missing-source/result line.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SynonymTexts<'a> {
    Groups {
        label: &'static str,
        /// What stands beside the label: how many meanings there are.
        count: String,
        groups: Vec<&'a addict_dictionary::index::SynonymGroup>,
    },
    Missing(&'static str),
}

impl SynonymTexts<'_> {
    /// The section as one line: the label and the synonyms of every
    /// meaning, joined, or the missing line.
    #[cfg(test)]
    pub fn line(&self) -> String {
        match self {
            Self::Groups { label, groups, .. } => format!(
                "{label} {}",
                groups
                    .iter()
                    .flat_map(|group| &group.synonyms)
                    .cloned()
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
            Self::Missing(line) => (*line).to_owned(),
        }
    }
}

pub const SYNONYM_PREVIEW: usize = 6;
pub const SHOW_LESS: Msg = msg!("Show less");

/// What the toggle says while `hidden` items stand behind it.
pub fn show_more(hidden: usize) -> String {
    tr!("{count} more", count = hidden)
}

/// How many synonyms a sense or a synonym meaning has, as its row or card
/// says.
pub fn synonyms_count(count: usize) -> String {
    trn!(count, "{count} synonym", "{count} synonyms")
}

/// How many synonym meanings stand under the word's own disclosure; those
/// of a word with senses are the ones no sense took.
fn meanings_count(count: usize, beside_senses: bool) -> String {
    if beside_senses {
        trn!(
            count,
            "{count} meaning not matched to a sense",
            "{count} meanings not matched to a sense"
        )
    } else {
        trn!(count, "{count} meaning", "{count} meanings")
    }
}

/// The grammatical class of a synonym meaning, from its source's label
/// only; `None` when the source gives none.
pub fn synonym_class(group: &addict_dictionary::index::SynonymGroup) -> Option<&'static str> {
    use addict_dictionary::format::GrammaticalClass;
    match group.metadata.as_ref()?.class()? {
        GrammaticalClass::Verb => Some(tr!("verb")),
        GrammaticalClass::Adjective => Some(tr!("adjective")),
        GrammaticalClass::Noun => Some(tr!("noun")),
        GrammaticalClass::Adverb => Some(tr!("adverb")),
    }
}

/// What the source says a synonym meaning is, when it says anything.
pub fn synonym_description(group: &addict_dictionary::index::SynonymGroup) -> Option<&str> {
    group
        .metadata
        .as_ref()
        .and_then(|metadata| metadata.description())
        .or_else(|| (!group.definition.trim().is_empty()).then_some(group.definition.as_str()))
}

/// For each of `groups`, the index of the sense it belongs to: the first
/// sense with synonyms that the group holds every one of, so the group is
/// that sense's meaning in the synonyms index. A sense without synonyms
/// takes no group: nothing ties them.
fn matched_groups(
    senses: &[Sense],
    groups: &[addict_dictionary::index::SynonymGroup],
) -> Vec<Option<usize>> {
    let key = |text: &str| text.trim().to_lowercase();
    groups
        .iter()
        .map(|group| {
            let held: Vec<String> = group.synonyms.iter().map(|text| key(text)).collect();
            senses.iter().position(|sense| {
                !sense.synonyms.is_empty()
                    && sense
                        .synonyms
                        .iter()
                        .all(|synonym| held.contains(&key(synonym)))
            })
        })
        .collect()
}

/// The synonyms of `sense` with those of the `groups` that belong to it
/// after them, each once, in source order; borrowed when no group adds one.
fn sense_synonyms<'a>(
    sense: &'a Sense,
    groups: impl Iterator<Item = &'a addict_dictionary::index::SynonymGroup>,
) -> Cow<'a, [String]> {
    let key = |text: &str| text.trim().to_lowercase();
    let mut seen: Vec<String> = sense.synonyms.iter().map(|text| key(text)).collect();
    let mut added = Vec::new();
    for synonym in groups.flat_map(|group| &group.synonyms) {
        if !seen.contains(&key(synonym)) {
            seen.push(key(synonym));
            added.push(synonym.clone());
        }
    }
    if added.is_empty() {
        Cow::Borrowed(&sense.synonyms)
    } else {
        let mut all = sense.synonyms.clone();
        all.extend(added);
        Cow::Owned(all)
    }
}

/// An online text in a block of its own: what it is and its line.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Block<'a> {
    pub label: &'static str,
    pub line: Cow<'a, str>,
}

/// What is said about the chosen sense, beside and under its row.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Explained<'a> {
    /// The mark that stands above its definition.
    pub mark: &'static str,
    /// The online translation of its definition, once asked for.
    pub definition: Option<Block<'a>>,
    /// Its synonyms.
    pub synonyms: Listed<'a>,
}

/// One row of the list of senses.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SenseText<'a> {
    /// Its number in the list, from 1.
    pub number: usize,
    /// Its part of speech, as [`pos_label`] names it: its own, or the one
    /// its entries agree on; `None` when neither is known.
    pub pos: Option<&'a str>,
    /// Its definition as the dictionary gives it.
    pub definition: &'a str,
    /// How many synonyms it has, while it is not the chosen one and has any.
    pub count: Option<String>,
    /// What is said about it when it is the chosen one.
    pub explained: Option<Explained<'a>>,
}

/// The result of a lookup, in the parts the window shows apart. All of it
/// is text, never markup: the window shows it as written.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResultTexts<'a> {
    /// The one line of a result that is not an article.
    pub line: Option<Cow<'a, str>>,
    /// For an article of a verb form, what opens it: a line per lemma with
    /// the analyses of the form, then any note under them.
    pub analysis: Analysis,
    /// For an article of another language than the chosen one, which had no
    /// entry for the word, the line that names both.
    pub elsewhere: Option<String>,
    /// What stands above the list of senses: their kind and language.
    pub senses_label: &'static str,
    /// For an article, what stands above its list while no sense is chosen
    /// or when it has none.
    pub hint: Option<&'static str>,
    /// For an article, one row for each sense, in order.
    pub senses: Vec<SenseText<'a>>,
    /// For an article, its translations, which belong to the word.
    pub translations: Option<Listed<'a>>,
    /// For an article of a language beside English, the synonyms of the
    /// word as a whole, shown under its definitions; `None` when there is
    /// nothing to say.
    pub word_synonyms: Option<SynonymTexts<'a>>,
    /// For an article of a language beside English, its English glosses:
    /// rows to choose, one at a time with the senses.
    pub glosses: Option<GlossTexts<'a>>,
    /// The chosen English gloss, when one of [`ResultTexts::glosses`] is.
    pub gloss: Option<ChosenGloss<'a>>,
    /// For an article, the pronunciations of its entries in source order,
    /// each once; the window shows [`PRONUNCIATION_PREVIEW`] of them beside
    /// the headword and the rest behind a toggle.
    pub pronunciations: Vec<PronunciationText<'a>>,
}

/// How many pronunciations stand beside the headword, before the toggle
/// that shows the others.
pub const PRONUNCIATION_PREVIEW: usize = 1;

/// The tooltip of the toggle that shows the pronunciations past
/// [`PRONUNCIATION_PREVIEW`].
pub const MORE_PRONUNCIATIONS: Msg = msg!("Pronunciations of the word");

/// What the play button of a pronunciation says when hovered.
pub const PLAY_TOOLTIP: Msg = msg!("Play the pronunciation");

/// The tooltip of a play button whose playback failed. It names no cause:
/// the media backend's message may be translated.
pub const PLAYBACK_FAILED: Msg = msg!("Playback failed.");

/// The tooltip of an HTTP(S) recording when the network is unavailable.
pub const RECORDING_NEEDS_NETWORK: Msg = msg!("This recording needs the network.");

/// The link to the played recording's file and licence.
pub const COMMONS_FILE_LABEL: Msg = msg!("Commons file");

pub fn recording_credit_text(credit: &crate::recording::Credit) -> Option<String> {
    match (credit.author.as_deref(), credit.license.as_deref()) {
        (Some(author), Some(license)) => Some(format!("{author} · {license}")),
        (Some(text), None) | (None, Some(text)) => Some(text.to_owned()),
        (None, None) => None,
    }
}

/// One pronunciation of an article: plain texts, never markup.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PronunciationText<'a> {
    /// The headword of the entry it belongs to; see
    /// [`PronunciationText::prefix`].
    pub headword: &'a str,
    /// The transcription; `None` for a record that has a recording only.
    pub transcription: Option<&'a str>,
    /// What stands beside it: the source's labels, such as a region, and
    /// the notation when it is not IPA.
    pub labels: Vec<&'a str>,
    /// The recording to play: an ogg one when the record has one, else its
    /// first; `None` when it has none.
    pub audio: Option<&'a str>,
}

impl<'a> PronunciationText<'a> {
    /// What stands before the pronunciation when the window shows `word`:
    /// the headword of its entry when it is another word, as the lemma of
    /// a verb form is.
    pub fn prefix(&self, word: &str) -> Option<&'a str> {
        let word = word.trim();
        (!word.is_empty()
            && !self.headword.trim().is_empty()
            && self.headword.trim().to_lowercase() != word.to_lowercase())
        .then_some(self.headword)
    }
}

/// `text` as compared with another transcription: without the slashes around
/// a phonemic transcription or the brackets around a phonetic one, and
/// without syllable dots, so `kʌʃ`, `/kʌʃ/` and `[kʌʃ]` are one, and
/// `ˈkʌʃɪŋ` is `/ˈkʌ.ʃɪŋ/`; a phonetic transcription that says more, such
/// as `[kʰʌʃ]`, stays apart.
fn transcription_key(text: &str) -> String {
    let text = text.trim();
    let text = [('/', '/'), ('[', ']')]
        .into_iter()
        .find_map(|(open, close)| text.strip_prefix(open)?.strip_suffix(close))
        .unwrap_or(text);
    text.chars().filter(|c| *c != '.').collect()
}

/// The notation of `record` as compared with another one's: `None` for IPA,
/// which is not named on a row, as for a record that names no notation.
fn notation_key(record: &Pronunciation) -> Option<String> {
    record
        .notation
        .as_deref()
        .map(str::trim)
        .filter(|notation| !notation.is_empty() && !notation.eq_ignore_ascii_case("IPA"))
        .map(str::to_lowercase)
}

/// The pronunciations of `entries`, in their order, a record with the same
/// headword, transcription, notation and labels as one before it skipped (a
/// record without a transcription also needs the same recordings); a skipped
/// record lends its recording to the kept one when that has none.
/// Transcriptions are compared by [`transcription_key`] and notations by
/// [`notation_key`]; the kept row shows the first record's text. A
/// transcription without labels is dropped when the same headword has it
/// with labels, as that row says more. The rows of
/// one headword are then grouped, the headwords in the order they first
/// appear and each one's rows in source order.
fn pronunciation_texts(entries: &[LexicalEntry]) -> Vec<PronunciationText<'_>> {
    let mut kept: Vec<(&Pronunciation, PronunciationText<'_>)> = Vec::new();
    for entry in entries {
        for record in &entry.pronunciations {
            let audio = record
                .audio
                .iter()
                .find(|audio| {
                    audio
                        .format
                        .as_deref()
                        .is_some_and(|format| format.eq_ignore_ascii_case("ogg"))
                        || audio.url.to_lowercase().ends_with(".ogg")
                })
                .or(record.audio.first())
                .map(|audio| audio.url.as_str());
            let transcription = record
                .text
                .as_deref()
                .filter(|text| !text.trim().is_empty());
            if transcription.is_none() && audio.is_none() {
                continue;
            }
            let headword = entry.identity.headword.as_str();
            let key = transcription.map(transcription_key);
            let notation = notation_key(record);
            if let Some((_, earlier)) = kept.iter_mut().find(|(earlier, text)| {
                text.headword == headword
                    && text.transcription.map(transcription_key) == key
                    && notation_key(earlier) == notation
                    && earlier.labels == record.labels
                    // Each recording without a transcription keeps its row.
                    && (transcription.is_some() || earlier.audio == record.audio)
            }) {
                earlier.audio = earlier.audio.or(audio);
                continue;
            }
            let mut labels: Vec<&str> = record
                .labels
                .iter()
                .map(String::as_str)
                .filter(|label| !label.trim().is_empty())
                .collect();
            if let Some(notation) = record.notation.as_deref().filter(|notation| {
                transcription.is_some()
                    && !notation.trim().is_empty()
                    && !notation.trim().eq_ignore_ascii_case("IPA")
            }) {
                labels.push(notation);
            }
            kept.push((
                record,
                PronunciationText {
                    headword: &entry.identity.headword,
                    transcription,
                    labels,
                    audio,
                },
            ));
        }
    }
    // The rows of a headword stand together, in the order of its first row,
    // so that one word's transcriptions from two sources are side by side;
    // the order is taken before a row gives way, so a word keeps its place.
    let mut headwords: Vec<&str> = Vec::new();
    for (_, text) in &kept {
        if !headwords.contains(&text.headword) {
            headwords.push(text.headword);
        }
    }
    // A transcription without labels says less than the same one with
    // labels, so it gives way to that row and lends it its recording.
    let labelled =
        |record: &Pronunciation| record.labels.iter().any(|label| !label.trim().is_empty());
    let mut index = 0;
    while index < kept.len() {
        let (record, text) = &kept[index];
        let (headword, audio) = (text.headword, text.audio);
        let key = text.transcription.map(transcription_key);
        let notation = notation_key(record);
        let fuller = (key.is_some() && !labelled(record))
            .then(|| {
                kept.iter().position(|(other, text)| {
                    labelled(other)
                        && text.headword == headword
                        && text.transcription.map(transcription_key) == key
                        && notation_key(other) == notation
                })
            })
            .flatten();
        match fuller {
            Some(fuller) => {
                let text = &mut kept[fuller].1;
                text.audio = text.audio.or(audio);
                kept.remove(index);
            }
            None => index += 1,
        }
    }
    let mut texts: Vec<_> = kept.into_iter().map(|(_, text)| text).collect();
    texts.sort_by_key(|text| headwords.iter().position(|word| *word == text.headword));
    texts
}

/// The name of the part of speech `pos`: a fixed English one for a known
/// category, the source's label as written for another.
pub fn pos_label(pos: &PartOfSpeech) -> &str {
    let Some(category) = pos.category else {
        return &pos.label;
    };
    match category {
        Pos::Noun => tr!("noun"),
        Pos::Verb => tr!("verb"),
        Pos::Adjective | Pos::AdjectiveSatellite => tr!("adjective"),
        Pos::Adverb => tr!("adverb"),
        Pos::Pronoun => tr!("pronoun"),
        Pos::Determiner => tr!("determiner"),
        Pos::Article => tr!("article"),
        Pos::Preposition => tr!("preposition"),
        Pos::Postposition => tr!("postposition"),
        Pos::Conjunction => tr!("conjunction"),
        Pos::Interjection => tr!("interjection"),
        Pos::Numeral => tr!("numeral"),
        Pos::Particle => tr!("particle"),
        Pos::ProperNoun => tr!("proper noun"),
        Pos::Auxiliary => tr!("auxiliary verb"),
        Pos::Affix => tr!("affix"),
        Pos::Prefix => tr!("prefix"),
        Pos::Suffix => tr!("suffix"),
        Pos::Infix => tr!("infix"),
        Pos::Circumfix => tr!("circumfix"),
        Pos::Contraction => tr!("contraction"),
        Pos::Abbreviation => tr!("abbreviation"),
        Pos::Acronym => tr!("acronym"),
        Pos::Symbol => tr!("symbol"),
        Pos::Letter => tr!("letter"),
        Pos::Phrase => tr!("phrase"),
        Pos::Proverb => tr!("proverb"),
        Pos::Idiom => tr!("idiom"),
        Pos::Punctuation => tr!("punctuation"),
    }
}

/// The part of speech of `sense`: its own or, without one, the one its
/// entries among `entries` agree on; `None` when they disagree or say
/// nothing.
fn sense_pos<'a>(sense: &'a Sense, entries: &'a [LexicalEntry]) -> Option<&'a str> {
    if let Some(pos) = &sense.part_of_speech {
        return Some(pos_label(pos));
    }
    let mut labels = entries
        .iter()
        .filter(|entry| sense.entries.contains(&entry.identity))
        .filter_map(|entry| entry.part_of_speech.as_ref().map(pos_label));
    let first = labels.next()?;
    labels.all(|label| label == first).then_some(first)
}

/// The English gloss chosen in an article of a language beside English.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChosenGloss<'a> {
    /// Its index among the glosses.
    pub index: usize,
    /// The online translation of the gloss, once asked for; never for a
    /// blank gloss, nor for one refused for want of a key.
    pub definition: Option<Block<'a>>,
    /// The translation was refused because there is no DeepL key: the
    /// line [`GLOSS_NO_KEY`] stands in its place.
    pub no_key: bool,
}

/// The line under the label of the English glosses, with `my` language.
/// With English mine a gloss is never translated, so the line does not
/// offer it. No wildcard arm.
fn gloss_hint(my: Language) -> &'static str {
    match my {
        Language::En => tr!("Click a gloss to look the English word up."),
        Language::Es => tr!("Click a gloss to see it in Spanish and look the English word up."),
        Language::Ca => tr!("Click a gloss to see it in Catalan and look the English word up."),
        Language::Ru => tr!("Click a gloss to see it in Russian and look the English word up."),
    }
}

/// What stands under the chosen gloss when it cannot be translated for want
/// of a DeepL key.
pub const GLOSS_NO_KEY: Msg =
    msg!("The definition is translated online. Add a DeepL key in Settings.");

/// What stands before the English word of the chosen gloss.
pub const LOOK_UP_ENGLISH: Msg = msg!("Look up in English:");

/// What stands before the lemma of a gloss that names a form of it, when
/// the analysis of the word says which form.
const FORM_OF: Msg = msg!("Form of");

/// The tag of the glosses that name a form of another word.
pub const FORM_TAG: Msg = msg!("form");

/// The English glosses of a word, as the window lays them out, or the line
/// that there are none.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GlossTexts<'a> {
    Glosses(Glosses<'a>),
    Missing(&'static str),
}

/// The English glosses grouped by their part of speech, those that name a
/// form of another word apart, after them; numbered in that order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Glosses<'a> {
    pub label: &'static str,
    /// What stands beside the label: how many glosses and forms.
    pub count: String,
    pub hint: &'static str,
    pub groups: Vec<GlossGroup<'a>>,
    pub forms: Vec<FormRow<'a>>,
    /// The glosses as the dictionary gives them, in its order.
    pub all: &'a [String],
}

/// The glosses of one part of speech; `pos` is `None` for those the source
/// gives none for.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GlossGroup<'a> {
    pub pos: Option<&'a str>,
    pub rows: Vec<GlossRow<'a>>,
}

/// One gloss: what it says, bold, and what the source adds in parentheses,
/// dim; the English word to look up, when one stands out.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GlossRow<'a> {
    /// Its index among the glosses as the dictionary gives them.
    pub index: usize,
    /// Its number in the window, from 1.
    pub number: usize,
    pub head: &'a str,
    pub qualifier: Option<&'a str>,
    pub lookup: Option<&'a str>,
}

/// A gloss that names a form of another word: what form, the lemma as a
/// link, and the analysis of the word for that lemma when there is one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FormRow<'a> {
    pub number: usize,
    /// "Form of" with an analysis, else the source's own words, such as
    /// "Alternative form of".
    pub description: String,
    pub lemma: &'a str,
    pub qualifier: Option<&'a str>,
    pub analysis: Option<AnalysisLine>,
}

impl GlossTexts<'_> {
    /// The section as one line: the label and every gloss in the
    /// dictionary's order, or the missing line.
    #[cfg(test)]
    pub fn line(&self) -> String {
        match self {
            Self::Glosses(glosses) => format!("{} {}", glosses.label, glosses.all.join(", ")),
            Self::Missing(line) => (*line).to_owned(),
        }
    }
}

/// `text` without what the source adds in parentheses at its end, and
/// that addition: `sol (a unit of currency)` is `sol` and `a unit of
/// currency`.
fn split_qualifier(text: &str) -> (&str, Option<&str>) {
    let text = text.trim();
    match text.find(" (") {
        Some(open) if text.ends_with(')') => {
            let qualifier = text[open + 2..text.len() - 1].trim();
            (
                text[..open].trim(),
                (!qualifier.is_empty()).then_some(qualifier),
            )
        }
        _ => (text, None),
    }
}

/// The words that mark the start of a gloss such as `third-person singular
/// present indicative of soler` as the name of a form.
const FORM_MARKS: [&str; 16] = [
    "form",
    "singular",
    "plural",
    "participle",
    "gerund",
    "infinitive",
    "inflection",
    "indicative",
    "subjunctive",
    "imperative",
    "conditional",
    "masculine",
    "feminine",
    "diminutive",
    "augmentative",
    "superlative",
];

/// The description and the lemma of a gloss that names a form of one word,
/// such as `alternative form of soler`.
fn form_of(head: &str) -> Option<(&str, &str)> {
    let (description, lemma) = head.rsplit_once(" of ")?;
    if lemma.is_empty() || lemma.contains(char::is_whitespace) {
        return None;
    }
    let marked = description
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .any(|word| FORM_MARKS.contains(&word));
    marked.then_some((description, lemma))
}

/// `text` with its first letter in capitals.
fn capitalized(text: &str) -> String {
    let mut chars = text.chars();
    chars.next().map_or_else(String::new, |first| {
        first.to_uppercase().chain(chars).collect()
    })
}

/// The English word of a gloss to look up: its first part, before a comma
/// or a semicolon, without an article or the `to` of an infinitive;
/// `None` when nothing but marks is left.
fn english_lookup(head: &str) -> Option<&str> {
    let first = head.split([',', ';']).next()?.trim();
    let first = ["the ", "a ", "an ", "to "]
        .iter()
        .find_map(|article| first.strip_prefix(article))
        .unwrap_or(first)
        .trim_end_matches('.')
        .trim();
    first.chars().any(char::is_alphabetic).then_some(first)
}

/// The glosses `english` of a word read in `grouped`, laid out as
/// [`Glosses`] says; each takes the part of speech its source gives it,
/// and a form takes the analysis the word has for its lemma.
fn gloss_texts<'a>(
    english: &'a [String],
    grouped: &'a Grouped,
    analysis: &Analysis,
    my: Language,
) -> GlossTexts<'a> {
    if english.is_empty() {
        return GlossTexts::Missing(NO_GLOSS.tr());
    }
    let pos_of = |gloss: &str| {
        grouped
            .sense_metadata
            .iter()
            .find(|sourced| sourced.sense.definition == gloss)
            .and_then(|sourced| sourced.sense.part_of_speech.as_ref())
            .map(pos_label)
    };
    let mut groups: Vec<GlossGroup<'a>> = Vec::new();
    let mut forms = Vec::new();
    for (index, gloss) in english.iter().enumerate() {
        let (head, qualifier) = split_qualifier(gloss);
        if let Some((description, lemma)) = form_of(head) {
            let lowered = description.to_lowercase();
            let analysis = analysis
                .lines
                .iter()
                .find(|line| line.lemma == lemma)
                .filter(|_| {
                    !lowered
                        .split(|c: char| !c.is_alphanumeric())
                        .any(|word| word == "form")
                })
                .cloned();
            forms.push(FormRow {
                number: 0,
                description: if analysis.is_some() {
                    FORM_OF.tr().to_owned()
                } else {
                    format!("{} of", capitalized(description))
                },
                lemma,
                qualifier,
                analysis,
            });
            continue;
        }
        let row = GlossRow {
            index,
            number: 0,
            head,
            qualifier,
            lookup: english_lookup(head),
        };
        let pos = pos_of(gloss);
        match groups.iter_mut().find(|group| group.pos == pos) {
            Some(group) => group.rows.push(row),
            None => groups.push(GlossGroup {
                pos,
                rows: vec![row],
            }),
        }
    }
    let mut number = 0;
    for row in groups.iter_mut().flat_map(|group| &mut group.rows) {
        number += 1;
        row.number = number;
    }
    let glosses = number;
    for form in &mut forms {
        number += 1;
        form.number = number;
    }
    let (glosses, forms_count) = (
        trn!(glosses, "{count} gloss", "{count} glosses"),
        trn!(forms.len(), "{count} form", "{count} forms"),
    );
    let count = match (groups.is_empty(), forms.is_empty()) {
        (_, true) => glosses,
        (true, false) => forms_count,
        (false, false) => format!("{glosses} · {forms_count}"),
    };
    GlossTexts::Glosses(Glosses {
        label: ENGLISH_LABEL.tr(),
        count,
        hint: gloss_hint(my),
        groups,
        forms,
        all: english,
    })
}

/// What is chosen in the shown result: a sense of its definitions or, in an
/// article of a language beside English, one of its English glosses. One at
/// a time.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Choice {
    /// The sense with this index.
    Sense(usize),
    /// The English gloss with this index.
    Gloss(usize),
}

/// Where the shell keeps the DeepL key, or its guidance when no file is configured.
#[derive(Debug, Clone, Copy)]
pub enum KeyLocation<'a> {
    File(&'a Path),
    Hint(&'a str),
}

/// The parts of `lookup` with the sense `chosen` in it, as
/// [`choice_texts`] gives them; for the tests.
#[cfg(test)]
pub fn result_texts<'a>(
    lookup: &'a Lookup,
    chosen: Option<usize>,
    definition: Option<&'a Online>,
    key_file: Option<&Path>,
) -> ResultTexts<'a> {
    choice_texts(
        lookup,
        chosen.map(Choice::Sense),
        definition,
        key_file.map_or(tests::NO_KEY_LOCATION, KeyLocation::File),
        None,
        Translating::default(),
    )
}

/// The parts of `lookup` with `choice` in it; a choice the result does not
/// have is no choice. The online translation of the definition,
/// `definition`, stands under the chosen sense or gloss when its text is not
/// blank. A refusal about the key uses `key_location`, as in
/// [`online_rows`]. An article that the language `elsewhere.1` gave for a
/// word the chosen language `elsewhere.0` had no entry for has the line
/// that names both. The translations row of an article is for the target
/// `translating` gives its language ([`Translating::target`]): the
/// dictionary's translations for that target, or a line naming the
/// missing pair dictionary. No wildcard arm: a new variant does not
/// compile until it is given its text.
pub fn choice_texts<'a>(
    lookup: &'a Lookup,
    choice: Option<Choice>,
    definition: Option<&'a Online>,
    key_location: KeyLocation<'_>,
    elsewhere: Option<(Language, Language)>,
    translating: Translating,
) -> ResultTexts<'a> {
    let elsewhere = elsewhere
        .filter(|(chosen, found)| chosen != found)
        .map(|(chosen, found)| elsewhere_text(chosen, found));
    let texts = lookup_texts(lookup, choice, definition, key_location, translating);
    match lookup {
        // Without the Russian article only its translations show, and the
        // hint says the article is not downloaded: no line names it.
        Lookup::Grouped {
            language: Language::Ru,
            grouped,
        } if grouped.definitions.is_none() => texts,
        Lookup::Article(_) | Lookup::Grouped { .. } => ResultTexts { elsewhere, ..texts },
        // A Russian word is answered by the chosen language only.
        Lookup::FromRussian { .. }
        | Lookup::Pending
        | Lookup::NoEntry { .. }
        | Lookup::NoDictionary(_)
        | Lookup::NotImported { .. }
        | Lookup::NoRussianDictionary(_)
        | Lookup::Unreadable(_)
        | Lookup::Unfinished => texts,
    }
}

/// The parts of `lookup` with `choice` in it, with no line about another
/// language; see [`choice_texts`].
fn lookup_texts<'a>(
    lookup: &'a Lookup,
    choice: Option<Choice>,
    definition: Option<&'a Online>,
    key_location: KeyLocation<'_>,
    translating: Translating,
) -> ResultTexts<'a> {
    let chosen = match choice {
        Some(Choice::Sense(index)) => Some(index),
        Some(Choice::Gloss(_)) | None => None,
    };
    let line = |text: Cow<'a, str>| ResultTexts {
        line: Some(text),
        analysis: Analysis::default(),
        elsewhere: None,
        senses_label: SENSES_LABEL.tr(),
        hint: None,
        senses: Vec::new(),
        translations: None,
        word_synonyms: None,
        glosses: None,
        gloss: None,
        pronunciations: Vec::new(),
    };
    match lookup {
        Lookup::Pending => line(Cow::Borrowed(PENDING.tr())),
        Lookup::Article(article) => article_texts(
            article,
            chosen,
            definition,
            key_location,
            translating.target(Language::En),
            translating.my,
        ),
        Lookup::Grouped { language, grouped } => grouped_texts(
            *language,
            grouped,
            choice,
            definition,
            key_location,
            translating.target(*language),
            translating.my,
        ),
        // The list of translations alone: no senses, synonyms or glosses.
        Lookup::FromRussian {
            language,
            translations,
        } => ResultTexts {
            line: None,
            translations: Some(Listed::Items {
                label: translations_label(*language),
                items: Cow::Borrowed(translations),
            }),
            ..line(Cow::Borrowed(""))
        },
        Lookup::NoEntry { word } => line(Cow::Owned(tr!(
            "The dictionary has no entry for “{word}”.",
            word = word
        ))),
        Lookup::NoDictionary(language) => line(Cow::Owned(tr!(
            "There is no offline dictionary for {language}. {recovery}",
            language = language_in_text(*language),
            recovery = recovery_text()
        ))),
        Lookup::NotImported { word } => line(Cow::Owned(tr!(
            "There is no imported dictionary to look “{word}” up in. {recovery}",
            word = word,
            recovery = recovery_text()
        ))),
        Lookup::NoRussianDictionary(language) => line(Cow::Owned(format!(
            "{} {}",
            missing_from_russian(*language),
            recovery_text()
        ))),
        Lookup::Unreadable(file) => line(Cow::Owned(tr!(
            "The word was not looked up: {reason}",
            reason = unreadable_text(*file)
        ))),
        Lookup::Unfinished => line(Cow::Borrowed(UNFINISHED.tr())),
    }
}

/// The parts of `article`, its translations row for `target`; the
/// definition is translated into `my` language. See [`choice_texts`].
fn article_texts<'a>(
    article: &'a Article,
    chosen: Option<usize>,
    definition: Option<&'a Online>,
    key_location: KeyLocation<'_>,
    target: Language,
    my: Language,
) -> ResultTexts<'a> {
    let (hint, senses) = sense_texts(
        &article.senses,
        &article.entries,
        &[],
        chosen,
        definition,
        key_location,
        my,
    );
    ResultTexts {
        line: None,
        analysis: Analysis::default(),
        elsewhere: None,
        senses_label: SENSES_LABEL.tr(),
        hint: hint.or(article.senses.is_empty().then_some(NO_DEFINITIONS.tr())),
        senses,
        translations: match target {
            Language::Ru => Some(Listed::of(
                translations_label(Language::Ru),
                &article.translations,
                no_translation(Language::Ru),
            )),
            Language::Es | Language::Ca => {
                Some(Listed::Missing(missing_pair(Language::En, target)))
            }
            Language::En => None,
        },
        word_synonyms: None,
        glosses: None,
        gloss: None,
        pronunciations: pronunciation_texts(&article.entries),
    }
}

/// The parts of what the indexes of `language` gave, each
/// kind in its own part, a kind with no index or with nothing for the word
/// said by its own line. `choice` is a sense of the definitions or an
/// English gloss, and the online translation `definition` stands under it.
/// The translations row is for `target`, as in [`choice_texts`]; the
/// definition is translated into `my` language. English and Russian have
/// their senses, translations and pronunciations alone: no synonyms of the
/// word, no English glosses and no analysis.
fn grouped_texts<'a>(
    language: Language,
    grouped: &'a Grouped,
    choice: Option<Choice>,
    definition: Option<&'a Online>,
    key_location: KeyLocation<'_>,
    target: Language,
    my: Language,
) -> ResultTexts<'a> {
    let senses = grouped.definitions.as_deref().unwrap_or_default();
    let chosen = match choice {
        Some(Choice::Sense(index)) => Some(index),
        Some(Choice::Gloss(_)) | None => None,
    };
    let senses_only = matches!(language, Language::En | Language::Ru);
    let groups = if senses_only {
        &[]
    } else {
        grouped.synonyms.as_deref().unwrap_or_default()
    };
    let (hint, rows) = sense_texts(
        senses,
        &grouped.entries,
        groups,
        chosen,
        definition,
        key_location,
        my,
    );
    let hint = match &grouped.definitions {
        None if language == Language::En => Some(NO_DEFINITIONS.tr()),
        None => Some(missing_definitions(language)),
        Some(senses) if senses.is_empty() => Some(no_definitions(language)),
        Some(_) => hint.filter(|_| !matches!(choice, Some(Choice::Gloss(_)))),
    };
    let texts = ResultTexts {
        line: None,
        analysis: Analysis::default(),
        elsewhere: None,
        senses_label: definitions_label(language),
        hint,
        senses: rows,
        translations: translations_row(language, grouped, target),
        word_synonyms: None,
        glosses: None,
        gloss: None,
        pronunciations: pronunciation_texts(&grouped.entries),
    };
    if senses_only {
        return texts;
    }
    let in_senses = senses.iter().any(|sense| !sense.synonyms.is_empty());
    // A meaning that a sense took stands under that sense: only the others
    // are the word's.
    let matched = matched_groups(senses, groups);
    let unmatched: Vec<_> = groups
        .iter()
        .zip(&matched)
        .filter(|(_, sense)| sense.is_none())
        .map(|(group, _)| group)
        .collect();
    let word_synonyms = match &grouped.synonyms {
        // The senses have their own: nothing to say about the word.
        None if in_senses => None,
        None => Some(SynonymTexts::Missing(missing_synonyms(language))),
        Some(_) if unmatched.is_empty() && (in_senses || matched.iter().any(Option::is_some)) => {
            None
        }
        Some(_) if unmatched.is_empty() => Some(SynonymTexts::Missing(NO_WORD_SYNONYMS.tr())),
        Some(_) if senses.is_empty() => Some(SynonymTexts::Groups {
            label: word_synonyms_label(language),
            count: meanings_count(unmatched.len(), false),
            groups: unmatched,
        }),
        Some(_) => Some(SynonymTexts::Groups {
            label: more_synonyms_label(language),
            count: meanings_count(unmatched.len(), true),
            groups: unmatched,
        }),
    };
    let analysis = analysis(language, grouped);
    let glosses = match &grouped.english {
        None => GlossTexts::Missing(missing_english(language)),
        Some(english) => gloss_texts(english, grouped, &analysis, my),
    };
    let gloss = match choice {
        Some(Choice::Gloss(index)) => grouped
            .english
            .as_deref()
            .and_then(|english| english.get(index))
            .map(|text| {
                let no_key = matches!(definition, Some(Online::Refused(Refusal::Key)));
                ChosenGloss {
                    index,
                    definition: definition
                        .filter(|_| !text.trim().is_empty() && !no_key)
                        .map(|online| Block {
                            label: definition_label(my),
                            line: online_line(online, key_location, my),
                        }),
                    no_key,
                }
            }),
        Some(Choice::Sense(_)) | None => None,
    };
    ResultTexts {
        analysis,
        word_synonyms,
        glosses: Some(glosses),
        gloss,
        ..texts
    }
}

/// The rows of `senses` with the sense `chosen` explained, and the hint that
/// stands above them while none is chosen; no hint for an empty list. A
/// sense's part of speech comes from `entries` when it has none of its own.
/// A sense's synonyms are its own and those of the synonym meanings of
/// `groups` that belong to it, as [`matched_groups`] finds them. The
/// definition is translated into `my` language.
fn sense_texts<'a>(
    senses: &'a [Sense],
    entries: &'a [LexicalEntry],
    groups: &'a [addict_dictionary::index::SynonymGroup],
    chosen: Option<usize>,
    definition: Option<&'a Online>,
    key_location: KeyLocation<'_>,
    my: Language,
) -> (Option<&'static str>, Vec<SenseText<'a>>) {
    let chosen = chosen.filter(|index| *index < senses.len());
    let hint = (!senses.is_empty() && chosen.is_none()).then_some(CHOOSE_SENSE.tr());
    let matched = matched_groups(senses, groups);
    let rows = senses
        .iter()
        .enumerate()
        .map(|(index, sense)| {
            let synonyms = sense_synonyms(
                sense,
                groups
                    .iter()
                    .zip(&matched)
                    .filter(|(_, sense)| **sense == Some(index))
                    .map(|(group, _)| group),
            );
            let chosen = chosen == Some(index);
            SenseText {
                number: index + 1,
                pos: sense_pos(sense, entries),
                definition: &sense.definition,
                count: (!chosen && !synonyms.is_empty()).then(|| synonyms_count(synonyms.len())),
                explained: chosen.then(|| Explained {
                    mark: EXPLANATION_MARK.tr(),
                    definition: definition
                        .filter(|_| !sense.definition.trim().is_empty())
                        .map(|online| Block {
                            label: definition_label(my),
                            line: online_line(online, key_location, my),
                        }),
                    synonyms: Listed::of_cow(SYNONYMS_LABEL.tr(), synonyms, NO_SYNONYMS.tr()),
                }),
            }
        })
        .collect();
    (hint, rows)
}

/// Where one online request stands.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Online {
    /// The request runs; its end is not known yet.
    Pending,
    /// The text the translator gave, in my language.
    Translated(String),
    /// The request gave no translation.
    Refused(Refusal),
}

/// Where the translation of the sentence itself stands.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Whole {
    /// The sentence was asked for.
    Asked(Online),
    /// The text is too long to be sent as a sentence: nothing was asked.
    TooLong,
}

/// The online texts the window shows, each in a block of its own; `None`
/// where there is no block.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct OnlineTexts<'a> {
    /// The chosen word, translated in its sentence.
    pub word: Option<&'a Online>,
    /// The sentence itself.
    pub sentence: Option<&'a Whole>,
    /// The only word of the text, translated without a sentence.
    pub lone: Option<&'a Online>,
}

/// What stands beside the online translation of the chosen word in its
/// sentence.
const ONLINE_WORD_LABEL: Msg = msg!("In this sentence");

/// What stands beside the online translation of a word that has no sentence.
const ONLINE_LONE_LABEL: Msg = msg!("Without a sentence");

/// What stands beside the online translation of the sentence itself.
const ONLINE_SENTENCE_LABEL: Msg = msg!("Whole sentence");

/// The dim line under the answer: where it came from.
pub(crate) const ONLINE_SOURCE: Msg = msg!("Online · DeepL");

/// The dim line under an answer from the offline dictionary alone.
pub const OFFLINE_SOURCE: Msg = msg!("Offline dictionary");

/// The dim line under an answer that has both.
pub(crate) const BOTH_SOURCES: Msg = msg!("Online · DeepL, offline dictionary");

/// What stands before the dictionary's translations when the word is
/// translated in its sentence.
pub const WHOLE_WORD_LABEL: Msg = msg!("The word as a whole:");

/// The note that stands in the card while there is no DeepL key: what is
/// not done, what a key would give, and the button that adds one.
pub const NO_KEY_LINE: Msg = msg!("The sentence is not translated offline.");
pub const NO_KEY_HINT: Msg = msg!("With a DeepL key, the word is translated in its sentence.");
pub const ADD_KEY_LABEL: Msg = msg!("Add DeepL key…");

/// The tip under the card of a word looked up without its sentence.
pub const LONE_WORD_TIP: Msg =
    msg!("Select the whole sentence, not only the word, to see how it is translated there.");

/// The line of an online request that still runs.
const ONLINE_PENDING: Msg = msg!("Translating online…");

/// The fallback line for an unclassified failure.
const ONLINE_UNAVAILABLE: Msg = msg!("Online translation is not available.");

/// The line of a text that is not sent as a sentence because of its length.
const ONLINE_TOO_LONG: Msg = msg!("The sentence is too long to translate.");

/// How the line of an online row reads, so the window styles it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OnlineState {
    /// The translation as it came.
    Translated,
    /// The request still runs.
    Pending,
    /// No translation: a refusal, or a text too long to send.
    Failed,
}

/// One online text in a row of its own: what it is, its line and how the
/// line reads. The line is text, never markup.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OnlineRow<'a> {
    pub label: Cow<'a, str>,
    pub line: Cow<'a, str>,
    pub state: OnlineState,
    /// The translation of the word, which stands out from the sentence.
    pub word: bool,
    /// Which online text it is.
    pub kind: OnlineKind,
    /// The request was refused because there is no DeepL key at all.
    pub no_key: bool,
}

/// Which online text a row holds.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OnlineKind {
    /// The chosen word, translated in its sentence.
    Word,
    /// The only word of the text, translated without a sentence.
    Lone,
    /// The sentence itself.
    Sentence,
}

impl OnlineRow<'_> {
    /// The same row, holding its own label and line.
    pub fn into_owned(self) -> OnlineRow<'static> {
        OnlineRow {
            label: Cow::Owned(self.label.into_owned()),
            line: Cow::Owned(self.line.into_owned()),
            ..self
        }
    }
}

/// One line of the answer and how it reads.
pub type AnswerLine<'a> = (Cow<'a, str>, OnlineState);

/// The answer at the top of the card: the word in my language, first.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Answer<'a> {
    /// What it is.
    pub label: &'static str,
    /// The answer itself, large: the word in its sentence, the word without
    /// one, or the first translation of the dictionary.
    pub word: Option<AnswerLine<'a>>,
    /// Under it, the sentence translated.
    pub sentence: Option<AnswerLine<'a>>,
    /// Under them, the other translations of the dictionary, as pills.
    pub pills: &'a [String],
    /// The line of a dictionary with no translation, in place of the pills.
    pub missing: Option<&'static str>,
    /// Where the answer came from.
    pub source: &'static str,
    /// For a word translated in its sentence, the dictionary's translations
    /// of the word as a whole, which stand beside [`WHOLE_WORD_LABEL`] under
    /// the analysis, or the line that there are none.
    pub whole: Option<Listed<'a>>,
    /// There is no DeepL key: the card says what one would give.
    pub no_key: bool,
}

/// The answer of `translations`, the dictionary's, and the online `rows`,
/// or `None` when neither has anything. The word translated in its
/// sentence is the answer when it is asked for, with the dictionary's
/// translations as [`Answer::whole`]; else the word translated without a
/// sentence, with the dictionary's as pills; else the dictionary's first,
/// with its others as pills. Rows refused for want of a key are no answer:
/// [`Answer::no_key`] says so instead. An answer without the dictionary's
/// own label is named by `language`, the language it is in
/// ([`Translating::answer_language`]).
pub fn answer_texts<'a>(
    translations: Option<&'a Listed<'a>>,
    rows: &'a [OnlineRow<'a>],
    language: Language,
) -> Option<Answer<'a>> {
    let no_key = !rows.is_empty() && rows.iter().all(|row| row.no_key);
    let find = |kind: OnlineKind| {
        rows.iter()
            .filter(|_| !no_key)
            .find(|row| row.kind == kind)
            .map(|row| (Cow::Borrowed(row.line.as_ref()), row.state))
    };
    let (label, items, missing) = match translations {
        Some(Listed::Items { label, items }) => (Some(*label), items.as_ref(), None),
        Some(Listed::Missing(line)) => (None, &[][..], Some(*line)),
        None => (None, &[][..], None),
    };
    let label = label
        .unwrap_or(translations_label(language))
        .trim_end_matches(':');
    let sentence = find(OnlineKind::Sentence);
    if let Some(word) = find(OnlineKind::Word) {
        return Some(Answer {
            label: ONLINE_WORD_LABEL.tr(),
            word: Some(word),
            sentence,
            pills: &[],
            missing: None,
            source: ONLINE_SOURCE.tr(),
            whole: translations.cloned(),
            no_key,
        });
    }
    if let Some(lone) = find(OnlineKind::Lone) {
        return Some(Answer {
            label: dictionary_language(language),
            word: Some(lone),
            sentence,
            pills: items,
            missing,
            source: if items.is_empty() {
                ONLINE_SOURCE.tr()
            } else {
                BOTH_SOURCES.tr()
            },
            whole: None,
            no_key,
        });
    }
    if items.is_empty() && missing.is_none() && sentence.is_none() && !no_key {
        return None;
    }
    let source = match (items.is_empty(), sentence.is_some()) {
        (false, true) => BOTH_SOURCES.tr(),
        (true, true) => ONLINE_SOURCE.tr(),
        (_, false) => OFFLINE_SOURCE.tr(),
    };
    Some(Answer {
        label,
        word: items
            .first()
            .map(|first| (Cow::Borrowed(first.as_str()), OnlineState::Translated)),
        sentence,
        pills: items.get(1..).unwrap_or_default(),
        missing,
        source,
        whole: None,
        no_key,
    })
}

/// The online texts as rows: the word in its sentence, the word without a
/// sentence and the sentence, in this order; empty when there is none. A
/// row's line is the pending line, the translation as it came, the line of
/// a refusal or the line of a text that is too long. A refusal about the
/// key uses `key_location` for the file path or the shell's hint;
/// one about the language names `my` language, which the texts are sent
/// into.
pub fn online_rows<'a>(
    texts: &OnlineTexts<'a>,
    key_location: KeyLocation<'_>,
    my: Language,
) -> Vec<OnlineRow<'a>> {
    let mut rows = Vec::new();
    if let Some(online) = texts.word {
        rows.push(online_row(
            ONLINE_WORD_LABEL.tr(),
            online,
            key_location,
            my,
            OnlineKind::Word,
        ));
    }
    if let Some(online) = texts.lone {
        rows.push(online_row(
            ONLINE_LONE_LABEL.tr(),
            online,
            key_location,
            my,
            OnlineKind::Lone,
        ));
    }
    if let Some(whole) = texts.sentence {
        rows.push(match whole {
            Whole::Asked(online) => online_row(
                ONLINE_SENTENCE_LABEL.tr(),
                online,
                key_location,
                my,
                OnlineKind::Sentence,
            ),
            Whole::TooLong => OnlineRow {
                label: Cow::Borrowed(ONLINE_SENTENCE_LABEL.tr()),
                line: Cow::Borrowed(ONLINE_TOO_LONG.tr()),
                state: OnlineState::Failed,
                word: false,
                kind: OnlineKind::Sentence,
                no_key: false,
            },
        });
    }
    rows
}

/// The row of `online` beside `label`.
fn online_row<'a>(
    label: &'static str,
    online: &'a Online,
    key_location: KeyLocation<'_>,
    my: Language,
    kind: OnlineKind,
) -> OnlineRow<'a> {
    let state = match online {
        Online::Pending => OnlineState::Pending,
        Online::Translated(_) => OnlineState::Translated,
        Online::Refused(_) => OnlineState::Failed,
    };
    OnlineRow {
        label: Cow::Borrowed(label),
        line: online_line(online, key_location, my),
        state,
        word: kind != OnlineKind::Sentence,
        kind,
        no_key: matches!(online, Online::Refused(Refusal::Key)),
    }
}

/// The line of one online request: the pending line, the translation as it
/// came or the line of a refusal, for a text sent into `my` language. No
/// wildcard arm: a new state does not compile until it is given its line.
fn online_line<'a>(
    online: &'a Online,
    key_location: KeyLocation<'_>,
    my: Language,
) -> Cow<'a, str> {
    match online {
        Online::Pending => Cow::Borrowed(ONLINE_PENDING.tr()),
        Online::Translated(text) => Cow::Borrowed(text),
        Online::Refused(refusal) => Cow::Owned(refusal_text(*refusal, key_location, my)),
    }
}

/// The line of `refusal`, which says what failed. A refusal about the key
/// uses `key_location` for the file path or the shell's hint; one
/// about the language names `my` language, which the text was sent into. No
/// wildcard arm: a new refusal does not compile until it is given its line.
fn refusal_text(refusal: Refusal, key_location: KeyLocation<'_>, my: Language) -> String {
    let unsupported;
    let line = match refusal {
        Refusal::Key => tr!("A DeepL key is required."),
        Refusal::UnreadableKey => tr!("Cannot read the DeepL key file."),
        Refusal::UnsafeKey => tr!("The DeepL key file must have permissions 0600."),
        Refusal::RejectedKey => tr!("DeepL rejected the key."),
        Refusal::Network => tr!("Cannot connect to DeepL."),
        Refusal::Quota => tr!("The DeepL quota is exhausted."),
        Refusal::UnsupportedLanguage => {
            unsupported = tr!(
                "DeepL does not support translation from this language into {language}.",
                language = language_in_text(my)
            );
            unsupported.as_str()
        }
        Refusal::TimedOut => tr!("Online translation timed out."),
        Refusal::Other => ONLINE_UNAVAILABLE.tr(),
    };
    if matches!(
        refusal,
        Refusal::Key | Refusal::UnreadableKey | Refusal::UnsafeKey | Refusal::RejectedKey
    ) {
        match key_location {
            KeyLocation::File(path) => tr!(
                "{line} Key file: {path}",
                line = line,
                path = path.display()
            ),
            KeyLocation::Hint(hint) => format!("{line} {hint}"),
        }
    } else {
        line.to_owned()
    }
}

/// The result the window shows and the sense or gloss chosen in it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Shown {
    lookup: Option<Lookup>,
    /// The chosen language and the one that gave the shown result, when
    /// the chosen one had no entry for the word.
    elsewhere: Option<(Language, Language)>,
    choice: Option<Choice>,
    definition: Option<(u64, Online)>,
    next_definition: u64,
    /// Counts the results shown, so the window knows a new one from the
    /// same one shown again.
    generation: u64,
    /// My language: a chosen definition is sent into it, and one already in
    /// it is not offered.
    my_language: Language,
    /// The reading language pressed: a word of my language is translated
    /// into it ([`Translating::target`]).
    pressed: Language,
    /// The spelling of English: a definition sent into English mine is
    /// spelled so.
    english: English,
}

impl Default for Shown {
    /// Nothing shown, with Russian as my language and US English.
    fn default() -> Self {
        Self {
            lookup: None,
            elsewhere: None,
            choice: None,
            definition: None,
            next_definition: 0,
            generation: 0,
            my_language: Language::Ru,
            pressed: Language::Ru,
            english: English::Us,
        }
    }
}

impl Shown {
    /// Makes `language` my language: a chosen definition is sent into it
    /// from now on. When it changes, the translation of the definition into
    /// the one before is forgotten, and a pending one is no longer awaited.
    pub fn set_my_language(&mut self, language: Language) {
        if self.my_language != language {
            self.definition = None;
        }
        self.my_language = language;
    }

    /// Makes `language` the reading language pressed. Nothing is forgotten:
    /// the shown result is rendered for it from now on.
    pub fn set_pressed(&mut self, language: Language) {
        self.pressed = language;
    }

    /// Whom the shown result is for: my language and the pressed one.
    pub fn translating(&self) -> Translating {
        Translating {
            my: self.my_language,
            pressed: self.pressed,
        }
    }

    /// Makes `english` the spelling of English: a chosen definition sent
    /// into English mine is spelled so from now on. When it changes while
    /// English is my language, the translation of the definition in the
    /// other spelling is forgotten, and a pending one is no longer awaited;
    /// with any other language mine nothing is forgotten.
    pub fn set_english(&mut self, english: English) {
        if self.english != english && self.my_language == Language::En {
            self.definition = None;
        }
        self.english = english;
    }

    /// Another result, or none, is shown: the sense or gloss chosen in the
    /// one before is forgotten.
    pub fn show(&mut self, lookup: Option<Lookup>) {
        self.lookup = lookup;
        self.generation = self.generation.wrapping_add(1);
        self.elsewhere = None;
        self.choice = None;
        self.definition = None;
    }

    /// As [`Shown::show`], for a result that the language `found` gave for
    /// a word read in `chosen`: when they differ, the chosen one had no
    /// entry for it, and an article says so.
    pub fn show_elsewhere(&mut self, lookup: Option<Lookup>, chosen: Language, found: Language) {
        self.show(lookup);
        self.elsewhere = (chosen != found).then_some((chosen, found));
    }

    /// The chosen language and the one that gave the shown result, when
    /// the chosen one had no entry for the word.
    pub fn elsewhere(&self) -> Option<(Language, Language)> {
        self.elsewhere
    }

    /// Makes `choice` the chosen one; the translation of the definition of
    /// another one is forgotten.
    fn select(&mut self, choice: Choice) {
        if self.choice != Some(choice) {
            self.definition = None;
        }
        self.choice = Some(choice);
    }

    /// Chooses the sense with this index and says whether it is chosen now:
    /// `false`, with nothing changed, unless the shown result is an article
    /// that has the sense. Choosing the chosen sense again is `true`.
    pub fn choose(&mut self, index: usize) -> bool {
        let senses = match &self.lookup {
            Some(Lookup::Article(article)) => &article.senses,
            // The senses of the definitions kind; the glosses are no senses.
            Some(Lookup::Grouped { grouped, .. }) => match &grouped.definitions {
                Some(senses) => senses,
                None => return false,
            },
            _ => return false,
        };
        if index >= senses.len() {
            return false;
        }
        self.select(Choice::Sense(index));
        true
    }

    /// Chooses the English gloss with this index, instead of any sense, and
    /// says whether it is chosen now: `false`, with nothing changed, unless
    /// the shown result is an article of a language beside English that has
    /// the gloss. Choosing the chosen gloss again is `true`.
    pub fn choose_gloss(&mut self, index: usize) -> bool {
        let Some(Lookup::Grouped { language, grouped }) = &self.lookup else {
            return false;
        };
        if *language == Language::En {
            return false;
        }
        if index >= grouped.english.as_ref().map_or(0, Vec::len) {
            return false;
        }
        self.select(Choice::Gloss(index));
        true
    }

    /// Visibility and sensitivity of the explicit definition action. It is
    /// not available for a definition already in my language: a text is not
    /// translated into its own language.
    pub fn definition_action(&self) -> (bool, bool) {
        let available = self
            .selected_definition()
            .is_some_and(|(_, language)| language != self.my_language);
        let enabled = available && matches!(self.definition(), None | Some(Online::Refused(_)));
        (available, enabled)
    }

    /// The definition of the chosen sense or the chosen English gloss, as
    /// the dictionary gives it, with the language it is in, or `None` when
    /// nothing is chosen or the text is blank. A sense of an English article
    /// is OEWN's, so English; a sense of another language's definitions is
    /// in that language; a gloss is English.
    fn selected_definition(&self) -> Option<(&str, Language)> {
        let (text, language) = match (self.lookup.as_ref()?, self.choice?) {
            (Lookup::Article(article), Choice::Sense(index)) => {
                (&article.senses.get(index)?.definition, Language::En)
            }
            (Lookup::Grouped { language, grouped }, Choice::Sense(index)) => (
                &grouped.definitions.as_ref()?.get(index)?.definition,
                *language,
            ),
            (Lookup::Grouped { grouped, .. }, Choice::Gloss(index)) => {
                (grouped.english.as_ref()?.get(index)?, Language::En)
            }
            _ => return None,
        };
        (!text.trim().is_empty()).then_some((text.as_str(), language))
    }

    /// The request for the definition of the chosen sense or gloss, with
    /// the number its answer must carry, when the definition action is
    /// enabled; the definition is then pending. The text is the
    /// dictionary's, unchanged, and is sent without context, from the
    /// language it is in: English for OEWN and for a gloss, the article's
    /// language for its own definitions, into my language. Only the
    /// definition action calls this.
    pub fn request_definition(&mut self) -> Option<(u64, Request)> {
        if !self.definition_action().1 {
            return None;
        }
        let (text, source) = self.selected_definition()?;
        let request = Request {
            text: text.to_owned(),
            context: None,
            source,
            target: self.my_language,
            english: self.english,
        };
        self.next_definition += 1;
        let number = self.next_definition;
        self.definition = Some((number, Online::Pending));
        Some((number, request))
    }

    /// Keeps `online` as the translation of the definition when the request
    /// with `number` is the one still pending, and says whether it was kept.
    /// The answer of a request that was replaced, by another sense or gloss,
    /// another result or a retry, is not.
    pub fn answer_definition(&mut self, number: u64, online: Online) -> bool {
        if !matches!(self.definition, Some((current, Online::Pending)) if current == number) {
            return false;
        }
        self.definition = Some((number, online));
        true
    }

    /// Where the translation of the definition of the chosen sense or gloss
    /// stands; `None` until it is asked for.
    pub fn definition(&self) -> Option<&Online> {
        self.definition.as_ref().map(|(_, online)| online)
    }

    /// A number that changes each time another result, or none, is shown,
    /// and not when a sense or gloss is chosen in it.
    pub fn generation(&self) -> u64 {
        self.generation
    }

    /// The shown result.
    pub fn lookup(&self) -> Option<&Lookup> {
        self.lookup.as_ref()
    }

    /// The index of the chosen sense.
    #[cfg(test)]
    pub fn sense(&self) -> Option<usize> {
        match self.choice? {
            Choice::Sense(index) => Some(index),
            Choice::Gloss(_) => None,
        }
    }

    /// The index of the chosen English gloss.
    #[cfg(test)]
    pub fn gloss(&self) -> Option<usize> {
        match self.choice? {
            Choice::Gloss(index) => Some(index),
            Choice::Sense(_) => None,
        }
    }

    /// What is chosen in the shown result.
    pub fn choice(&self) -> Option<Choice> {
        self.choice
    }
}

/// Why the portal did not change startup, as a clause.
pub fn failure_reason(failure: &StartupFailure) -> String {
    match failure {
        StartupFailure::Refused => tr!("the Background portal refused").to_owned(),
        StartupFailure::Unavailable => tr!("the Background portal is not available").to_owned(),
        StartupFailure::NoAnswer => tr!("the Background portal did not answer in time").to_owned(),
        StartupFailure::Failed(text) => text.clone(),
    }
}

#[cfg(test)]
mod tests {
    use super::KeyLocation;
    use addict_core::{
        dictionary::{Article, Dictionary, Sample, Sense},
        input::{Source, WindowState},
        sentence::words,
        translation::{English, Refusal, Request, Source as Language, reading_languages},
    };

    use super::{
        AnalysisGroup, AnalysisLine, Binding, CAPTURE_LABEL, CHOOSE_SENSE, ENGLISH_LABEL,
        EXPLANATION_MARK, FIELD_PLACEHOLDER, Listed, Lookup, NO_DEFINITIONS, NO_GLOSS, NO_SYNONYMS,
        NO_WORD_SYNONYMS, ONLINE_LONE_LABEL, ONLINE_PENDING, ONLINE_SENTENCE_LABEL, ONLINE_SOURCE,
        ONLINE_TOO_LONG, ONLINE_UNAVAILABLE, ONLINE_WORD_LABEL, Online, OnlineState, OnlineTexts,
        PENDING, ResultTexts, SYNONYMS_LABEL, Shown, SynonymTexts, Translating, UNFINISHED, Whole,
        binding_texts, indexes_text, online_rows, result_texts, sentence_markup, texts,
    };
    use addict_core::failure::{
        Ended, capture::CaptureFailure, recognize::OcrFailure, selection::SelectionFailure,
    };

    use super::{Held, NOTHING_SELECTED_TEXT, too_long_text};

    /// The label of the Russian translations, as 0.3.0 shows it.
    const RUSSIAN_LABEL: &str = "Russian, for the word as a whole:";

    /// The line of an article without Russian translations, as 0.3.0
    /// shows it.
    const NO_TRANSLATION: &str = "The dictionary has no Russian translation of this word.";
    use crate::dictionaries::{
        Indexes, State,
        tests::{FREEDICT, OEWN},
    };
    use addict_dictionary::lookup::{Grouped, VerbForm};
    use std::borrow::Cow;

    fn definition_shown() -> Shown {
        let mut shown = Shown::default();
        shown.show(Some(Lookup::Article(Article {
            sense_metadata: Vec::new(),
            entries: Vec::new(),
            senses: vec![
                Sense {
                    part_of_speech: None,
                    entries: Vec::new(),
                    definition: "  land <near> & water  ".to_owned(),
                    synonyms: vec!["shore".to_owned()],
                },
                Sense {
                    part_of_speech: None,
                    entries: Vec::new(),
                    definition: "financial institution".to_owned(),
                    synonyms: vec![],
                },
                Sense {
                    part_of_speech: None,
                    entries: Vec::new(),
                    definition: " \n\t ".to_owned(),
                    synonyms: vec![],
                },
            ],
            translations: vec!["берег".to_owned()],
        })));
        shown
    }

    #[test]
    fn definition_action_requires_a_selected_nonblank_definition() {
        let mut shown = Shown::default();
        assert_eq!(shown.definition_action(), (false, false));
        assert!(shown.request_definition().is_none());
        shown = definition_shown();
        assert_eq!(shown.definition_action(), (false, false));
        assert!(!shown.choose(99));
        assert!(shown.choose(2));
        assert_eq!(shown.definition_action(), (false, false));
        assert!(shown.request_definition().is_none());
        assert!(shown.choose(0));
        assert_eq!(shown.definition_action(), (true, true));
        let (number, request) = shown.request_definition().expect("explicit action");
        assert_eq!(request.text, "  land <near> & water  ");
        assert_eq!(request.context, None);
        assert_eq!(shown.definition_action(), (true, false));
        assert!(shown.request_definition().is_none());
        shown.choose(0);
        assert_eq!(shown.definition(), Some(&Online::Pending));
        assert!(shown.answer_definition(number, translated("берег")));
        assert!(shown.request_definition().is_none());
        shown.choose(0);
        assert_eq!(shown.definition(), Some(&translated("берег")));
    }

    #[test]
    fn selection_round_trips_retries_and_article_replacement_reject_old_answers() {
        let mut shown = definition_shown();
        shown.choose(0);
        let (old, _) = shown.request_definition().expect("first");
        shown.choose(1);
        assert_eq!(shown.definition(), None);
        shown.choose(0);
        let (new, _) = shown.request_definition().expect("round trip");
        assert_ne!(new, old);
        assert!(!shown.answer_definition(old, translated("stale")));
        assert!(shown.answer_definition(new, Online::Refused(Refusal::Network)));
        assert_eq!(shown.definition_action(), (true, true));
        let (retry, _) = shown.request_definition().expect("retry");
        assert_ne!(retry, new);
        assert!(!shown.answer_definition(new, translated("stale retry")));
        assert!(shown.answer_definition(retry, translated("fresh")));
        let article = shown.lookup().cloned();
        shown.show(article);
        assert_eq!(shown.definition(), None);
        shown.choose(0);
        let (replacement, _) = shown.request_definition().expect("new article");
        assert!(!shown.answer_definition(retry, translated("stale article")));
        shown.show(None);
        assert!(!shown.answer_definition(replacement, translated("cleared")));
        assert_eq!(shown.definition_action(), (false, false));
    }

    #[test]
    fn definition_outcomes_stand_under_the_definition_before_synonyms_and_translations() {
        let mut shown = definition_shown();
        shown.choose(0);
        let path = std::path::Path::new("/key/<file>&");
        for online in [
            Online::Pending,
            translated("<b>русский</b> &"),
            Online::Refused(Refusal::Key),
            Online::Refused(Refusal::UnreadableKey),
            Online::Refused(Refusal::UnsafeKey),
            Online::Refused(Refusal::RejectedKey),
            Online::Refused(Refusal::Network),
            Online::Refused(Refusal::Quota),
            Online::Refused(Refusal::UnsupportedLanguage),
            Online::Refused(Refusal::TimedOut),
            Online::Refused(Refusal::Other),
        ] {
            let texts = result_texts(
                shown.lookup().expect("article"),
                shown.sense(),
                Some(&online),
                Some(path),
            );
            // Shown as written: the translation and the path are text.
            assert_eq!(
                read(&texts),
                [
                    EXPLANATION_MARK.tr().to_owned(),
                    "  land <near> & water  ".to_owned(),
                    super::definition_label(Language::Ru).to_owned(),
                    super::online_line(&online, KeyLocation::File(path), Language::Ru).into_owned(),
                    format!("{SYNONYMS_LABEL} shore"),
                    String::new(),
                    format!("{RUSSIAN_LABEL} берег"),
                ]
            );
        }
        let dictionary_only = details(shown.lookup().expect("article"), shown.sense());
        assert!(!dictionary_only.contains(&super::definition_label(Language::Ru).to_owned()));
        // A blank definition is never sent, so it has no block.
        shown.choose(2);
        let texts = result_texts(
            shown.lookup().expect("article"),
            shown.sense(),
            Some(&Online::Pending),
            None,
        );
        assert!(!read(&texts).contains(&super::definition_label(Language::Ru).to_owned()));
    }

    pub(super) const NO_KEY_LOCATION: KeyLocation<'_> = KeyLocation::Hint("Locate the key.");

    const SENTENCE: &str = "I sat on the bank.";

    fn translated(text: &str) -> Online {
        Online::Translated(text.to_owned())
    }

    /// The labels and lines of the rows of `texts`, with no key file.
    fn online(texts: &OnlineTexts<'_>) -> Vec<(String, String, OnlineState, bool)> {
        online_rows(texts, NO_KEY_LOCATION, Language::Ru)
            .into_iter()
            .map(|row| {
                (
                    row.label.into_owned(),
                    row.line.into_owned(),
                    row.state,
                    row.word,
                )
            })
            .collect()
    }

    #[test]
    fn without_an_online_text_there_is_no_row() {
        assert!(online_rows(&OnlineTexts::default(), NO_KEY_LOCATION, Language::Ru).is_empty());
    }

    #[test]
    fn the_word_and_its_sentence_stand_beside_their_own_labels() {
        let word = translated("берег");
        let sentence = Whole::Asked(translated("Я сидел на берегу реки."));
        assert_eq!(
            online(&OnlineTexts {
                word: Some(&word),
                sentence: Some(&sentence),
                lone: None,
            }),
            [
                (
                    ONLINE_WORD_LABEL.tr().to_owned(),
                    "берег".to_owned(),
                    OnlineState::Translated,
                    true
                ),
                (
                    ONLINE_SENTENCE_LABEL.tr().to_owned(),
                    "Я сидел на берегу реки.".to_owned(),
                    OnlineState::Translated,
                    false
                ),
            ]
        );
    }

    #[test]
    fn a_word_without_a_sentence_has_its_own_label_and_no_sentence_row() {
        let lone = translated("банк");
        assert_eq!(
            online(&OnlineTexts {
                word: None,
                sentence: None,
                lone: Some(&lone),
            }),
            [(
                ONLINE_LONE_LABEL.tr().to_owned(),
                "банк".to_owned(),
                OnlineState::Translated,
                true
            )]
        );
    }

    #[test]
    fn the_sentence_stays_alone_when_the_word_has_no_online_text() {
        let sentence = Whole::Asked(translated("Я сидел."));
        assert_eq!(
            online(&OnlineTexts {
                word: None,
                sentence: Some(&sentence),
                lone: None,
            }),
            [(
                ONLINE_SENTENCE_LABEL.tr().to_owned(),
                "Я сидел.".to_owned(),
                OnlineState::Translated,
                false
            )]
        );
    }

    #[test]
    fn the_online_labels_say_what_each_text_is() {
        assert_eq!(ONLINE_WORD_LABEL.tr(), "In this sentence");
        assert_eq!(ONLINE_LONE_LABEL.tr(), "Without a sentence");
        assert_eq!(ONLINE_SENTENCE_LABEL.tr(), "Whole sentence");
        assert_eq!(ONLINE_SOURCE.tr(), "Online · DeepL");
        // Told apart from the dictionary texts too.
        for label in [
            ONLINE_WORD_LABEL.tr(),
            ONLINE_LONE_LABEL.tr(),
            ONLINE_SENTENCE_LABEL.tr(),
        ] {
            assert_ne!(label, RUSSIAN_LABEL);
            assert_ne!(label, EXPLANATION_MARK.tr());
            assert_eq!(label.lines().count(), 1);
        }
    }

    #[test]
    fn an_online_translation_is_kept_as_it_came() {
        // The window shows it as text: nothing is escaped or parsed.
        let hostile = translated("<b>берег</b> & банк");
        let whole = Whole::Asked(hostile.clone());
        for row in online_rows(
            &OnlineTexts {
                word: Some(&hostile),
                sentence: Some(&whole),
                lone: None,
            },
            NO_KEY_LOCATION,
            Language::Ru,
        ) {
            assert_eq!(row.line, "<b>берег</b> & банк");
        }
    }

    #[test]
    fn a_pending_online_request_has_its_own_line_beside_its_label() {
        let pending = Whole::Asked(Online::Pending);
        assert_eq!(
            online(&OnlineTexts {
                word: Some(&Online::Pending),
                sentence: Some(&pending),
                lone: None,
            }),
            [
                (
                    ONLINE_WORD_LABEL.tr().to_owned(),
                    ONLINE_PENDING.tr().to_owned(),
                    OnlineState::Pending,
                    true
                ),
                (
                    ONLINE_SENTENCE_LABEL.tr().to_owned(),
                    ONLINE_PENDING.tr().to_owned(),
                    OnlineState::Pending,
                    false
                ),
            ]
        );
        assert_eq!(
            online(&OnlineTexts {
                word: None,
                sentence: None,
                lone: Some(&Online::Pending),
            }),
            [(
                ONLINE_LONE_LABEL.tr().to_owned(),
                ONLINE_PENDING.tr().to_owned(),
                OnlineState::Pending,
                true
            )]
        );
        assert_ne!(ONLINE_PENDING.tr(), PENDING.tr());
        assert_ne!(ONLINE_PENDING.tr(), ONLINE_UNAVAILABLE.tr());
    }

    #[test]
    fn every_refusal_has_its_line_beside_its_label() {
        assert_eq!(
            ONLINE_UNAVAILABLE.tr(),
            "Online translation is not available."
        );
        for refusal in [
            Refusal::Key,
            Refusal::UnreadableKey,
            Refusal::UnsafeKey,
            Refusal::Network,
            Refusal::UnsupportedLanguage,
            Refusal::RejectedKey,
            Refusal::Quota,
            Refusal::TimedOut,
            Refusal::Other,
        ] {
            let line = super::refusal_text(refusal, NO_KEY_LOCATION, Language::Ru);
            let refused = Online::Refused(refusal);
            let whole = Whole::Asked(refused.clone());
            assert_eq!(
                online(&OnlineTexts {
                    word: Some(&refused),
                    sentence: Some(&whole),
                    lone: None,
                }),
                [
                    (
                        ONLINE_WORD_LABEL.tr().to_owned(),
                        line.clone(),
                        OnlineState::Failed,
                        true
                    ),
                    (
                        ONLINE_SENTENCE_LABEL.tr().to_owned(),
                        line.clone(),
                        OnlineState::Failed,
                        false
                    ),
                ],
                "{refusal:?}"
            );
            assert_eq!(
                online(&OnlineTexts {
                    word: None,
                    sentence: None,
                    lone: Some(&refused),
                }),
                [(
                    ONLINE_LONE_LABEL.tr().to_owned(),
                    line.clone(),
                    OnlineState::Failed,
                    true
                )],
                "{refusal:?}"
            );
        }
    }

    #[test]
    fn a_text_that_is_too_long_says_so_beside_the_label_of_the_sentence() {
        assert_eq!(
            ONLINE_TOO_LONG.tr(),
            "The sentence is too long to translate."
        );
        assert_ne!(ONLINE_TOO_LONG.tr(), ONLINE_UNAVAILABLE.tr());
        let word = translated("берег");
        assert_eq!(
            online(&OnlineTexts {
                word: Some(&word),
                sentence: Some(&Whole::TooLong),
                lone: None,
            }),
            [
                (
                    ONLINE_WORD_LABEL.tr().to_owned(),
                    "берег".to_owned(),
                    OnlineState::Translated,
                    true
                ),
                (
                    ONLINE_SENTENCE_LABEL.tr().to_owned(),
                    ONLINE_TOO_LONG.tr().to_owned(),
                    OnlineState::Failed,
                    false
                ),
            ]
        );
    }

    #[test]
    fn the_non_key_online_lines_are_one_line_each_and_name_no_path() {
        for line in [
            ONLINE_PENDING.tr(),
            ONLINE_UNAVAILABLE.tr(),
            ONLINE_TOO_LONG.tr(),
        ] {
            assert_eq!(line.lines().count(), 1, "{line}");
            assert!(!line.contains('/'), "{line}");
            assert!(!line.contains("deepl"), "{line}");
        }
        let refused = Online::Refused(Refusal::Other);
        let shown = online(&OnlineTexts {
            word: Some(&refused),
            sentence: None,
            lone: None,
        });
        assert_eq!(shown.len(), 1);
        assert_eq!(shown[0].1.lines().count(), 1, "{shown:?}");
        assert!(!shown[0].1.contains("deepl"), "{shown:?}");
    }

    #[test]
    fn the_capture_texts_are_one_line_each_and_name_no_cause() {
        assert_eq!(CAPTURE_LABEL.tr(), "Capture");
        let empty = failure_text(&FailureCase::Ocr(OcrFailure::Empty), Language::En);
        assert_eq!(empty, "No text was recognized.");
        for text in [CAPTURE_LABEL.tr(), &empty] {
            assert_eq!(text.lines().count(), 1, "{text}");
        }
        // The status of a capture being read is the waiting one, from OCR.
        let waiting = texts(
            WindowState::Waiting {
                source: Source::Ocr,
            },
            Source::Manual,
        );
        assert_eq!(waiting.source, "screen capture (OCR)");
        assert_ne!(waiting.status, empty);
    }

    /// Test cases that exercise both source-message families together.
    #[derive(Debug, PartialEq, Eq)]
    enum FailureCase {
        Capture(CaptureFailure),
        CaptureTimedOut,
        Ocr(OcrFailure),
        RecognitionDeadline,
        Unfinished,
    }

    fn ocr_package(language: Language) -> &'static str {
        match language {
            Language::En => "tesseract-langpack-eng",
            Language::Es => "tesseract-langpack-spa",
            Language::Ca => "tesseract-langpack-cat",
            Language::Ru => "tesseract-langpack-rus",
        }
    }

    fn install_tesseract(language: Language) -> String {
        format!("sudo dnf install tesseract {}", ocr_package(language))
    }

    fn install_language(language: Language) -> String {
        format!("sudo dnf install {}", ocr_package(language))
    }

    fn command_in(line: &str) -> Option<String> {
        reading_languages(Language::Ru)
            .into_iter()
            .map(install_tesseract)
            .chain(
                reading_languages(Language::Ru)
                    .into_iter()
                    .map(install_language),
            )
            .find(|command| line.contains(command.as_str()))
    }

    fn failure_text(failure: &FailureCase, language: Language) -> std::borrow::Cow<'static, str> {
        match failure {
            FailureCase::Capture(failure) => {
                super::capture_failure_text(&Ended::Shell(failure.clone()))
            }
            FailureCase::CaptureTimedOut => super::capture_failure_text(&Ended::DeadlinePassed),
            FailureCase::Ocr(failure) => {
                let hint = match failure {
                    OcrFailure::EngineMissing => Some(install_tesseract(language)),
                    OcrFailure::LanguageMissing => Some(install_language(language)),
                    _ => None,
                };
                super::recognize_failure_text(
                    &Ended::Shell(failure.clone()),
                    language,
                    hint.as_deref(),
                )
            }
            FailureCase::RecognitionDeadline => {
                super::recognize_failure_text(&Ended::DeadlinePassed, language, None)
            }
            FailureCase::Unfinished => super::capture_failure_text(&Ended::Unfinished),
        }
    }

    /// Every failure of a capture, each once.
    fn every_failure() -> Vec<FailureCase> {
        vec![
            FailureCase::Capture(CaptureFailure::Cancelled),
            FailureCase::Capture(CaptureFailure::Ended),
            FailureCase::Capture(CaptureFailure::Unavailable),
            FailureCase::Capture(CaptureFailure::Failed("no portal answer".to_owned())),
            FailureCase::Capture(CaptureFailure::NoImage),
            FailureCase::CaptureTimedOut,
            FailureCase::Ocr(OcrFailure::NoImage),
            FailureCase::Ocr(OcrFailure::EngineMissing),
            FailureCase::Ocr(OcrFailure::LanguageMissing),
            FailureCase::Ocr(OcrFailure::Failed(
                "tesseract exit status 1: bad".to_owned(),
            )),
            FailureCase::Ocr(OcrFailure::Empty),
            FailureCase::RecognitionDeadline,
            FailureCase::Unfinished,
        ]
    }

    #[test]
    fn the_capture_lines_are_as_agreed() {
        let lines: Vec<String> = every_failure()
            .iter()
            .map(|failure| failure_text(failure, Language::En).into_owned())
            .collect();
        assert_eq!(
            lines,
            [
                "The capture was cancelled. Press Capture to try again.",
                "No snapshot was taken. Press Capture to try again.",
                "Screen capture is not available here. Press Capture to try again.",
                "The screen capture failed: no portal answer. Press Capture to try again.",
                "The snapshot file was not found. Press Capture to try again.",
                "No area was chosen in time. Press Capture to try again.",
                "The snapshot file was not found. Press Capture to try again.",
                "Tesseract is not installed. Install it with: sudo dnf install tesseract tesseract-langpack-eng",
                "English OCR data is not installed. Install it with: sudo dnf install tesseract-langpack-eng",
                "Text recognition failed: tesseract exit status 1: bad",
                "No text was recognized.",
                "Text recognition took too long.",
                "The capture did not finish. Press Capture to try again.",
            ]
        );
    }

    #[test]
    fn only_a_capture_without_a_snapshot_names_the_retry() {
        for failure in every_failure() {
            let left_no_snapshot = !matches!(
                failure,
                FailureCase::Ocr(
                    OcrFailure::EngineMissing
                        | OcrFailure::LanguageMissing
                        | OcrFailure::Failed(_)
                        | OcrFailure::Empty
                )
            ) && failure != FailureCase::RecognitionDeadline;
            let text = failure_text(&failure, Language::En);
            assert_eq!(
                text.ends_with(super::CAPTURE_RETRY.tr()),
                left_no_snapshot,
                "{text}"
            );
        }
    }

    #[test]
    fn every_capture_failure_has_a_line_of_its_own() {
        let failures = every_failure();
        for (i, a) in failures.iter().enumerate() {
            for b in &failures[i + 1..] {
                // The missing snapshot file is one line, whoever found it.
                let same_file = matches!(
                    (a, b),
                    (
                        FailureCase::Capture(CaptureFailure::NoImage),
                        FailureCase::Ocr(OcrFailure::NoImage)
                    )
                );
                if !same_file {
                    assert_ne!(
                        failure_text(a, Language::En),
                        failure_text(b, Language::En),
                        "{a:?} and {b:?}"
                    );
                }
            }
        }
        for failure in &failures {
            let text = failure_text(failure, Language::En);
            assert_eq!(text.lines().count(), 1, "{text}");
            assert!(!text.is_empty());
        }
    }

    #[test]
    fn code_2_claims_no_cause() {
        let ended =
            failure_text(&FailureCase::Capture(CaptureFailure::Ended), Language::En).to_lowercase();
        assert!(!ended.contains("cancel"), "{ended}");
        assert!(!ended.contains("esc"), "{ended}");
    }

    #[test]
    fn the_install_commands_stand_only_in_their_lines() {
        for language in reading_languages(Language::Ru) {
            for failure in every_failure() {
                let text = failure_text(&failure, language);
                assert_eq!(
                    text.contains(&install_tesseract(language)),
                    failure == FailureCase::Ocr(OcrFailure::EngineMissing),
                    "{text}"
                );
                assert_eq!(
                    text.contains(&install_language(language)),
                    failure == FailureCase::Ocr(OcrFailure::LanguageMissing),
                    "{text}"
                );
            }
        }
    }

    #[test]
    fn missing_ocr_data_names_the_package_of_the_language() {
        let missing = FailureCase::Ocr(OcrFailure::LanguageMissing);
        assert_eq!(
            failure_text(&missing, Language::Es),
            "Spanish OCR data is not installed. Install it with: sudo dnf install tesseract-langpack-spa"
        );
        assert_eq!(
            failure_text(&missing, Language::Ca),
            "Catalan OCR data is not installed. Install it with: sudo dnf install tesseract-langpack-cat"
        );
        assert_eq!(
            failure_text(&FailureCase::Ocr(OcrFailure::EngineMissing), Language::Ca),
            "Tesseract is not installed. Install it with: sudo dnf install tesseract tesseract-langpack-cat"
        );
        // Every other line is the same in every language.
        for failure in every_failure() {
            if !matches!(
                failure,
                FailureCase::Ocr(OcrFailure::EngineMissing | OcrFailure::LanguageMissing)
            ) {
                for language in reading_languages(Language::Ru) {
                    assert_eq!(
                        failure_text(&failure, language),
                        failure_text(&failure, Language::En)
                    );
                }
            }
        }
    }

    #[test]
    fn a_line_naming_an_install_gives_exactly_that_command() {
        for language in reading_languages(Language::Ru) {
            for failure in every_failure() {
                let text = failure_text(&failure, language);
                let expected = match failure {
                    FailureCase::Ocr(OcrFailure::EngineMissing) => {
                        Some(install_tesseract(language))
                    }
                    FailureCase::Ocr(OcrFailure::LanguageMissing) => {
                        Some(install_language(language))
                    }
                    _ => None,
                };
                assert_eq!(command_in(&text), expected, "{text}");
            }
        }
        assert_eq!(
            command_in(&failure_text(
                &FailureCase::Ocr(OcrFailure::LanguageMissing),
                Language::Ca
            ))
            .as_deref(),
            Some("sudo dnf install tesseract-langpack-cat")
        );
        assert_eq!(
            command_in(&failure_text(
                &FailureCase::Ocr(OcrFailure::EngineMissing),
                Language::En
            ))
            .as_deref(),
            Some("sudo dnf install tesseract tesseract-langpack-eng")
        );
    }

    #[test]
    fn a_too_long_line_gives_no_command() {
        assert_eq!(
            command_in(&too_long_text(Held::Selection, 1234, 1000)),
            None
        );
        assert_eq!(
            command_in(&too_long_text(Held::Clipboard, 54828, 1000)),
            None
        );
        assert_eq!(command_in(""), None);
    }

    #[test]
    fn the_nothing_selected_line_is_one_line_with_the_manual_path_and_no_command() {
        assert_eq!(
            NOTHING_SELECTED_TEXT.tr(),
            "Nothing is selected or copied. Type or paste the sentence."
        );
        assert_eq!(NOTHING_SELECTED_TEXT.tr().lines().count(), 1);
        assert!(
            NOTHING_SELECTED_TEXT
                .tr()
                .ends_with(" Type or paste the sentence.")
        );
        assert_eq!(command_in(NOTHING_SELECTED_TEXT.tr()), None);
    }

    #[test]
    fn the_empty_field_asks_for_a_word_or_a_sentence() {
        let asked = FIELD_PLACEHOLDER.tr().to_lowercase();
        assert!(asked.contains("word"), "{asked}");
        assert!(asked.contains("sentence"), "{asked}");
        assert_eq!(asked.lines().count(), 1);
    }

    #[test]
    fn a_word_with_an_apostrophe_is_one_link() {
        let sentence = "I don\u{2019}t know.";
        assert_eq!(
            sentence_markup(sentence, &words(sentence), Some(1)),
            "<a href=\"0\">I</a> <a href=\"1\"><b>don\u{2019}t</b></a> \
             <a href=\"2\">know</a>."
        );
    }

    #[test]
    fn a_lone_word_is_shown_chosen_with_what_stands_around_it() {
        let text = " Bank. ";
        assert_eq!(
            sentence_markup(text, &words(text), Some(0)),
            " <a href=\"0\"><b>Bank</b></a>. "
        );
    }

    #[test]
    fn every_word_of_the_sentence_is_a_link_to_its_index() {
        assert_eq!(
            sentence_markup(SENTENCE, &words(SENTENCE), None),
            "<a href=\"0\">I</a> <a href=\"1\">sat</a> <a href=\"2\">on</a> \
             <a href=\"3\">the</a> <a href=\"4\">bank</a>."
        );
    }

    #[test]
    fn only_the_selected_word_is_bold() {
        let ranges = words(SENTENCE);
        for selected in 0..ranges.len() {
            let markup = sentence_markup(SENTENCE, &ranges, Some(selected));
            assert_eq!(markup.matches("<b>").count(), 1, "{markup}");
            let word = &SENTENCE[ranges[selected].clone()];
            assert!(
                markup.contains(&format!("<a href=\"{selected}\"><b>{word}</b></a>")),
                "{markup}"
            );
        }
        // An index that names no word marks nothing.
        let markup = sentence_markup(SENTENCE, &ranges, Some(ranges.len()));
        assert_eq!(markup, sentence_markup(SENTENCE, &ranges, None));
    }

    #[test]
    fn the_markup_escapes_what_would_open_markup() {
        let sentence = "a<b & c>d \"e\"";
        assert_eq!(
            sentence_markup(sentence, &words(sentence), Some(1)),
            "<a href=\"0\">a</a>&lt;<a href=\"1\"><b>b</b></a> &amp; \
             <a href=\"2\">c</a>&gt;<a href=\"3\">d</a> \"<a href=\"4\">e</a>\""
        );
        // Without words too: the text alone is escaped.
        assert_eq!(sentence_markup("<&>", &[], None), "&lt;&amp;&gt;");
        assert_eq!(sentence_markup("&amp;", &[], None), "&amp;amp;");
    }

    #[test]
    fn the_markup_keeps_the_text_between_the_words() {
        for sentence in ["", "  ", "…", " (Café) — über!\t", "Я сидел на берегу."]
        {
            let markup = sentence_markup(sentence, &words(sentence), None);
            let mut plain = String::new();
            let mut inside = false;
            for character in markup.chars() {
                match character {
                    '<' => inside = true,
                    '>' => inside = false,
                    other if !inside => plain.push(other),
                    _ => {}
                }
            }
            assert_eq!(plain, sentence, "{markup}");
        }
    }

    #[test]
    fn a_range_that_does_not_fit_the_text_makes_no_link() {
        // Past the end, inside a character, and out of order.
        let cases: [&[(usize, usize)]; 3] = [&[(2, 9)], &[(1, 2)], &[(2, 3), (0, 1)]];
        for bounds in cases {
            let ranges: Vec<_> = bounds.iter().map(|&(start, end)| start..end).collect();
            let markup = sentence_markup("né", &ranges, None);
            assert!(markup.matches("<a ").count() <= 1, "{ranges:?}: {markup}");
            assert!(
                markup.ends_with('é') || markup.ends_with("</a>"),
                "{markup}"
            );
        }
    }

    fn article() -> Article {
        Article {
            sense_metadata: Vec::new(),
            entries: Vec::new(),
            senses: vec![
                Sense {
                    part_of_speech: None,
                    entries: Vec::new(),
                    definition: "first".to_owned(),
                    synonyms: vec!["one".to_owned(), "uno".to_owned()],
                },
                Sense {
                    part_of_speech: None,
                    entries: Vec::new(),
                    definition: "second".to_owned(),
                    synonyms: Vec::new(),
                },
            ],
            translations: vec!["раз".to_owned(), "два".to_owned()],
        }
    }

    /// One lookup of each kind. No wildcard arm: a new variant does not
    /// compile here until it is listed.
    fn every_lookup() -> Vec<Lookup> {
        let all = vec![
            Lookup::Pending,
            Lookup::Article(article()),
            Lookup::NoEntry {
                word: "sat".to_owned(),
            },
            Lookup::NoDictionary(Language::Es),
            Lookup::NotImported {
                word: "sat".to_owned(),
            },
            Lookup::Unreadable(OEWN),
            Lookup::Unfinished,
            Lookup::NoRussianDictionary(Language::Ca),
        ];
        for lookup in &all {
            match lookup {
                Lookup::Pending
                | Lookup::Article(_)
                | Lookup::Grouped { .. }
                | Lookup::FromRussian { .. }
                | Lookup::NoEntry { .. }
                | Lookup::NoDictionary(_)
                | Lookup::NotImported { .. }
                | Lookup::NoRussianDictionary(_)
                | Lookup::Unreadable(_)
                | Lookup::Unfinished => {}
            }
        }
        all
    }

    /// `listed` as one line: its label and the items after it, separated by
    /// commas, or the line of an empty list.
    fn listed_line(listed: &Listed<'_>) -> String {
        match listed {
            Listed::Items { label, items } => format!("{label} {}", items.join(", ")),
            Listed::Missing(line) => (*line).to_owned(),
        }
    }

    /// The parts of a result as the lines they read in, top to bottom: the
    /// line of a result that is not an article; otherwise the hint, or the
    /// chosen sense with its mark, its definition, the block of its online
    /// translation and its synonyms; then an empty line and the
    /// translations.
    fn read(texts: &ResultTexts<'_>) -> Vec<String> {
        if let Some(line) = &texts.line {
            return vec![line.to_string()];
        }
        let mut lines = Vec::new();
        lines.extend(texts.hint.map(str::to_owned));
        for sense in &texts.senses {
            if let Some(explained) = &sense.explained {
                lines.push(explained.mark.to_owned());
                lines.push(sense.definition.to_owned());
                if let Some(block) = &explained.definition {
                    lines.push(block.label.to_owned());
                    lines.push(block.line.to_string());
                }
                lines.push(listed_line(&explained.synonyms));
            }
        }
        lines.push(String::new());
        lines.extend(texts.translations.as_ref().map(listed_line));
        lines
    }

    /// The lines of `lookup` with the sense `chosen` in it.
    fn details(lookup: &Lookup, chosen: Option<usize>) -> Vec<String> {
        read(&result_texts(lookup, chosen, None, None))
    }

    /// The rows of the list: the number, the definition and whether the row
    /// is the chosen one.
    fn rows(lookup: &Lookup, chosen: Option<usize>) -> Vec<(usize, String, bool)> {
        result_texts(lookup, chosen, None, None)
            .senses
            .iter()
            .map(|sense| {
                (
                    sense.number,
                    sense.definition.to_owned(),
                    sense.explained.is_some(),
                )
            })
            .collect()
    }

    #[test]
    fn every_result_has_its_own_text() {
        let texts: Vec<_> = every_lookup()
            .iter()
            .map(|lookup| details(lookup, None).join("\n"))
            .collect();
        for (index, text) in texts.iter().enumerate() {
            assert!(!text.trim().is_empty());
            assert!(!texts[..index].contains(text), "{text}");
        }
    }

    #[test]
    fn every_result_but_an_article_is_one_line_and_has_no_list() {
        for lookup in every_lookup() {
            let article = matches!(lookup, Lookup::Article(_));
            for chosen in [None, Some(0), Some(7)] {
                assert_eq!(details(&lookup, chosen).len() == 1, !article, "{lookup:?}");
                assert_eq!(rows(&lookup, chosen).is_empty(), !article, "{lookup:?}");
            }
        }
    }

    #[test]
    fn a_russian_word_shows_its_translations_alone_under_the_language() {
        for (language, label) in [
            (Language::En, "English, for the word as a whole:"),
            (Language::Es, "Spanish, for the word as a whole:"),
            (Language::Ca, "Catalan, for the word as a whole:"),
        ] {
            let lookup = Lookup::FromRussian {
                language,
                translations: vec!["perro".to_owned(), "cachorro".to_owned()],
            };
            let texts = result_texts(&lookup, None, None, None);
            assert_eq!(texts.line, None);
            assert_eq!(texts.hint, None);
            assert!(texts.senses.is_empty());
            assert_eq!(texts.word_synonyms, None);
            assert_eq!(texts.glosses, None);
            assert_eq!(texts.gloss, None);
            assert_eq!(
                details(&lookup, None),
                ["", &format!("{label} perro, cachorro")]
            );
            // No sense to choose, and no line about another language.
            let mut shown = Shown::default();
            shown.show_elsewhere(Some(lookup.clone()), language, language);
            assert!(!shown.choose(0));
            assert_eq!(shown_texts(&shown), texts);
        }
        for (language, name) in [
            (Language::Ca, "Catalan"),
            (Language::Es, "Spanish"),
            (Language::En, "English"),
        ] {
            assert_eq!(
                details(&Lookup::NoRussianDictionary(language), None),
                [format!(
                    "No Russian-{name} dictionary is imported. Use Settings → Download dictionaries, \
                     or import a downloaded dictionary file through Settings → Import file…"
                )]
            );
        }
    }

    #[test]
    fn the_pending_and_unfinished_lines_keep_their_wording() {
        assert_eq!(details(&Lookup::Pending, None), ["Looking up…"]);
        assert_eq!(
            details(&Lookup::Unfinished, None),
            ["The lookup did not finish."]
        );
        assert_eq!(PENDING.tr(), "Looking up…");
        assert_eq!(UNFINISHED.tr(), "The lookup did not finish.");
    }

    #[test]
    fn an_article_as_it_arrives_lists_every_sense_and_chooses_none() {
        let lookup = Lookup::Article(article());
        assert_eq!(
            rows(&lookup, None),
            [
                (1, "first".to_owned(), false),
                (2, "second".to_owned(), false)
            ]
        );
    }

    #[test]
    fn an_article_as_it_arrives_asks_to_choose_and_explains_nothing() {
        let lookup = Lookup::Article(article());
        let lines = details(&lookup, None);
        assert_eq!(
            lines,
            [
                CHOOSE_SENSE.tr().to_owned(),
                String::new(),
                format!("{RUSSIAN_LABEL} раз, два"),
            ]
        );
        let text = lines.join("\n");
        for absent in [
            EXPLANATION_MARK.tr(),
            SYNONYMS_LABEL.tr(),
            NO_SYNONYMS.tr(),
            "one",
            "uno",
        ] {
            assert!(!text.contains(absent), "{absent:?} in {text}");
        }
    }

    #[test]
    fn the_chosen_sense_is_marked_in_the_list_and_explained_under_it() {
        let lookup = Lookup::Article(article());
        assert_eq!(
            rows(&lookup, Some(0)),
            [
                (1, "first".to_owned(), true),
                (2, "second".to_owned(), false)
            ]
        );
        let lines = details(&lookup, Some(0));
        assert_eq!(
            lines,
            [
                EXPLANATION_MARK.tr().to_owned(),
                "first".to_owned(),
                format!("{SYNONYMS_LABEL} one, uno"),
                String::new(),
                format!("{RUSSIAN_LABEL} раз, два"),
            ]
        );
        assert!(!lines.contains(&CHOOSE_SENSE.tr().to_owned()));
    }

    #[test]
    fn only_the_chosen_sense_is_chosen() {
        let article = Sample.lookup("bank").expect("bank");
        let count = article.senses.len();
        let lookup = Lookup::Article(article.clone());
        for (chosen, sense) in article.senses.iter().enumerate() {
            let rows = rows(&lookup, Some(chosen));
            assert_eq!(rows.len(), count);
            let picked: Vec<_> = rows.iter().filter(|(_, _, picked)| *picked).collect();
            assert_eq!(picked, [&(chosen + 1, sense.definition.clone(), true)]);
        }
    }

    #[test]
    fn a_chosen_sense_without_synonyms_says_so() {
        let lookup = Lookup::Article(article());
        let lines = details(&lookup, Some(1));
        assert_eq!(
            lines,
            [
                EXPLANATION_MARK.tr().to_owned(),
                "second".to_owned(),
                NO_SYNONYMS.tr().to_owned(),
                String::new(),
                format!("{RUSSIAN_LABEL} раз, два"),
            ]
        );
        assert!(!lines.join("\n").contains(SYNONYMS_LABEL.tr()));
    }

    #[test]
    fn the_electricity_sense_of_charge_has_no_synonyms() {
        let article = Sample.lookup("charge").expect("charge");
        let index = article
            .senses
            .iter()
            .position(|sense| sense.definition == "the amount of electricity held by an object")
            .expect("the sense");
        let lines = details(&Lookup::Article(article), Some(index));
        assert!(lines.contains(&NO_SYNONYMS.tr().to_owned()), "{lines:?}");
    }

    #[test]
    fn an_article_without_translations_says_so() {
        let mut bare = article();
        bare.translations.clear();
        let lookup = Lookup::Article(bare);
        for chosen in [None, Some(0), Some(1)] {
            let lines = details(&lookup, chosen);
            assert_eq!(lines.last().map(String::as_str), Some(NO_TRANSLATION));
            assert!(!lines.join("\n").contains(RUSSIAN_LABEL), "{lines:?}");
        }
    }

    #[test]
    fn an_article_without_senses_says_so_and_keeps_the_russian_line() {
        let mut bare = article();
        bare.senses.clear();
        let lookup = Lookup::Article(bare);
        // A sense cannot be chosen there; an index changes nothing.
        for chosen in [None, Some(0)] {
            assert!(rows(&lookup, chosen).is_empty());
            assert_eq!(
                details(&lookup, chosen),
                [
                    NO_DEFINITIONS.tr().to_owned(),
                    String::new(),
                    format!("{RUSSIAN_LABEL} раз, два"),
                ]
            );
        }
    }

    #[test]
    fn an_article_with_nothing_has_a_line_for_each_absence() {
        let lookup = Lookup::Article(Article {
            sense_metadata: Vec::new(),
            entries: Vec::new(),
            senses: Vec::new(),
            translations: Vec::new(),
        });
        assert_eq!(
            details(&lookup, None),
            [
                NO_DEFINITIONS.tr().to_owned(),
                String::new(),
                NO_TRANSLATION.to_owned()
            ]
        );
    }

    #[test]
    fn a_sense_the_article_does_not_have_is_no_choice() {
        let lookup = Lookup::Article(article());
        assert_eq!(rows(&lookup, Some(2)), rows(&lookup, None));
        assert_eq!(details(&lookup, Some(2)), details(&lookup, None));
    }

    #[test]
    fn the_texts_of_the_dictionary_are_shown_as_written() {
        let written = "a < b & c";
        let lookup = Lookup::Article(Article {
            sense_metadata: Vec::new(),
            entries: Vec::new(),
            senses: vec![Sense {
                part_of_speech: None,
                entries: Vec::new(),
                definition: written.to_owned(),
                synonyms: vec!["<i>x</i>".to_owned(), "y & z".to_owned()],
            }],
            translations: vec!["<б>".to_owned(), "&amp;".to_owned()],
        });
        assert_eq!(rows(&lookup, None), [(1, written.to_owned(), false)]);
        assert_eq!(rows(&lookup, Some(0)), [(1, written.to_owned(), true)]);
        assert_eq!(
            details(&lookup, Some(0)),
            [
                EXPLANATION_MARK.tr().to_owned(),
                written.to_owned(),
                format!("{SYNONYMS_LABEL} <i>x</i>, y & z"),
                String::new(),
                format!("{RUSSIAN_LABEL} <б>, &amp;"),
            ]
        );
    }

    #[test]
    fn the_sample_article_of_bank_is_shown_in_full() {
        let article = Sample.lookup("bank").expect("bank");
        let lookup = Lookup::Article(article.clone());
        let rows = rows(&lookup, None);
        assert_eq!(rows.len(), article.senses.len());
        for (index, sense) in article.senses.iter().enumerate() {
            assert_eq!(rows[index], (index + 1, sense.definition.clone(), false));
            let text = details(&lookup, Some(index)).join("\n");
            assert!(text.contains(&sense.definition), "{text}");
            for synonym in &sense.synonyms {
                assert!(text.contains(synonym), "{text}");
            }
            // Of this sense only.
            for other in article.senses.iter().filter(|other| *other != sense) {
                assert!(!text.contains(&other.definition), "{text}");
            }
            for translation in &article.translations {
                assert!(text.contains(translation), "{text}");
            }
        }
    }

    #[test]
    fn the_mark_claims_no_fit_to_the_sentence() {
        let mark = EXPLANATION_MARK.tr().to_lowercase();
        for claim in [
            "in this sentence",
            "in the sentence",
            "here means",
            "means here",
            "context",
            "fits",
            "right sense",
            "correct",
            "best",
        ] {
            assert!(!mark.contains(claim), "{claim:?} in {mark:?}");
        }
        assert!(mark.contains("dictionary definition"), "{mark}");
        assert!(mark.contains("sense you chose"), "{mark}");
        assert!(mark.contains("explanation"), "{mark}");
    }

    #[test]
    fn the_russian_label_says_the_translations_are_of_the_word() {
        let label = RUSSIAN_LABEL.to_lowercase();
        assert!(label.contains("russian"), "{label}");
        assert!(label.contains("word"), "{label}");
        assert!(!label.contains("sense"), "{label}");
    }

    #[test]
    fn the_no_dictionary_line_names_the_language_and_the_actions() {
        for (language, name) in [(Language::Es, "Spanish"), (Language::Ca, "Catalan")] {
            assert_eq!(
                details(&Lookup::NoDictionary(language), None),
                [format!(
                    "There is no offline dictionary for {name}. Use Settings → Download dictionaries, \
                     or import a downloaded dictionary file through Settings → Import file…"
                )]
            );
        }
        // Every line of a missing dictionary names both ways to install one.
        for lookup in [
            Lookup::NoDictionary(Language::Es),
            Lookup::NoRussianDictionary(Language::Ca),
            Lookup::NotImported {
                word: "sat".to_owned(),
            },
        ] {
            let line = details(&lookup, None).join("\n");
            assert!(line.contains(super::DOWNLOAD_ACTION.tr()), "{line}");
            assert!(line.contains(super::IMPORT_ACTION.tr()), "{line}");
        }
        // A line, not an article: no list, no translations.
        let texts = result_texts(&Lookup::NoDictionary(Language::Ca), Some(0), None, None);
        assert!(texts.senses.is_empty());
        assert_eq!(texts.translations, None);
        assert_eq!(texts.hint, None);
    }

    #[test]
    fn the_unsupported_language_line_names_no_pair() {
        let line = super::refusal_text(Refusal::UnsupportedLanguage, NO_KEY_LOCATION, Language::Ru);
        assert!(!line.contains("EN"), "{line}");
        assert!(line.contains("DeepL"), "{line}");
    }

    #[test]
    fn a_definition_is_sent_from_english() {
        let mut shown = definition_shown();
        shown.choose(1);
        let (_, request) = shown.request_definition().expect("action");
        assert_eq!(request.source, Language::En);
    }

    #[test]
    fn the_no_entry_line_names_the_word() {
        let line = details(
            &Lookup::NoEntry {
                word: "sat".to_owned(),
            },
            None,
        );
        assert_eq!(line, ["The dictionary has no entry for “sat”."]);
        // The word is the user's text: it is shown as written.
        let line = details(
            &Lookup::NoEntry {
                word: "a<b&c".to_owned(),
            },
            None,
        );
        assert_eq!(line, ["The dictionary has no entry for “a<b&c”."]);
    }

    #[test]
    fn the_not_imported_line_names_the_word_and_the_import_action() {
        let line = details(
            &Lookup::NotImported {
                word: "a<b".to_owned(),
            },
            None,
        );
        assert_eq!(
            line,
            ["There is no imported dictionary to look “a<b” up in. \
             Use Settings → Download dictionaries, or import a downloaded dictionary file through Settings → Import file…"]
        );
    }

    #[test]
    fn the_unreadable_line_names_the_index_its_file_and_the_import_action() {
        for file in [OEWN, FREEDICT] {
            let line = details(&Lookup::Unreadable(file), None).join("\n");
            assert!(line.contains(file.index), "{line}");
            assert!(line.contains(file.published), "{line}");
            assert!(line.contains("cannot be read"), "{line}");
            assert!(line.contains("again"), "{line}");
            assert!(line.contains(super::DOWNLOAD_ACTION.tr()), "{line}");
            assert!(line.contains("Settings → Import file…"), "{line}");
            assert!(!line.contains("did not finish"), "{line}");
        }
    }

    const STATES: [State; 3] = [State::Open, State::Missing, State::Unreadable];

    #[test]
    fn the_line_of_the_indexes_is_empty_only_when_both_are_open() {
        for definitions in STATES {
            for translations in STATES {
                let indexes = Indexes {
                    definitions,
                    translations,
                    ..Indexes::MISSING
                };
                assert_eq!(
                    indexes_text(indexes, Language::Ru).is_empty(),
                    indexes.files() == Indexes::OPEN.files(),
                    "{indexes:?}"
                );
            }
        }
    }

    #[test]
    fn with_nothing_imported_the_line_says_so_and_names_both_files() {
        let line = indexes_text(Indexes::MISSING, Language::Ru);
        assert_eq!(
            line,
            "The dictionaries are not imported. Use Settings → Download dictionaries, or import each downloaded file through \
             Settings → Import file…: english-wordnet-2025.xml.gz and \
             freedict-eng-rus-2025.11.23.src.tar.xz."
        );
    }

    #[test]
    fn the_line_of_the_indexes_names_each_one_that_is_not_open() {
        for definitions in STATES {
            for translations in STATES {
                let text = indexes_text(
                    Indexes {
                        definitions,
                        translations,
                        ..Indexes::MISSING
                    },
                    Language::Ru,
                );
                let named = [(OEWN, definitions), (FREEDICT, translations)];
                let lines = named.iter().filter(|(_, s)| *s != State::Open).count();
                if lines > 0 && (definitions, translations) != (State::Missing, State::Missing) {
                    assert_eq!(text.lines().count(), lines, "{text}");
                }
                for (file, state) in named {
                    // The file to import is named exactly for an index that
                    // is not open, and its index file when it is unreadable.
                    assert_eq!(
                        text.contains(file.published),
                        state != State::Open,
                        "{text}"
                    );
                    assert_eq!(
                        text.contains(file.index),
                        state == State::Unreadable,
                        "{text}"
                    );
                }
                if !text.is_empty() {
                    assert!(text.contains(super::DOWNLOAD_ACTION.tr()), "{text}");
                    assert!(text.contains("Settings → Import file…"), "{text}");
                }
            }
        }
    }

    #[test]
    fn one_index_alone_says_what_the_other_would_give() {
        let text = indexes_text(
            Indexes {
                definitions: State::Open,
                translations: State::Missing,
                ..Indexes::MISSING
            },
            Language::Ru,
        );
        assert_eq!(
            text,
            "No Russian translations: freedict-eng-rus-2025.11.23.src.tar.xz is not \
             imported. Use Settings → Download dictionaries, or import it through Settings → Import file…"
        );
        let text = indexes_text(
            Indexes {
                definitions: State::Unreadable,
                translations: State::Open,
                ..Indexes::MISSING
            },
            Language::Ru,
        );
        assert_eq!(
            text,
            "No English definitions and synonyms: the index oewn.index cannot be read. \
             Use Settings → Download dictionaries, or import english-wordnet-2025.xml.gz again through Settings → Import file…"
        );
    }

    #[test]
    fn the_unfinished_line_names_no_cause() {
        let line = details(&Lookup::Unfinished, None).join("\n").to_lowercase();
        for cause in [
            "time",
            "deadline",
            "limit",
            "slow",
            "panic",
            "crash",
            "error",
            "fail",
            "cancel",
            "unavailable",
            "because",
        ] {
            assert!(!line.contains(cause), "{cause:?} in {line:?}");
        }
        assert!(line.contains("did not finish"));
    }

    #[test]
    fn nothing_is_shown_or_chosen_at_first() {
        let mut shown = Shown::default();
        assert_eq!(shown.lookup(), None);
        assert_eq!(shown.sense(), None);
        // No article shown: a click changes nothing.
        assert!(!shown.choose(0));
        assert_eq!(shown.sense(), None);
    }

    #[test]
    fn the_sense_clicked_last_is_the_chosen_one() {
        let mut shown = Shown::default();
        shown.show(Some(Lookup::Article(article())));
        assert_eq!(shown.sense(), None);
        assert!(shown.choose(1));
        assert_eq!(shown.sense(), Some(1));
        assert!(shown.choose(0));
        assert_eq!(shown.sense(), Some(0));
        // Again the same one: still chosen, and shown anew.
        assert!(shown.choose(0));
        assert_eq!(shown.sense(), Some(0));
        assert_eq!(shown.lookup(), Some(&Lookup::Article(article())));
    }

    #[test]
    fn a_new_result_forgets_the_chosen_sense() {
        let mut shown = Shown::default();
        shown.show(Some(Lookup::Article(article())));
        assert!(shown.choose(1));
        // The same article again is a new result too.
        shown.show(Some(Lookup::Article(article())));
        assert_eq!(shown.sense(), None);
        assert!(shown.choose(1));
        shown.show(None);
        assert_eq!(shown.lookup(), None);
        assert_eq!(shown.sense(), None);
    }

    #[test]
    fn a_click_on_a_sense_the_result_does_not_have_changes_nothing() {
        let mut shown = Shown::default();
        shown.show(Some(Lookup::Article(article())));
        assert!(shown.choose(1));
        assert!(!shown.choose(2));
        assert!(!shown.choose(usize::MAX));
        assert_eq!(shown.sense(), Some(1));
        // Every result that is not an article with that sense.
        let mut bare = article();
        bare.senses.clear();
        let mut others = every_lookup();
        others.retain(|lookup| !matches!(lookup, Lookup::Article(_)));
        others.push(Lookup::Article(bare));
        for lookup in others {
            shown.show(Some(lookup.clone()));
            assert!(!shown.choose(0), "{lookup:?}");
            assert_eq!(shown.sense(), None, "{lookup:?}");
            assert_eq!(shown.lookup(), Some(&lookup));
        }
    }

    fn spanish_senses() -> Vec<Sense> {
        vec![
            Sense {
                part_of_speech: None,
                entries: Vec::new(),
                definition: "Empresa que ofrece servicios monetarios.".to_owned(),
                synonyms: Vec::new(),
            },
            Sense {
                part_of_speech: None,
                entries: Vec::new(),
                definition: "Mueble alargado para sentarse.".to_owned(),
                synonyms: vec!["banca".to_owned()],
            },
        ]
    }

    /// `banco` with only a definitions index asked, as the tracer's import
    /// gives it.
    fn spanish() -> Lookup {
        Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                definitions: Some(spanish_senses()),
                ..Grouped::default()
            },
        }
    }

    /// `banco` with an index of every kind asked and each having it.
    fn spanish_all() -> Lookup {
        Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                entries: Vec::new(),
                sense_metadata: Vec::new(),
                definitions: Some(spanish_senses()),
                translations: vec![(Language::Ru, vec!["банк".to_owned(), "скамейка".to_owned()])],
                synonyms: Some(vec![addict_dictionary::index::SynonymGroup {
                    headword: "banco".to_owned(),
                    definition: String::new(),
                    metadata: None,
                    synonyms: vec!["entidad".to_owned(), "asiento".to_owned()],
                }]),
                verb: None,
                english: Some(vec![
                    "bank (financial institution)".to_owned(),
                    "bench".to_owned(),
                ]),
            },
        }
    }

    /// A grouped article read in `language` with `analyses`, each a lemma
    /// and its shapes, and the word `periphrastic` names.
    fn analysed(
        language: Language,
        analyses: &[(&str, &[addict_dictionary::analysis::Shape])],
        periphrastic: Option<&str>,
    ) -> Vec<String> {
        let lookup = Lookup::Grouped {
            language,
            grouped: Grouped {
                definitions: Some(spanish_senses()),
                verb: (!analyses.is_empty()).then(|| {
                    Box::new(VerbForm {
                        analyses: analyses
                            .iter()
                            .map(|(lemma, shapes)| addict_dictionary::analysis::Analyses {
                                lemma: (*lemma).to_owned(),
                                shapes: shapes.to_vec(),
                            })
                            .collect(),
                        periphrastic: periphrastic.map(str::to_owned),
                    })
                }),
                ..Grouped::default()
            },
        };
        let analysis = result_texts(&lookup, None, None, None).analysis;
        analysis
            .lines
            .iter()
            .map(AnalysisLine::text)
            .chain(analysis.note)
            .collect()
    }

    #[test]
    fn a_verb_form_opens_its_article_with_a_line_per_lemma() {
        use addict_dictionary::analysis::{
            Number::{Plural, Singular},
            Person::{self, First, Formal, Second, Third, Vos},
            Shape::{self, Gerund, PastParticiple},
            TenseMood::{self, *},
        };
        let at = |tense_mood: TenseMood, person: Person, number| Shape::Finite {
            tense_mood,
            number,
            person,
        };
        assert_eq!(
            analysed(
                Language::Es,
                &[(
                    "hablar",
                    &[
                        at(PresentSubjunctive, First, Singular),
                        at(PresentSubjunctive, Third, Singular),
                        at(Imperative, Formal, Singular),
                        at(Imperative, Third, Singular),
                    ]
                )],
                None
            ),
            ["hablar — 1st/3rd sg present subjunctive · usted/3rd sg imperative"]
        );
        let preterite = [at(PreteriteIndicative, Third, Singular)];
        assert_eq!(
            analysed(
                Language::Es,
                &[("ir", &preterite), ("ser", &preterite)],
                None
            ),
            [
                "ir — 3rd sg preterite indicative",
                "ser — 3rd sg preterite indicative"
            ]
        );
        assert_eq!(
            analysed(Language::Es, &[("decir", &[PastParticiple])], None),
            ["decir — past participle"]
        );
        assert_eq!(
            analysed(
                Language::Es,
                &[("decir", &[at(Imperative, Second, Singular)])],
                None
            ),
            ["decir — 2nd sg imperative"]
        );
        // A person a pronoun names has no number after it.
        assert_eq!(
            analysed(
                Language::Es,
                &[(
                    "hablar",
                    &[
                        at(PresentIndicative, Vos, Singular),
                        at(Imperative, Formal, Plural),
                        at(Imperative, Third, Plural),
                        Gerund,
                    ]
                )],
                None
            ),
            ["hablar — vos present indicative · ustedes/3rd pl imperative · gerund"]
        );
        // Two numbers in one tense and mood; the Catalan formal person.
        assert_eq!(
            analysed(
                Language::Ca,
                &[(
                    "parlar",
                    &[
                        at(PresentSubjunctive, First, Singular),
                        at(PresentSubjunctive, Second, Plural),
                        at(Imperative, Formal, Singular),
                        at(Imperative, Formal, Plural),
                    ]
                )],
                None
            ),
            ["parlar — 1st sg/2nd pl present subjunctive · vostè/vostès imperative"]
        );
    }

    #[test]
    fn an_analysis_group_has_its_persons_tense_and_mood_apart() {
        use addict_dictionary::analysis::{
            Analyses,
            Number::Singular,
            Person::{Second, Third},
            Shape::{self, Gerund},
            TenseMood::{Imperative, PreteriteIndicative},
        };
        let lookup = Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                definitions: Some(spanish_senses()),
                verb: Some(Box::new(VerbForm {
                    analyses: vec![Analyses {
                        lemma: "decir".to_owned(),
                        shapes: vec![
                            Shape::Finite {
                                tense_mood: PreteriteIndicative,
                                number: Singular,
                                person: Third,
                            },
                            Shape::Finite {
                                tense_mood: Imperative,
                                number: Singular,
                                person: Second,
                            },
                            Gerund,
                        ],
                    }],
                    periphrastic: None,
                })),
                ..Grouped::default()
            },
        };
        let analysis = result_texts(&lookup, None, None, None).analysis;
        assert_eq!(
            analysis.lines,
            [AnalysisLine {
                lemma: "decir".to_owned(),
                groups: vec![
                    AnalysisGroup {
                        persons: Some("3rd sg".to_owned()),
                        tense: Some("preterite"),
                        mood: Some("indicative"),
                    },
                    AnalysisGroup {
                        persons: Some("2nd sg".to_owned()),
                        tense: None,
                        mood: Some("imperative"),
                    },
                    AnalysisGroup {
                        persons: None,
                        tense: Some("gerund"),
                        mood: None,
                    },
                ],
            }]
        );
        assert_eq!(analysis.note, None);
    }

    #[test]
    fn a_catalan_auxiliary_has_its_note_under_its_analysis() {
        use addict_dictionary::analysis::{Number::Singular, Person::Third, Shape, TenseMood};
        let va = [Shape::Finite {
            tense_mood: TenseMood::PresentIndicative,
            number: Singular,
            person: Third,
        }];
        assert_eq!(
            analysed(Language::Ca, &[("anar", &va)], Some("va")),
            [
                "anar — 3rd sg present indicative",
                "Also the auxiliary of the periphrastic past: va + infinitive = past."
            ]
        );
    }

    #[test]
    fn an_article_without_analyses_has_no_analysis_line() {
        assert!(analysed(Language::Es, &[], None).is_empty());
        let english = Lookup::Article(Sample.lookup("bank").expect("bank"));
        assert!(result_texts(&english, None, None, None).analysis.is_empty());
        let none = Lookup::NoEntry {
            word: "xyz".to_owned(),
        };
        assert!(result_texts(&none, None, None, None).analysis.is_empty());
    }

    /// The sections of a result beside its senses, top to bottom: the
    /// Russian, the synonyms of the word and the English glosses, each as
    /// one line, or nothing where there is no section.
    fn sections(texts: &ResultTexts<'_>) -> [Option<String>; 3] {
        [
            texts.translations.as_ref().map(listed_line),
            texts.word_synonyms.as_ref().map(|synonyms| synonyms.line()),
            texts.glosses.as_ref().map(super::GlossTexts::line),
        ]
    }

    /// The texts of what `shown` shows with what is chosen in it.
    fn shown_texts(shown: &Shown) -> ResultTexts<'_> {
        super::choice_texts(
            shown.lookup().expect("a result"),
            shown.choice(),
            shown.definition(),
            NO_KEY_LOCATION,
            shown.elsewhere(),
            Translating::default(),
        )
    }

    #[test]
    fn an_article_of_another_language_names_the_chosen_one_and_its_own() {
        // Catalan chosen, a Spanish article.
        let mut shown = Shown::default();
        shown.show_elsewhere(Some(spanish_all()), Language::Ca, Language::Es);
        let texts = shown_texts(&shown);
        assert_eq!(
            texts.elsewhere.as_deref(),
            Some("Not in the Catalan dictionaries: the Spanish article.")
        );
        assert_eq!(texts.line, None);
        // Spanish chosen, an English article.
        let english = Lookup::Article(Sample.lookup("bank").expect("bank"));
        shown.show_elsewhere(Some(english.clone()), Language::Es, Language::En);
        assert_eq!(
            shown_texts(&shown).elsewhere.as_deref(),
            Some("Not in the Spanish dictionaries: the English article.")
        );
        // The rest of the article is as it is without the line.
        assert_eq!(
            ResultTexts {
                elsewhere: None,
                ..shown_texts(&shown)
            },
            result_texts(&english, None, None, None)
        );
        // The next result forgets it.
        shown.show(Some(english.clone()));
        assert_eq!(shown.elsewhere(), None);
        assert_eq!(shown_texts(&shown).elsewhere, None);
    }

    #[test]
    fn the_chosen_language_s_own_result_has_no_line_about_another() {
        let mut shown = Shown::default();
        let english = Lookup::Article(Sample.lookup("bank").expect("bank"));
        for (lookup, language) in [(spanish_all(), Language::Es), (english, Language::En)] {
            shown.show_elsewhere(Some(lookup.clone()), language, language);
            assert_eq!(shown.elsewhere(), None);
            let texts = shown_texts(&shown);
            assert_eq!(texts.elsewhere, None);
            assert_eq!(texts, result_texts(&lookup, None, None, None));
        }
        // A result that is no article has its own line only.
        for lookup in [
            Lookup::NoEntry {
                word: "zzz".to_owned(),
            },
            Lookup::Unfinished,
            Lookup::Pending,
        ] {
            shown.show_elsewhere(Some(lookup.clone()), Language::Ca, Language::Es);
            let texts = shown_texts(&shown);
            assert_eq!(texts.elsewhere, None);
            assert_eq!(texts, result_texts(&lookup, None, None, None));
        }
    }

    #[test]
    fn a_definition_of_a_spanish_article_shown_for_catalan_is_sent_from_spanish() {
        let mut shown = Shown::default();
        shown.show_elsewhere(Some(spanish_all()), Language::Ca, Language::Es);
        assert!(shown.choose(0));
        let (_, request) = shown.request_definition().expect("definition");
        assert_eq!(request.source, Language::Es);
        assert_eq!(request.context, None);
        // Its English gloss goes as English.
        assert!(shown.choose_gloss(1));
        let (_, request) = shown.request_definition().expect("gloss");
        assert_eq!(request.source, Language::En);
        assert_eq!(request.text, "bench");
    }

    #[test]
    fn a_spanish_article_of_every_kind_shows_each_kind_labelled() {
        let lookup = spanish_all();
        let texts = result_texts(&lookup, None, None, None);
        assert_eq!(texts.line, None);
        assert_eq!(texts.senses_label, "Spanish definitions");
        assert_eq!(texts.hint, Some(CHOOSE_SENSE.tr()));
        assert_eq!(texts.senses.len(), 2);
        assert_eq!(
            sections(&texts),
            [
                Some(format!("{RUSSIAN_LABEL} банк, скамейка")),
                Some("More Spanish synonyms entidad, asiento".to_owned()),
                Some(format!(
                    "{ENGLISH_LABEL} bank (financial institution), bench"
                )),
            ]
        );
        assert_eq!(ENGLISH_LABEL.tr(), "English glosses");
        // A sense keeps its own synonyms.
        let chosen = result_texts(&lookup, Some(1), None, None);
        let explained = chosen.senses[1].explained.as_ref().expect("explained");
        assert_eq!(
            explained.synonyms,
            Listed::Items {
                label: SYNONYMS_LABEL.tr(),
                items: Cow::Owned(vec!["banca".to_owned()]),
            }
        );
    }

    /// English mine, Russian pressed: the Russian article has its
    /// definitions with their synonyms, the English translations and the
    /// pronunciations, and no line of word synonyms, English glosses or
    /// analysis.
    #[test]
    fn a_russian_article_shows_its_senses_translations_and_pronunciations() {
        use addict_core::dictionary::{Audio, EntryIdentity, LexicalEntry, Pronunciation};
        let ogg = "https://commons.wikimedia.org/wiki/Special:FilePath/Ru-собака.ogg";
        let article = |translations: Vec<(Language, Vec<String>)>| Lookup::Grouped {
            language: Language::Ru,
            grouped: Grouped {
                entries: vec![LexicalEntry {
                    identity: EntryIdentity {
                        source: "kaikki-ru".to_owned(),
                        headword: "собака".to_owned(),
                        id: "line-1".to_owned(),
                    },
                    part_of_speech: None,
                    pronunciations: vec![Pronunciation {
                        text: Some("[sɐˈbakə]".to_owned()),
                        notation: Some("IPA".to_owned()),
                        audio: vec![Audio {
                            url: ogg.to_owned(),
                            format: Some("ogg".to_owned()),
                        }],
                        ..Default::default()
                    }],
                }],
                definitions: Some(vec![
                    Sense {
                        part_of_speech: None,
                        entries: Vec::new(),
                        definition: "Домашнее животное.".to_owned(),
                        synonyms: vec!["пёс".to_owned(), "псина".to_owned()],
                    },
                    Sense {
                        part_of_speech: None,
                        entries: Vec::new(),
                        definition: "Презренный человек.".to_owned(),
                        synonyms: Vec::new(),
                    },
                ]),
                translations,
                ..Grouped::default()
            },
        };
        fn texts_of(lookup: &Lookup, chosen: Option<usize>) -> ResultTexts<'_> {
            let english = Translating {
                my: Language::En,
                pressed: Language::Ru,
            };
            super::choice_texts(
                lookup,
                chosen.map(super::Choice::Sense),
                None,
                NO_KEY_LOCATION,
                None,
                english,
            )
        }
        let lookup = article(vec![(
            Language::En,
            vec!["dog".to_owned(), "hound".to_owned()],
        )]);
        let texts = texts_of(&lookup, None);
        assert_eq!(texts.senses_label, "Russian definitions");
        assert_eq!(texts.senses.len(), 2);
        assert_eq!(texts.senses[0].definition, "Домашнее животное.");
        assert!(texts.senses[0].count.is_some());
        assert_eq!(texts.senses[1].count, None);
        assert_eq!(
            sections(&texts),
            [
                Some("English, for the word as a whole: dog, hound".to_owned()),
                None,
                None,
            ]
        );
        assert_eq!(texts.analysis, super::Analysis::default());
        assert_eq!(texts.elsewhere, None);
        assert_eq!(texts.pronunciations.len(), 1);
        assert_eq!(texts.pronunciations[0].transcription, Some("[sɐˈbakə]"));
        assert_eq!(texts.pronunciations[0].audio, Some(ogg));
        let chosen = texts_of(&lookup, Some(0));
        let explained = chosen.senses[0].explained.as_ref().expect("explained");
        assert_eq!(
            explained.synonyms,
            Listed::Items {
                label: SYNONYMS_LABEL.tr(),
                items: Cow::Owned(vec!["пёс".to_owned(), "псина".to_owned()]),
            }
        );
        // No `wikdict-ru-en`: the pair is named missing.
        let unpaired = article(Vec::new());
        let texts = texts_of(&unpaired, None);
        assert_eq!(
            sections(&texts)[0].as_deref(),
            Some("No Russian-English dictionary is imported.")
        );
        // No Russian article index: its line, and the translations.
        let translations_only = Lookup::Grouped {
            language: Language::Ru,
            grouped: Grouped {
                translations: vec![(Language::En, vec!["dog".to_owned()])],
                ..Grouped::default()
            },
        };
        let texts = texts_of(&translations_only, None);
        assert_eq!(texts.hint, Some("The Russian article is not downloaded."));
        assert_eq!(
            sections(&texts),
            [
                Some("English, for the word as a whole: dog".to_owned()),
                None,
                None,
            ]
        );
        // Spanish pressed: the Russian article, with the line that names
        // both, and its translations into my language.
        let spanish = Translating {
            my: Language::En,
            pressed: Language::Es,
        };
        let texts = super::choice_texts(
            &lookup,
            None,
            None,
            NO_KEY_LOCATION,
            Some((Language::Es, Language::Ru)),
            spanish,
        );
        assert_eq!(
            texts.elsewhere.as_deref(),
            Some("Not in the Spanish dictionaries: the Russian article.")
        );
        assert_eq!(
            sections(&texts)[0].as_deref(),
            Some("English, for the word as a whole: dog, hound")
        );
        // Spanish pressed and no Russian article index: the hint alone, no
        // line that names an article.
        let texts = super::choice_texts(
            &translations_only,
            None,
            None,
            NO_KEY_LOCATION,
            Some((Language::Es, Language::Ru)),
            spanish,
        );
        assert_eq!(texts.elsewhere, None);
        assert_eq!(texts.hint, Some("The Russian article is not downloaded."));
        assert_eq!(
            sections(&texts),
            [
                Some("English, for the word as a whole: dog".to_owned()),
                None,
                None,
            ]
        );
    }

    #[test]
    fn a_catalan_definitions_index_alone_names_every_other_kind_as_missing() {
        let lookup = Lookup::Grouped {
            language: Language::Ca,
            grouped: Grouped {
                definitions: Some(vec![Sense {
                    part_of_speech: None,
                    entries: Vec::new(),
                    definition: "Conjunt de coses.".to_owned(),
                    // No synonym on the sense: the missing index is named.
                    synonyms: Vec::new(),
                }]),
                ..Grouped::default()
            },
        };
        let texts = result_texts(&lookup, None, None, None);
        assert_eq!(texts.senses_label, "Catalan definitions");
        assert_eq!(texts.senses.len(), 1);
        assert_eq!(
            sections(&texts),
            [
                Some("No Catalan-Russian dictionary is imported.".to_owned()),
                Some("No dictionary of Catalan synonyms is imported.".to_owned()),
                Some("No Catalan-English dictionary is imported.".to_owned()),
            ]
        );
    }

    #[test]
    fn a_kind_without_the_word_says_so_and_one_not_imported_says_that() {
        let lookup = Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                entries: Vec::new(),
                sense_metadata: Vec::new(),
                definitions: Some(spanish_senses()),
                translations: vec![(Language::Ru, Vec::new())],
                synonyms: Some(Vec::new()),
                verb: None,
                english: Some(Vec::new()),
            },
        };
        let texts = result_texts(&lookup, None, None, None);
        assert_eq!(texts.senses.len(), 2);
        assert_eq!(
            sections(&texts),
            [
                Some(NO_TRANSLATION.to_owned()),
                // A sense has synonyms: nothing is said of the word.
                None,
                Some(NO_GLOSS.tr().to_owned()),
            ]
        );
        // Russian alone has the word: the definitions are said missing, by
        // kind and language, and there is no sense to choose.
        let russian = Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                definitions: Some(Vec::new()),
                translations: vec![(Language::Ru, vec!["стол".to_owned()])],
                ..Grouped::default()
            },
        };
        let texts = result_texts(&russian, None, None, None);
        assert_eq!(
            texts.hint,
            Some("The dictionary has no Spanish definitions of this word.")
        );
        assert!(texts.senses.is_empty());
        let unimported = Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                translations: vec![(Language::Ru, vec!["стол".to_owned()])],
                ..Grouped::default()
            },
        };
        assert_eq!(
            result_texts(&unimported, None, None, None).hint,
            Some("No dictionary of Spanish definitions is imported.")
        );
        let mut shown = Shown::default();
        shown.show(Some(unimported));
        assert!(!shown.choose(0));
    }

    #[test]
    fn synonym_groups_have_source_headwords_classes_and_descriptions_without_invented_definitions()
    {
        use addict_dictionary::{format::SenseMetadata, index::SynonymGroup};
        let mut group = SynonymGroup {
            headword: "fer".to_owned(),
            definition: String::new(),
            metadata: SenseMetadata::from_label("(v; beure)"),
            synonyms: vec!["prendre".to_owned(); 9],
        };
        fn head(group: &SynonymGroup) -> (Option<&'static str>, Option<&str>) {
            (
                super::synonym_class(group),
                super::synonym_description(group),
            )
        }
        assert_eq!(head(&group), (Some("verb"), Some("beure")));
        group.metadata = SenseMetadata::from_label("(v)");
        assert_eq!(head(&group), (Some("verb"), None));
        group.metadata = None;
        assert_eq!(head(&group), (None, None));
        group.metadata = SenseMetadata::from_label("(unknown)");
        assert_eq!(head(&group), (None, None));
        let groups = vec![group.clone(), group];
        let lookup = Lookup::Grouped {
            language: Language::Ca,
            grouped: Grouped {
                synonyms: Some(groups.clone()),
                ..Grouped::default()
            },
        };
        let texts = result_texts(&lookup, None, None, None);
        let Some(SynonymTexts::Groups {
            groups: shown,
            label,
            count,
        }) = texts.word_synonyms
        else {
            panic!("groups");
        };
        // Without senses, the meanings are the word's own.
        assert_eq!(label, "Catalan synonyms of the word");
        assert_eq!(count, "2 meanings");
        assert_eq!(shown, groups.iter().collect::<Vec<_>>());
        assert_eq!(shown[0].synonyms.len(), 9);
    }

    /// The thesaurus meaning that holds every synonym a sense gives is that
    /// sense's: its synonyms join the sense's, each once, and the sense's
    /// row counts them; the meanings no sense took stay the word's, under
    /// a label that says so.
    #[test]
    fn a_synonym_meaning_that_holds_a_sense_s_synonyms_joins_that_sense() {
        use addict_dictionary::index::SynonymGroup;
        let group = |synonyms: &[&str]| SynonymGroup {
            headword: "tenir".to_owned(),
            definition: String::new(),
            metadata: None,
            synonyms: synonyms.iter().map(|text| (*text).to_owned()).collect(),
        };
        let sense = |synonyms: &[&str]| Sense {
            part_of_speech: None,
            entries: Vec::new(),
            definition: "d".to_owned(),
            synonyms: synonyms.iter().map(|text| (*text).to_owned()).collect(),
        };
        let lookup = Lookup::Grouped {
            language: Language::Ca,
            grouped: Grouped {
                definitions: Some(vec![
                    sense(&["posseir"]),
                    sense(&["contenir", "incloure"]),
                    sense(&["considerar", "estimar"]),
                    sense(&[]),
                ]),
                synonyms: Some(vec![
                    group(&["valorar", "estimar", "avaluar"]),
                    group(&["Contenir", "incloure", "comprendre", "englobar"]),
                    group(&["abundar"]),
                ]),
                ..Grouped::default()
            },
        };
        let texts = result_texts(&lookup, Some(1), None, None);
        let counts: Vec<_> = texts
            .senses
            .iter()
            .map(|row| row.count.as_deref())
            .collect();
        // The chosen one says its synonyms under it; one with none says
        // nothing.
        assert_eq!(counts, [Some("1 synonym"), None, Some("2 synonyms"), None]);
        let explained = texts.senses[1].explained.as_ref().expect("explained");
        assert_eq!(
            listed_line(&explained.synonyms),
            format!("{SYNONYMS_LABEL} contenir, incloure, comprendre, englobar")
        );
        let Some(SynonymTexts::Groups {
            label,
            count,
            groups,
        }) = &texts.word_synonyms
        else {
            panic!("the meanings no sense took");
        };
        assert_eq!(*label, "More Catalan synonyms");
        assert_eq!(count, "2 meanings not matched to a sense");
        let firsts: Vec<_> = groups
            .iter()
            .map(|group| group.synonyms[0].as_str())
            .collect();
        assert_eq!(firsts, ["valorar", "abundar"]);
        let unchosen = result_texts(&lookup, None, None, None);
        assert_eq!(unchosen.senses[1].count.as_deref(), Some("4 synonyms"));
    }

    /// The English glosses of `sol` as the kaikki index gives them: grouped
    /// by the part of speech of their source sense, in order of first
    /// appearance, numbered in that order, a parenthesized addition apart,
    /// and the glosses that name a form of `soler` after them, the one the
    /// analysis knows as "Form of".
    #[test]
    fn the_glosses_of_sol_are_grouped_by_part_of_speech_with_the_forms_last() {
        use super::{GlossTexts, english_lookup, form_of};
        use addict_core::dictionary::SourcedSense;
        let glosses = [
            ("sun", "noun"),
            ("sol (a unit of currency used in Peru)", "noun"),
            ("alone (by oneself, solitary)", "adj"),
            ("third-person singular present indicative of soler", "verb"),
            ("unique", "adj"),
            ("alternative form of soler", "verb"),
            ("to solve", "verb"),
        ];
        let grouped = Grouped {
            english: Some(
                glosses
                    .iter()
                    .map(|(gloss, _)| (*gloss).to_owned())
                    .collect(),
            ),
            sense_metadata: glosses
                .iter()
                .map(|(gloss, pos)| SourcedSense {
                    source: "kaikki".to_owned(),
                    headword: "sol".to_owned(),
                    sense: Sense {
                        part_of_speech: addict_core::dictionary::PartOfSpeech::from_label(pos),
                        entries: Vec::new(),
                        definition: (*gloss).to_owned(),
                        synonyms: Vec::new(),
                    },
                })
                .collect(),
            ..Grouped::default()
        };
        let analysis = super::Analysis {
            lines: vec![super::AnalysisLine {
                lemma: "soler".to_owned(),
                groups: Vec::new(),
            }],
            note: None,
        };
        let GlossTexts::Glosses(texts) = super::gloss_texts(
            grouped.english.as_deref().unwrap(),
            &grouped,
            &analysis,
            Language::Ru,
        ) else {
            panic!("glosses");
        };
        assert_eq!(texts.count, "5 glosses · 2 forms");
        let laid: Vec<_> = texts
            .groups
            .iter()
            .map(|group| {
                let rows: Vec<_> = group
                    .rows
                    .iter()
                    .map(|row| (row.number, row.head, row.qualifier, row.lookup))
                    .collect();
                (group.pos, rows)
            })
            .collect();
        assert_eq!(
            laid,
            [
                (
                    Some("noun"),
                    vec![
                        (1, "sun", None, Some("sun")),
                        (
                            2,
                            "sol",
                            Some("a unit of currency used in Peru"),
                            Some("sol")
                        ),
                    ]
                ),
                (
                    Some("adjective"),
                    vec![
                        (3, "alone", Some("by oneself, solitary"), Some("alone")),
                        (4, "unique", None, Some("unique")),
                    ]
                ),
                (Some("verb"), vec![(5, "to solve", None, Some("solve"))]),
            ]
        );
        let forms: Vec<_> = texts
            .forms
            .iter()
            .map(|form| {
                (
                    form.number,
                    form.description.as_str(),
                    form.lemma,
                    form.analysis.is_some(),
                )
            })
            .collect();
        assert_eq!(
            forms,
            [
                (6, "Form of", "soler", true),
                (7, "Alternative form of", "soler", false),
            ]
        );
        // A gloss that happens to hold "of" names no form.
        assert_eq!(form_of("bank of a river"), None);
        assert_eq!(english_lookup("the Sun"), Some("Sun"));
        assert_eq!(english_lookup("to have, possess"), Some("have"));
        assert_eq!(english_lookup("..."), None);
    }

    fn row(kind: super::OnlineKind, line: &str, state: OnlineState) -> super::OnlineRow<'static> {
        super::OnlineRow {
            label: Cow::Borrowed(""),
            line: Cow::Owned(line.to_owned()),
            state,
            word: kind != super::OnlineKind::Sentence,
            kind,
            no_key: false,
        }
    }

    /// The word in its sentence is the answer, with the sentence under it
    /// and the dictionary's translations beside the word as a whole.
    #[test]
    fn the_word_in_its_sentence_is_the_answer() {
        use super::{OnlineKind, answer_texts};
        let items = ["иметь".to_owned(), "держать".to_owned()];
        let translations = Listed::Items {
            label: RUSSIAN_LABEL,
            items: Cow::Borrowed(&items[..]),
        };
        let rows = [
            row(OnlineKind::Word, "есть", OnlineState::Translated),
            row(
                OnlineKind::Sentence,
                "У них есть дом.",
                OnlineState::Translated,
            ),
        ];
        let answer = answer_texts(Some(&translations), &rows, Language::Ru).expect("an answer");
        assert_eq!(answer.label, "In this sentence");
        assert_eq!(answer.word.expect("the word").0, "есть");
        assert_eq!(answer.sentence.expect("the sentence").0, "У них есть дом.");
        assert!(answer.pills.is_empty());
        assert_eq!(answer.whole, Some(translations.clone()));
        assert_eq!(answer.source, super::ONLINE_SOURCE.tr());
        assert!(!answer.no_key);
    }

    /// Offline, the dictionary's first translation is the answer and the
    /// others are pills; without a key, the card says what one would give.
    #[test]
    fn offline_the_dictionary_answers_and_a_missing_key_is_a_note() {
        use super::{OnlineKind, answer_texts};
        let items = ["иметь".to_owned(), "держать".to_owned()];
        let translations = Listed::Items {
            label: RUSSIAN_LABEL,
            items: Cow::Borrowed(&items[..]),
        };
        let answer = answer_texts(Some(&translations), &[], Language::Ru).expect("an answer");
        assert_eq!(answer.label, "Russian, for the word as a whole");
        assert_eq!(answer.word.expect("the first").0, "иметь");
        assert_eq!(answer.pills, &items[1..]);
        assert_eq!(answer.source, super::OFFLINE_SOURCE.tr());
        assert!(!answer.no_key);
        let mut refused = row(
            OnlineKind::Word,
            "A DeepL key is required.",
            OnlineState::Failed,
        );
        refused.no_key = true;
        let rows = [refused];
        let answer = answer_texts(Some(&translations), &rows, Language::Ru).expect("an answer");
        assert_eq!(answer.word.expect("the first").0, "иметь");
        assert!(answer.no_key);
        assert_eq!(answer_texts(None, &[], Language::Ru), None);
    }

    /// A word without a sentence, translated online, is the answer, with
    /// the dictionary's translations as pills under it.
    #[test]
    fn a_lone_word_online_has_the_dictionary_under_it() {
        use super::{OnlineKind, answer_texts};
        let items = ["иметь".to_owned()];
        let translations = Listed::Items {
            label: RUSSIAN_LABEL,
            items: Cow::Borrowed(&items[..]),
        };
        let rows = [row(OnlineKind::Lone, "", OnlineState::Pending)];
        let answer = answer_texts(Some(&translations), &rows, Language::Ru).expect("an answer");
        assert_eq!(answer.label, "Russian");
        assert_eq!(answer.word.expect("pending").1, OnlineState::Pending);
        assert_eq!(answer.pills, &items[..]);
        assert_eq!(answer.source, super::BOTH_SOURCES.tr());
    }

    #[test]
    fn a_word_with_no_synonyms_anywhere_says_so_for_the_word() {
        let lookup = Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                definitions: Some(vec![Sense {
                    part_of_speech: None,
                    entries: Vec::new(),
                    definition: "Lo que existe.".to_owned(),
                    synonyms: Vec::new(),
                }]),
                synonyms: Some(Vec::new()),
                ..Grouped::default()
            },
        };
        let texts = result_texts(&lookup, None, None, None);
        assert_eq!(
            texts.word_synonyms,
            Some(SynonymTexts::Missing(NO_WORD_SYNONYMS.tr()))
        );
        assert_eq!(
            NO_WORD_SYNONYMS.tr(),
            "The dictionaries give no synonyms for this word."
        );
    }

    #[test]
    fn a_spanish_word_in_no_index_or_without_one_has_the_lines_it_had() {
        let no_entry = Lookup::NoEntry {
            word: "zzz".to_owned(),
        };
        let texts = result_texts(&no_entry, None, None, None);
        assert_eq!(
            texts.line.as_deref(),
            Some("The dictionary has no entry for “zzz”.")
        );
        assert_eq!(sections(&texts), [None, None, None]);
        let none = result_texts(&Lookup::NoDictionary(Language::Ca), None, None, None);
        assert_eq!(
            none.line.as_deref(),
            Some(
                "There is no offline dictionary for Catalan. Use Settings → Download dictionaries, \
                 or import a downloaded dictionary file through Settings → Import file…"
            )
        );
        assert_eq!(sections(&none), [None, None, None]);
    }

    #[test]
    fn an_english_article_has_no_section_of_another_language() {
        let lookup = Lookup::Article(article());
        let texts = result_texts(&lookup, Some(0), None, None);
        assert_eq!(texts.word_synonyms, None);
        assert_eq!(texts.glosses, None);
        assert_eq!(texts.senses_label, "English definitions");
        assert_eq!(
            texts.translations.as_ref().map(listed_line),
            Some(format!("{RUSSIAN_LABEL} раз, два"))
        );
        for lookup in every_lookup() {
            let texts = result_texts(&lookup, None, None, None);
            assert_eq!(texts.word_synonyms, None, "{lookup:?}");
            assert_eq!(texts.glosses, None, "{lookup:?}");
        }
    }

    #[test]
    fn a_spanish_article_is_labelled_by_its_kind_and_language() {
        let lookup = spanish();
        let texts = result_texts(&lookup, None, None, None);
        assert_eq!(texts.senses_label, "Spanish definitions");
        assert_eq!(texts.line, None);
        // The kinds not imported are named, but for the synonyms: a sense
        // has its own, so nothing is said of a synonyms index.
        assert_eq!(
            texts.translations,
            Some(Listed::Missing(
                "No Spanish-Russian dictionary is imported."
            ))
        );
        assert_eq!(texts.word_synonyms, None);
        assert_eq!(
            texts.glosses,
            Some(super::GlossTexts::Missing(
                "No Spanish-English dictionary is imported."
            ))
        );
        assert_eq!(texts.hint, Some(CHOOSE_SENSE.tr()));
        assert_eq!(
            rows(&lookup, None),
            [
                (
                    1,
                    "Empresa que ofrece servicios monetarios.".to_owned(),
                    false
                ),
                (2, "Mueble alargado para sentarse.".to_owned(), false),
            ]
        );
        // The synonyms of the chosen sense, as for English.
        let chosen = result_texts(&lookup, Some(1), None, None);
        let explained = chosen.senses[1].explained.as_ref().expect("explained");
        assert_eq!(
            explained.synonyms,
            Listed::Items {
                label: SYNONYMS_LABEL.tr(),
                items: Cow::Owned(vec!["banca".to_owned()]),
            }
        );
        assert_eq!(explained.definition, None);
        let none = result_texts(&lookup, Some(0), None, None);
        assert_eq!(
            none.senses[0]
                .explained
                .as_ref()
                .expect("explained")
                .synonyms,
            Listed::Missing(NO_SYNONYMS.tr())
        );
        // Without senses, the line says so, about Spanish.
        let bare = Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                definitions: Some(Vec::new()),
                ..Grouped::default()
            },
        };
        assert_eq!(
            result_texts(&bare, None, None, None).hint,
            Some("The dictionary has no Spanish definitions of this word.")
        );
    }

    #[test]
    fn an_english_article_keeps_its_label_and_every_other_result_has_it_too() {
        for lookup in every_lookup() {
            assert_eq!(
                result_texts(&lookup, None, None, None).senses_label,
                "English definitions",
                "{lookup:?}"
            );
        }
    }

    #[test]
    fn a_chosen_spanish_or_catalan_definition_is_sent_from_its_language() {
        for language in [Language::Es, Language::Ca] {
            let mut shown = Shown::default();
            shown.show(Some(Lookup::Grouped {
                language,
                grouped: Grouped {
                    definitions: Some(spanish_senses()),
                    ..Grouped::default()
                },
            }));
            // Nothing chosen: no action.
            assert_eq!(shown.definition_action(), (false, false));
            assert_eq!(shown.request_definition(), None);
            assert!(shown.choose(1));
            assert!(!shown.choose(2));
            assert_eq!(shown.sense(), Some(1));
            assert_eq!(shown.definition_action(), (true, true));
            let (number, request) = shown.request_definition().expect("request");
            assert_eq!(
                request,
                Request {
                    text: "Mueble alargado para sentarse.".to_owned(),
                    context: None,
                    source: language,
                    target: Language::Ru,
                    english: English::Us,
                }
            );
            assert_eq!(shown.definition_action(), (true, false));
            // A refusal stands under it and the action can be pressed again.
            assert!(shown.answer_definition(number, Online::Refused(Refusal::Network)));
            assert_eq!(shown.definition_action(), (true, true));
            let (retry, request) = shown.request_definition().expect("retry");
            assert_eq!(request.source, language);
            assert!(shown.answer_definition(retry, translated("скамья")));
        }
        // The English article still sends from English.
        let mut shown = Shown::default();
        shown.show(Some(Lookup::Article(article())));
        assert!(shown.choose(0));
        assert_eq!(shown.definition_action(), (true, true));
        let (_, request) = shown.request_definition().expect("request");
        assert_eq!(request.source, Language::En);
    }

    #[test]
    fn a_chosen_definition_is_sent_into_my_language() {
        let mut shown = Shown::default();
        shown.set_my_language(Language::En);
        shown.show(Some(Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                definitions: Some(spanish_senses()),
                english: Some(vec!["bench".to_owned()]),
                ..Grouped::default()
            },
        }));
        assert!(shown.choose(1));
        assert_eq!(shown.definition_action(), (true, true));
        let (number, request) = shown.request_definition().expect("request");
        assert_eq!(
            request,
            Request {
                text: "Mueble alargado para sentarse.".to_owned(),
                context: None,
                source: Language::Es,
                target: Language::En,
                english: English::Us,
            }
        );
        // Another my language forgets the pending one: its answer is not
        // kept, and the definition is sent into the new one.
        shown.set_my_language(Language::Ca);
        assert_eq!(shown.definition(), None);
        assert!(!shown.answer_definition(number, translated("bench")));
        let (_, request) = shown.request_definition().expect("request");
        assert_eq!(request.target, Language::Ca);
    }

    #[test]
    fn a_chosen_definition_is_sent_in_the_spelling_of_english() {
        let spanish = || {
            Some(Lookup::Grouped {
                language: Language::Es,
                grouped: Grouped {
                    definitions: Some(spanish_senses()),
                    ..Grouped::default()
                },
            })
        };
        let mut shown = Shown::default();
        shown.set_my_language(Language::En);
        shown.show(spanish());
        assert!(shown.choose(1));
        let (number, request) = shown.request_definition().expect("request");
        assert_eq!(request.english, English::Us);
        // British forgets the pending US one: its answer is not kept, and
        // the definition is sent again, British.
        shown.set_english(English::Gb);
        assert_eq!(shown.definition(), None);
        assert!(!shown.answer_definition(number, translated("bench")));
        let (number, request) = shown.request_definition().expect("request");
        assert_eq!(
            (request.target, request.english),
            (Language::En, English::Gb)
        );
        assert_eq!(addict_deepl::client::sent(&request).target_lang, "EN-GB");
        // A shown answer is forgotten too, and the same variant again
        // forgets nothing.
        assert!(shown.answer_definition(number, translated("bench")));
        shown.set_english(English::Gb);
        assert_eq!(shown.definition(), Some(&translated("bench")));
        shown.set_english(English::Us);
        assert_eq!(shown.definition(), None);

        // With Spanish mine the spelling of English forgets nothing.
        let mut shown = Shown::default();
        shown.set_my_language(Language::Es);
        shown.show(Some(Lookup::Article(article())));
        assert!(shown.choose(0));
        let (number, request) = shown.request_definition().expect("request");
        shown.set_english(English::Gb);
        assert_eq!(shown.definition(), Some(&Online::Pending));
        assert!(shown.answer_definition(number, translated("orilla")));
        assert_eq!(request.target, Language::Es);
    }

    #[test]
    fn a_definition_already_in_my_language_is_not_offered() {
        // An English gloss with English mine.
        let mut shown = Shown::default();
        shown.set_my_language(Language::En);
        shown.show(Some(Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                english: Some(vec!["bench".to_owned()]),
                ..Grouped::default()
            },
        }));
        assert!(shown.choose_gloss(0));
        assert_eq!(shown.definition_action(), (false, false));
        assert_eq!(shown.request_definition(), None);
        // An OEWN sense with English mine.
        let mut shown = Shown::default();
        shown.set_my_language(Language::En);
        shown.show(Some(Lookup::Article(article())));
        assert!(shown.choose(0));
        assert_eq!(shown.definition_action(), (false, false));
        assert_eq!(shown.request_definition(), None);
        // A Spanish sense with Spanish mine.
        let mut shown = Shown::default();
        shown.set_my_language(Language::Es);
        shown.show(Some(Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                definitions: Some(spanish_senses()),
                ..Grouped::default()
            },
        }));
        assert!(shown.choose(0));
        assert_eq!(shown.definition_action(), (false, false));
        assert_eq!(shown.request_definition(), None);
    }

    #[test]
    fn a_blank_spanish_definition_or_gloss_offers_no_action() {
        let mut shown = Shown::default();
        shown.show(Some(Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                definitions: Some(vec![Sense {
                    part_of_speech: None,
                    entries: Vec::new(),
                    definition: " \n ".to_owned(),
                    synonyms: Vec::new(),
                }]),
                english: Some(vec!["\t".to_owned()]),
                ..Grouped::default()
            },
        }));
        assert!(shown.choose(0));
        assert_eq!(shown.definition_action(), (false, false));
        assert_eq!(shown.request_definition(), None);
        assert!(shown.choose_gloss(0));
        assert_eq!(shown.definition_action(), (false, false));
        assert_eq!(shown.request_definition(), None);
        // Even with an answer at hand, a blank text has no block.
        let lookup = shown.lookup().expect("article");
        let texts = super::choice_texts(
            lookup,
            shown.choice(),
            Some(&Online::Pending),
            NO_KEY_LOCATION,
            None,
            Translating::default(),
        );
        assert_eq!(texts.gloss.expect("chosen").definition, None);
        let texts = result_texts(lookup, Some(0), Some(&Online::Pending), None);
        assert_eq!(
            texts.senses[0]
                .explained
                .as_ref()
                .expect("explained")
                .definition,
            None
        );
    }

    #[test]
    fn an_english_gloss_is_chosen_alone_and_sent_from_english() {
        for language in [Language::Es, Language::Ca] {
            let mut shown = Shown::default();
            let mut lookup = spanish_all();
            if let Lookup::Grouped {
                language: shown_language,
                ..
            } = &mut lookup
            {
                *shown_language = language;
            }
            shown.show(Some(lookup));
            assert!(!shown.choose_gloss(2));
            assert_eq!(shown.choice(), None);
            assert!(shown.choose(0));
            let (old, _) = shown.request_definition().expect("definition");
            // The gloss takes the place of the sense, and the pending
            // definition is forgotten.
            assert!(shown.choose_gloss(1));
            assert_eq!(shown.sense(), None);
            assert_eq!(shown.gloss(), Some(1));
            assert_eq!(shown.definition(), None);
            assert!(!shown.answer_definition(old, translated("stale")));
            assert_eq!(shown.definition_action(), (true, true));
            let (number, request) = shown.request_definition().expect("gloss");
            assert_eq!(
                request,
                Request {
                    text: "bench".to_owned(),
                    context: None,
                    source: Language::En,
                    target: Language::Ru,
                    english: English::Us,
                }
            );
            assert!(shown.answer_definition(number, translated("скамья")));
            let texts = super::choice_texts(
                shown.lookup().expect("article"),
                shown.choice(),
                shown.definition(),
                NO_KEY_LOCATION,
                None,
                Translating::default(),
            );
            // Under the gloss, not under a sense.
            assert!(texts.senses.iter().all(|sense| sense.explained.is_none()));
            assert_eq!(texts.hint, None);
            assert_eq!(
                texts.gloss,
                Some(super::ChosenGloss {
                    index: 1,
                    definition: Some(super::Block {
                        label: super::definition_label(Language::Ru),
                        line: "скамья".into(),
                    }),
                    no_key: false,
                })
            );
            // The same gloss again keeps its answer; a sense takes its place.
            assert!(shown.choose_gloss(1));
            assert_eq!(shown.definition(), Some(&translated("скамья")));
            assert!(shown.choose(1));
            assert_eq!(shown.gloss(), None);
            assert_eq!(shown.definition(), None);
            // A new result forgets the gloss.
            assert!(shown.choose_gloss(0));
            shown.show(Some(spanish_all()));
            assert_eq!(shown.choice(), None);
        }
    }

    #[test]
    fn a_gloss_is_chosen_only_in_an_article_that_has_it() {
        let mut shown = Shown::default();
        assert!(!shown.choose_gloss(0));
        // No English glosses index, or no gloss of the word.
        shown.show(Some(spanish()));
        assert!(!shown.choose_gloss(0));
        let mut lookup = spanish_all();
        if let Lookup::Grouped { grouped, .. } = &mut lookup {
            grouped.english = Some(Vec::new());
        }
        shown.show(Some(lookup));
        assert!(!shown.choose_gloss(0));
        for lookup in every_lookup() {
            shown.show(Some(lookup.clone()));
            assert!(!shown.choose_gloss(0), "{lookup:?}");
            assert_eq!(shown.choice(), None, "{lookup:?}");
        }
    }

    #[test]
    fn the_online_block_stands_under_a_chosen_spanish_definition() {
        let lookup = spanish_all();
        let online = translated("скамья");
        let texts = result_texts(&lookup, Some(1), Some(&online), None);
        let explained = texts.senses[1].explained.as_ref().expect("explained");
        assert_eq!(
            explained.definition,
            Some(super::Block {
                label: super::definition_label(Language::Ru),
                line: "скамья".into(),
            })
        );
        assert!(texts.senses[0].explained.is_none());
        assert_eq!(texts.gloss, None);
        assert_eq!(
            super::definition_label(Language::Ru),
            "Online, this definition in Russian:"
        );
    }

    #[test]
    fn the_line_of_the_indexes_does_not_change_with_the_spanish_index() {
        for definitions in STATES {
            for translations in STATES {
                let english = Indexes {
                    definitions,
                    translations,
                    ..Indexes::MISSING
                };
                for spanish in STATES {
                    assert_eq!(
                        indexes_text(Indexes { spanish, ..english }, Language::Ru),
                        indexes_text(english, Language::Ru),
                        "{english:?} {spanish:?}"
                    );
                }
            }
        }
    }

    fn not_bound(detail: &str) -> Binding {
        Binding::NotBound {
            detail: detail.to_owned(),
        }
    }

    /// One state of each kind. No wildcard arm: a new state does not compile
    /// here until it is listed.
    fn every_binding() -> Vec<Binding> {
        let all = vec![
            Binding::Attempting,
            Binding::Bound,
            not_bound("binding the shortcut: some portal text"),
        ];
        for binding in &all {
            match binding {
                Binding::Attempting | Binding::Bound | Binding::NotBound { .. } => {}
            }
        }
        all
    }

    #[test]
    fn only_a_bound_shortcut_has_no_row() {
        for binding in every_binding() {
            assert_eq!(
                binding_texts(&binding).is_none(),
                binding == Binding::Bound,
                "{binding:?}"
            );
        }
    }

    #[test]
    fn a_shown_row_is_never_empty() {
        for binding in every_binding() {
            if let Some(row) = binding_texts(&binding) {
                assert!(!row.text.trim().is_empty(), "{binding:?}");
                assert!(
                    row.detail.is_none_or(|detail| !detail.trim().is_empty()),
                    "{binding:?}"
                );
            }
        }
        // A blank message leaves the row with its own line only.
        let blank = not_bound(" ");
        let row = binding_texts(&blank).expect("row");
        assert!(!row.text.trim().is_empty());
        assert_eq!(row.detail, None);
    }

    #[test]
    fn the_not_bound_line_names_no_cause() {
        // Whatever the worker said, the window's own line stays the same.
        let lines: Vec<_> = [
            "binding the shortcut: cancelled",
            "binding the shortcut: no result within 60s",
            "session bus: I/O error",
        ]
        .into_iter()
        .map(|detail| binding_texts(&not_bound(detail)).expect("row").text)
        .collect();
        assert!(lines.iter().all(|line| *line == lines[0]));
        let lowered = lines[0].to_lowercase();
        for cause in [
            "cancel",
            "dismiss",
            "denied",
            "refus",
            "reject",
            "declin",
            "clos",
            "time",
            "limit",
            "portal",
            "error",
            "fail",
            "unavailable",
            "because",
            "you ",
        ] {
            assert!(!lowered.contains(cause), "{cause:?} in {:?}", lines[0]);
        }
        assert!(lowered.contains("not bound"));
    }

    #[test]
    fn the_detail_is_the_worker_message_as_given() {
        let message = "binding the shortcut: Portal request failed: Other";
        let binding = not_bound(message);
        let row = binding_texts(&binding).expect("row");
        assert_eq!(row.detail, Some(message));
    }

    #[test]
    fn an_attempt_and_a_failure_differ() {
        let attempt = binding_texts(&Binding::Attempting).expect("row");
        let binding = not_bound("x: y");
        let failure = binding_texts(&binding).expect("row");
        assert_ne!(attempt.text, failure.text);
        assert_eq!(attempt.detail, None);
        // Retry cannot start a second attempt while one runs.
        assert!(!attempt.retry);
        assert!(failure.retry);
    }

    /// The states of one kind over `sources`. No wildcard arm: a new state
    /// does not compile here until it is listed.
    fn same_kind(state: WindowState, sources: &[Source]) -> Vec<WindowState> {
        let with = |build: fn(Source) -> WindowState| sources.iter().copied().map(build).collect();
        match state {
            WindowState::Empty => vec![WindowState::Empty],
            WindowState::Waiting { .. } => with(|source| WindowState::Waiting { source }),
            WindowState::Dictionary { .. } => with(|source| WindowState::Dictionary { source }),
            WindowState::Contextual { .. } => with(|source| WindowState::Contextual { source }),
        }
    }

    /// One state of each kind; `same_kind` spreads them over the sources.
    const KINDS: [WindowState; 4] = [
        WindowState::Empty,
        WindowState::Waiting {
            source: Source::Manual,
        },
        WindowState::Dictionary {
            source: Source::Manual,
        },
        WindowState::Contextual {
            source: Source::Manual,
        },
    ];

    fn every_state() -> Vec<WindowState> {
        KINDS
            .into_iter()
            .flat_map(|kind| same_kind(kind, &Source::ALL))
            .collect()
    }

    #[test]
    fn every_state_is_covered() {
        assert_eq!(every_state().len(), 1 + 3 * Source::ALL.len());
    }

    #[test]
    fn both_texts_are_never_empty() {
        for state in every_state() {
            let texts = texts(state, Source::Manual);
            assert!(!texts.source.trim().is_empty(), "{state:?}");
            assert!(!texts.status.trim().is_empty(), "{state:?}");
        }
    }

    #[test]
    fn each_source_has_its_own_label() {
        for kind in &KINDS[1..] {
            let labels: Vec<_> = same_kind(*kind, &Source::ALL)
                .into_iter()
                .map(|state| texts(state, Source::Manual).source)
                .collect();
            for (index, label) in labels.iter().enumerate() {
                assert!(!labels[..index].contains(label), "{kind:?}: {label}");
            }
        }
    }

    #[test]
    fn the_source_label_does_not_depend_on_the_state() {
        for source in Source::ALL {
            let labels: Vec<_> = KINDS[1..]
                .iter()
                .flat_map(|kind| same_kind(*kind, &[source]))
                .map(|state| texts(state, Source::Manual).source)
                .collect();
            assert!(labels.iter().all(|label| *label == labels[0]), "{source:?}");
        }
        assert_eq!(
            texts(WindowState::Empty, Source::Clipboard).source,
            "selection or clipboard"
        );
        assert_eq!(
            texts(WindowState::Empty, Source::Copied).source,
            "clipboard"
        );
    }

    #[test]
    fn waiting_status_differs_from_the_other_statuses() {
        for source in Source::ALL {
            let waiting = texts(WindowState::Waiting { source }, Source::Manual).status;
            for state in every_state() {
                if !matches!(state, WindowState::Waiting { .. }) {
                    assert_ne!(texts(state, Source::Manual).status, waiting, "{state:?}");
                }
            }
        }
    }

    #[test]
    fn empty_names_the_source_of_the_text() {
        let empty = texts(WindowState::Empty, Source::Ocr);
        assert_eq!(empty.source, "screen capture (OCR)");
        assert_eq!(empty.status, "waiting for input");
    }

    #[test]
    fn empty_asks_for_manual_input() {
        let empty = texts(WindowState::Empty, Source::Manual);
        assert_eq!(empty.source, "manual input");
        assert_eq!(empty.status, "waiting for input");
        assert_eq!(
            empty.source,
            texts(
                WindowState::Waiting {
                    source: Source::Manual,
                },
                Source::Manual,
            )
            .source
        );
    }
    #[test]
    fn refusal_lines_are_distinct_and_name_the_key_file() {
        let refusals = [
            Refusal::Key,
            Refusal::UnreadableKey,
            Refusal::UnsafeKey,
            Refusal::RejectedKey,
            Refusal::Network,
            Refusal::Quota,
            Refusal::UnsupportedLanguage,
            Refusal::TimedOut,
            Refusal::Other,
        ];
        let hint = "Open Settings to configure the key.";
        let path = std::path::Path::new("/config/<key>&/deepl.key");
        let mut shown = definition_shown();
        shown.choose(0);
        let mut lines = std::collections::BTreeSet::new();
        for refusal in refusals {
            let online = Online::Refused(refusal);
            let texts = OnlineTexts {
                lone: Some(&online),
                ..OnlineTexts::default()
            };
            let line = |location| {
                let rows = super::online_rows(&texts, location, Language::Ru);
                let choice = super::choice_texts(
                    shown.lookup().expect("article"),
                    shown.choice(),
                    Some(&online),
                    location,
                    None,
                    shown.translating(),
                );
                let definition = choice.senses[0]
                    .explained
                    .as_ref()
                    .and_then(|explanation| explanation.definition.as_ref())
                    .expect("online definition");
                assert_eq!(definition.line, rows[0].line);
                rows.into_iter()
                    .next()
                    .expect("online row")
                    .line
                    .into_owned()
            };
            let without_path = line(KeyLocation::Hint(hint));
            let with_path = line(KeyLocation::File(path));
            if matches!(
                refusal,
                Refusal::Key | Refusal::UnreadableKey | Refusal::UnsafeKey | Refusal::RejectedKey
            ) {
                let prefix = without_path.strip_suffix(hint).expect("caller hint");
                assert_eq!(with_path, format!("{prefix}Key file: {}", path.display()));
            } else {
                assert_eq!(without_path, with_path);
                assert!(!without_path.contains(hint));
            }
            assert!(lines.insert(without_path.clone()), "{without_path}");
        }
    }

    #[test]
    fn every_selection_failure_says_that_nothing_is_selected() {
        for failure in [
            Ended::Shell(SelectionFailure::NoPermission),
            Ended::Shell(SelectionFailure::WrongApp),
            Ended::Shell(SelectionFailure::CopyUnverified),
            Ended::Shell(SelectionFailure::Unavailable),
            Ended::Shell(SelectionFailure::Cancelled),
            Ended::DeadlinePassed,
            Ended::Unfinished,
        ] {
            assert_eq!(
                super::selection_failure_text(&failure),
                NOTHING_SELECTED_TEXT.tr()
            );
        }
    }

    #[test]
    fn a_too_long_text_names_where_it_was_and_its_length() {
        assert_eq!(
            too_long_text(Held::Selection, 1234, 1000),
            "The selected text is too long (1234 characters; the limit is 1000). \
             Select one sentence, or type it."
        );
        assert_eq!(
            too_long_text(Held::Clipboard, 54828, 1000),
            "The copied text is too long (54828 characters; the limit is 1000). \
             Copy one sentence, or type it."
        );
    }

    mod metadata {
        use addict_core::{
            dictionary::{
                Article, Audio, EntryIdentity, LexicalEntry, PartOfSpeech, Pronunciation, Sense,
            },
            translation::Source as Language,
        };
        use addict_dictionary::lookup::Grouped;

        use super::super::{Lookup, PronunciationText, pos_label, result_texts};

        fn identity(headword: &str, id: &str) -> EntryIdentity {
            EntryIdentity {
                source: "test".to_owned(),
                headword: headword.to_owned(),
                id: id.to_owned(),
            }
        }

        fn ipa(text: &str, labels: &[&str]) -> Pronunciation {
            Pronunciation {
                text: Some(text.to_owned()),
                notation: Some("IPA".to_owned()),
                labels: labels.iter().map(|label| (*label).to_owned()).collect(),
                ..Pronunciation::default()
            }
        }

        fn audio(url: &str, format: &str) -> Audio {
            Audio {
                url: url.to_owned(),
                format: Some(format.to_owned()),
            }
        }

        fn sense(pos: Option<&str>, entries: &[EntryIdentity], definition: &str) -> Sense {
            Sense {
                part_of_speech: pos.and_then(PartOfSpeech::from_label),
                entries: entries.to_vec(),
                definition: definition.to_owned(),
                synonyms: Vec::new(),
            }
        }

        fn entry(
            identity: EntryIdentity,
            pos: Option<&str>,
            pronunciations: Vec<Pronunciation>,
        ) -> LexicalEntry {
            LexicalEntry {
                identity,
                part_of_speech: pos.and_then(PartOfSpeech::from_label),
                pronunciations,
            }
        }

        /// `lead` as OEWN gives it: a noun and a verb entry, each with US
        /// and GB IPA, the GB one shared, and no recording.
        fn lead() -> Lookup {
            let (noun, verb) = (identity("lead", "n"), identity("lead", "v"));
            Lookup::Article(Article {
                entries: vec![
                    entry(
                        noun.clone(),
                        Some("n"),
                        vec![ipa("lɛd", &["US"]), ipa("lɛd", &["GB"])],
                    ),
                    entry(
                        verb.clone(),
                        Some("v"),
                        vec![ipa("liːd", &["US"]), ipa("lɛd", &["GB"])],
                    ),
                ],
                sense_metadata: Vec::new(),
                senses: vec![
                    sense(Some("n"), &[noun], "a soft heavy metal"),
                    sense(None, &[verb], "take somebody somewhere"),
                ],
                translations: Vec::new(),
            })
        }

        fn grouped(entries: Vec<LexicalEntry>, senses: Vec<Sense>) -> Lookup {
            Lookup::Grouped {
                language: Language::Es,
                grouped: Grouped {
                    entries,
                    definitions: Some(senses),
                    ..Grouped::default()
                },
            }
        }

        #[test]
        fn every_sense_of_an_english_word_has_its_part_of_speech() {
            let lookup = lead();
            let texts = result_texts(&lookup, None, None, None);
            let pos: Vec<_> = texts.senses.iter().map(|sense| sense.pos).collect();
            assert_eq!(pos, [Some("noun"), Some("verb")]);
            assert_eq!(
                texts.pronunciations,
                [
                    PronunciationText {
                        headword: "lead",
                        transcription: Some("lɛd"),
                        labels: vec!["US"],
                        audio: None,
                    },
                    PronunciationText {
                        headword: "lead",
                        transcription: Some("lɛd"),
                        labels: vec!["GB"],
                        audio: None,
                    },
                    PronunciationText {
                        headword: "lead",
                        transcription: Some("liːd"),
                        labels: vec!["US"],
                        audio: None,
                    },
                ]
            );
            assert_eq!(texts.pronunciations[0].prefix("Lead"), None);
        }

        #[test]
        fn a_sense_takes_the_part_of_speech_its_entries_agree_on() {
            let (a, b) = (identity("x", "a"), identity("x", "b"));
            let lookup = grouped(
                vec![
                    entry(a.clone(), Some("noun"), Vec::new()),
                    entry(b.clone(), Some("verb"), Vec::new()),
                    entry(identity("x", "c"), Some("n"), Vec::new()),
                ],
                vec![
                    sense(None, std::slice::from_ref(&a), "one"),
                    sense(None, &[a.clone(), b], "two"),
                    sense(None, &[a, identity("x", "c")], "three"),
                    sense(None, &[], "four"),
                ],
            );
            let texts = result_texts(&lookup, None, None, None);
            let pos: Vec<_> = texts.senses.iter().map(|sense| sense.pos).collect();
            assert_eq!(pos, [Some("noun"), None, Some("noun"), None]);
        }

        #[test]
        fn a_recording_is_played_ogg_first_and_a_record_may_have_no_text() {
            let gracias = identity("gracias", "1");
            let lookup = grouped(
                vec![entry(
                    gracias.clone(),
                    Some("intj"),
                    vec![
                        Pronunciation {
                            audio: vec![
                                audio("https://example.org/Gracias.mp3", "mp3"),
                                audio("https://example.org/Gracias.ogg", "ogg"),
                            ],
                            ..ipa("/ˈɡɾa.θjas/", &["Spain"])
                        },
                        Pronunciation {
                            labels: vec!["Mexico".to_owned()],
                            audio: vec![audio("https://example.org/Gracias-mx.mp3", "mp3")],
                            ..Pronunciation::default()
                        },
                    ],
                )],
                vec![sense(None, &[gracias], "agradecimiento")],
            );
            let texts = result_texts(&lookup, None, None, None);
            assert_eq!(texts.senses[0].pos, Some("interjection"));
            assert_eq!(
                texts.pronunciations,
                [
                    PronunciationText {
                        headword: "gracias",
                        transcription: Some("/ˈɡɾa.θjas/"),
                        labels: vec!["Spain"],
                        audio: Some("https://example.org/Gracias.ogg"),
                    },
                    PronunciationText {
                        headword: "gracias",
                        transcription: None,
                        labels: vec!["Mexico"],
                        audio: Some("https://example.org/Gracias-mx.mp3"),
                    },
                ]
            );
        }

        #[test]
        fn the_pronunciation_of_a_verb_form_names_its_lemma() {
            let hablar = identity("hablar", "1");
            let lookup = grouped(
                vec![entry(
                    hablar.clone(),
                    Some("verb"),
                    vec![ipa("/aˈblaɾ/", &[])],
                )],
                vec![sense(None, &[hablar], "expresarse con palabras")],
            );
            let texts = result_texts(&lookup, None, None, None);
            assert_eq!(texts.pronunciations[0].prefix("hablo"), Some("hablar"));
            assert_eq!(texts.pronunciations[0].prefix(" Hablar "), None);
            assert!(texts.pronunciations[0].labels.is_empty());
        }

        #[test]
        fn an_article_without_metadata_is_as_before() {
            let lookup = Lookup::Article(super::article());
            let texts = result_texts(&lookup, None, None, None);
            assert!(texts.pronunciations.is_empty());
            assert!(texts.senses.iter().all(|sense| sense.pos.is_none()));
            assert!(
                result_texts(&super::spanish(), None, None, None)
                    .pronunciations
                    .is_empty()
            );
        }

        #[test]
        fn every_variant_is_kept_in_source_order_and_dropped_once_repeated() {
            let parlament = identity("parlament", "1");
            let variants: Vec<_> = (1..=10).map(|n| ipa(&format!("v{n}"), &[])).collect();
            let mut repeated = variants.clone();
            repeated.push(ipa("v3", &[]));
            repeated.push(Pronunciation {
                notation: Some("enPR".to_owned()),
                ..ipa("v3", &[])
            });
            let lookup = grouped(
                vec![entry(parlament.clone(), Some("nom"), repeated)],
                vec![sense(None, &[parlament], "assemblea")],
            );
            let texts = result_texts(&lookup, None, None, None);
            let shown: Vec<_> = texts
                .pronunciations
                .iter()
                .map(|text| (text.transcription.unwrap(), text.labels.clone()))
                .collect();
            let mut expected: Vec<_> = (1..=10)
                .map(|n| (format!("v{n}"), Vec::<&str>::new()))
                .collect();
            expected.push(("v3".to_owned(), vec!["enPR"]));
            assert_eq!(
                shown,
                expected
                    .iter()
                    .map(|(text, labels)| (text.as_str(), labels.clone()))
                    .collect::<Vec<_>>()
            );
        }

        #[test]
        fn a_transcription_written_with_brackets_or_syllable_dots_is_one_row() {
            let (crushing, crush) = (identity("crushing", "1"), identity("crush", "2"));
            let bare = |text: &str| Pronunciation {
                text: Some(text.to_owned()),
                ..Pronunciation::default()
            };
            let lookup = grouped(
                vec![
                    entry(crushing.clone(), None, vec![bare("ˈkʌʃɪŋ")]),
                    entry(crush.clone(), None, vec![bare("kʌʃ")]),
                    entry(
                        crushing.clone(),
                        None,
                        vec![Pronunciation {
                            audio: vec![audio("https://example.org/crushing.ogg", "ogg")],
                            ..ipa("/ˈkʌ.ʃɪŋ/", &[])
                        }],
                    ),
                    entry(
                        crush.clone(),
                        None,
                        vec![ipa("/kʌʃ/", &[]), ipa("[kʌʃ]", &[]), ipa("[kʰʌʃ]", &[])],
                    ),
                ],
                vec![sense(None, &[crushing, crush], "pressing hard")],
            );
            let texts = result_texts(&lookup, None, None, None);
            let rows: Vec<_> = texts
                .pronunciations
                .iter()
                .map(|text| (text.headword, text.transcription, text.audio))
                .collect();
            assert_eq!(
                rows,
                [
                    (
                        "crushing",
                        Some("ˈkʌʃɪŋ"),
                        Some("https://example.org/crushing.ogg")
                    ),
                    ("crush", Some("kʌʃ"), None),
                    ("crush", Some("[kʰʌʃ]"), None),
                ]
            );
        }

        #[test]
        fn the_rows_of_a_headword_stand_together_in_source_order() {
            let (paga, pagar, pago) = (
                identity("paga", "1"),
                identity("pagar", "2"),
                identity("pago", "3"),
            );
            let lookup = grouped(
                vec![
                    entry(paga.clone(), None, vec![ipa("[ˈpaɣa]", &[])]),
                    entry(pagar.clone(), None, vec![ipa("[paˈɣaɾ]", &[])]),
                    entry(pago.clone(), None, vec![ipa("[ˈpaɣo]", &[])]),
                    entry(paga.clone(), None, vec![ipa("/ˈpaga/", &[])]),
                    entry(pagar.clone(), None, vec![ipa("/paˈgar/", &[])]),
                    entry(pago.clone(), None, vec![ipa("/ˈpago/", &[])]),
                ],
                vec![sense(None, &[paga, pagar, pago], "pagar")],
            );
            let texts = result_texts(&lookup, None, None, None);
            let rows: Vec<_> = texts
                .pronunciations
                .iter()
                .map(|text| (text.headword, text.transcription.unwrap()))
                .collect();
            assert_eq!(
                rows,
                [
                    ("paga", "[ˈpaɣa]"),
                    ("paga", "/ˈpaga/"),
                    ("pagar", "[paˈɣaɾ]"),
                    ("pagar", "/paˈgar/"),
                    ("pago", "[ˈpaɣo]"),
                    ("pago", "/ˈpago/"),
                ]
            );
        }

        #[test]
        fn a_transcription_without_labels_gives_way_to_the_same_one_with_labels() {
            let (tancat, tancar) = (identity("tancat", "1"), identity("tancar", "2"));
            let lookup = grouped(
                vec![
                    entry(
                        tancat.clone(),
                        None,
                        vec![
                            Pronunciation {
                                audio: vec![audio("https://example.org/tancat.ogg", "ogg")],
                                ..ipa("/taŋˈkat/", &[])
                            },
                            ipa("/təŋˈkat/", &[]),
                        ],
                    ),
                    entry(
                        tancar.clone(),
                        None,
                        vec![ipa("/taŋˈkar/", &[]), ipa("/taŋˈka/", &[])],
                    ),
                    entry(
                        tancat.clone(),
                        None,
                        vec![
                            ipa("[təŋˈkat]", &["Balearic", "Central"]),
                            ipa("[taŋˈkat]", &["Valencia"]),
                        ],
                    ),
                    entry(
                        tancar.clone(),
                        None,
                        vec![
                            ipa("[taŋˈkaɾ]", &["Valencia"]),
                            ipa("[taŋˈka]", &["Northwestern"]),
                        ],
                    ),
                    // Another headword's labels are not this one's.
                    entry(
                        identity("tanca", "3"),
                        None,
                        vec![ipa("[taŋˈkat]", &["Valencia"])],
                    ),
                ],
                vec![sense(None, &[tancat, tancar], "tancar")],
            );
            let texts = result_texts(&lookup, None, None, None);
            let rows: Vec<_> = texts
                .pronunciations
                .iter()
                .map(|text| {
                    (
                        text.headword,
                        text.transcription.unwrap(),
                        text.labels.clone(),
                        text.audio,
                    )
                })
                .collect();
            assert_eq!(
                rows,
                [
                    ("tancat", "[təŋˈkat]", vec!["Balearic", "Central"], None),
                    (
                        "tancat",
                        "[taŋˈkat]",
                        vec!["Valencia"],
                        Some("https://example.org/tancat.ogg")
                    ),
                    ("tancar", "/taŋˈkar/", vec![], None),
                    ("tancar", "[taŋˈkaɾ]", vec!["Valencia"], None),
                    ("tancar", "[taŋˈka]", vec!["Northwestern"], None),
                    ("tanca", "[taŋˈkat]", vec!["Valencia"], None),
                ]
            );
        }

        #[test]
        fn distinct_recordings_and_headwords_keep_their_rows() {
            let (parlar, parla) = (identity("parlar", "1"), identity("parla", "2"));
            let recording = |url: &str| Pronunciation {
                audio: vec![audio(url, "ogg")],
                ..Pronunciation::default()
            };
            let lookup = grouped(
                vec![
                    entry(
                        parlar.clone(),
                        None,
                        vec![
                            recording("https://example.org/a.ogg"),
                            recording("https://example.org/b.ogg"),
                            recording("https://example.org/a.ogg"),
                            ipa("/parˈla/", &[]),
                        ],
                    ),
                    entry(parla.clone(), None, vec![ipa("/parˈla/", &[])]),
                ],
                vec![sense(None, &[parlar, parla], "dir")],
            );
            let texts = result_texts(&lookup, None, None, None);
            let rows: Vec<_> = texts
                .pronunciations
                .iter()
                .map(|text| (text.prefix("parlar"), text.transcription, text.audio))
                .collect();
            assert_eq!(
                rows,
                [
                    (None, None, Some("https://example.org/a.ogg")),
                    (None, None, Some("https://example.org/b.ogg")),
                    (None, Some("/parˈla/"), None),
                    (Some("parla"), Some("/parˈla/"), None),
                ]
            );
        }

        #[test]
        fn an_unknown_part_of_speech_is_shown_as_written() {
            let pos = PartOfSpeech::from_label(" sustantivo femenino ").unwrap();
            assert_eq!(pos_label(&pos), "sustantivo femenino");
            let known = PartOfSpeech::from_label("adjective_satellite").unwrap();
            assert_eq!(pos_label(&known), "adjective");
            let lookup = grouped(
                Vec::new(),
                vec![sense(Some("sustantivo femenino"), &[], "casa")],
            );
            let texts = result_texts(&lookup, None, None, None);
            assert_eq!(texts.senses[0].pos, Some("sustantivo femenino"));
        }
    }

    /// The texts of `lookup` for `my` language mine and `pressed` pressed,
    /// with nothing chosen.
    fn for_pair(lookup: &Lookup, my: Language, pressed: Language) -> ResultTexts<'_> {
        super::choice_texts(
            lookup,
            None,
            None,
            NO_KEY_LOCATION,
            None,
            Translating { my, pressed },
        )
    }

    /// Whether `text` has a Cyrillic letter.
    fn cyrillic(text: &str) -> bool {
        text.chars()
            .any(|letter| ('\u{0400}'..='\u{04ff}').contains(&letter))
    }

    /// Everything the translations row and the glosses of `texts` say, as
    /// one text.
    fn translations_and_glosses(texts: &ResultTexts<'_>) -> String {
        let row = match &texts.translations {
            Some(Listed::Items { label, items }) => format!("{label} {}", items.join(", ")),
            Some(Listed::Missing(line)) => (*line).to_owned(),
            None => String::new(),
        };
        let glosses = texts
            .glosses
            .as_ref()
            .map_or_else(String::new, super::GlossTexts::line);
        format!("{row}\n{glosses}")
    }

    #[test]
    fn the_target_is_my_language_unless_the_word_is_in_it() {
        for my in Language::ALL {
            for pressed in Language::ALL {
                let translating = Translating { my, pressed };
                for answered in Language::ALL {
                    let expected = if answered == my { pressed } else { my };
                    assert_eq!(translating.target(answered), expected);
                }
            }
        }
        // Russian mine: a word read in a language beside Russian is
        // translated into Russian whatever is pressed.
        for pressed in Language::ALL {
            let translating = Translating {
                my: Language::Ru,
                pressed,
            };
            for answered in [Language::En, Language::Es, Language::Ca] {
                assert_eq!(translating.target(answered), Language::Ru);
            }
        }
        assert_eq!(
            Translating::default(),
            Translating {
                my: Language::Ru,
                pressed: Language::Ru,
            }
        );
        assert_eq!(Shown::default().translating(), Translating::default());
    }

    #[test]
    fn a_spanish_word_for_english_mine_has_its_glosses_and_no_russian() {
        // As the indexes give it with English mine: no Russian asked.
        let Lookup::Grouped { grouped, .. } = spanish_all() else {
            panic!("spanish_all is grouped");
        };
        let asked = Lookup::Grouped {
            language: Language::Es,
            grouped: Grouped {
                translations: Vec::new(),
                ..grouped
            },
        };
        // And one looked up with Russian mine before, still shown.
        for lookup in [asked, spanish_all()] {
            let texts = for_pair(&lookup, Language::En, Language::Es);
            assert_eq!(
                texts.translations,
                Some(Listed::Missing(
                    "No Spanish-English dictionary is imported."
                ))
            );
            let said = translations_and_glosses(&texts);
            assert!(said.contains("bench"), "{said}");
            assert!(!cyrillic(&said), "{said}");
            assert!(!said.contains("Russian"), "{said}");
            assert_eq!(texts.senses.len(), 2);
            assert!(texts.word_synonyms.is_some());
            // The top card has no Russian either.
            let language = Translating {
                my: Language::En,
                pressed: Language::Es,
            }
            .answer_language(Some(&lookup));
            assert_eq!(language, Language::En);
            assert_eq!(
                super::answer_texts(texts.translations.as_ref(), &[], language)
                    .and_then(|answer| answer.missing),
                Some("No Spanish-English dictionary is imported.")
            );
        }
    }

    #[test]
    fn an_unimported_pair_names_the_dictionary() {
        let english = Lookup::Article(article());
        let catalan = || match spanish_all() {
            Lookup::Grouped { grouped, .. } => Lookup::Grouped {
                language: Language::Ca,
                grouped,
            },
            other => other,
        };
        for (lookup, my, pressed, line) in [
            // A Catalan word, Spanish mine.
            (
                catalan(),
                Language::Es,
                Language::Ca,
                "No Catalan-Spanish dictionary is imported.",
            ),
            // An English word, Spanish mine.
            (
                english.clone(),
                Language::Es,
                Language::En,
                "No English-Spanish dictionary is imported (wikdict-en-es.index).",
            ),
            // An English word, English mine: into the pressed language.
            (
                english.clone(),
                Language::En,
                Language::Es,
                "No English-Spanish dictionary is imported (wikdict-en-es.index).",
            ),
            // A word of my language found by the fallback.
            (
                catalan(),
                Language::Ca,
                Language::Es,
                "No Catalan-Spanish dictionary is imported.",
            ),
        ] {
            let texts = for_pair(&lookup, my, pressed);
            assert_eq!(texts.translations, Some(Listed::Missing(line)), "{line}");
            let said = translations_and_glosses(&texts);
            assert!(!cyrillic(&said), "{said}");
            assert!(!said.contains("Russian"), "{said}");
            // The rest of the article is as for Russian mine, but for the
            // gloss hint, which names my language.
            let russian = for_pair(&lookup, Language::Ru, pressed);
            fn unhinted(texts: ResultTexts<'_>) -> ResultTexts<'_> {
                ResultTexts {
                    translations: None,
                    glosses: texts.glosses.map(|glosses| match glosses {
                        super::GlossTexts::Glosses(glosses) => {
                            super::GlossTexts::Glosses(super::Glosses {
                                hint: "",
                                ..glosses
                            })
                        }
                        missing @ super::GlossTexts::Missing(_) => missing,
                    }),
                    ..texts
                }
            }
            assert_eq!(unhinted(texts.clone()), unhinted(russian));
            // The top card names the target, not Russian.
            let language = Translating { my, pressed }.answer_language(Some(&lookup));
            let answer =
                super::answer_texts(texts.translations.as_ref(), &[], language).expect("an answer");
            assert_eq!(answer.missing, Some(line));
            assert!(!answer.label.contains("Russian"), "{}", answer.label);
            assert!(answer.pills.is_empty());
        }
        // The English glosses keep their own label with Catalan mine.
        let lookup = spanish_all();
        let texts = for_pair(&lookup, Language::Ca, Language::Es);
        assert!(translations_and_glosses(&texts).contains("bench"));
    }

    /// `banco` of [`spanish_all`] with the Catalan translations `catalan`
    /// beside the Russian ones; `None` when no Spanish-Catalan index was
    /// asked.
    fn spanish_with_catalan(catalan: Option<&[&str]>) -> Lookup {
        let Lookup::Grouped { language, grouped } = spanish_all() else {
            panic!("spanish_all is grouped");
        };
        let mut translations = grouped.translations.clone();
        if let Some(catalan) = catalan {
            let catalan = catalan.iter().map(|text| (*text).to_owned()).collect();
            translations.insert(0, (Language::Ca, catalan));
        }
        Lookup::Grouped {
            language,
            grouped: Grouped {
                translations,
                ..grouped
            },
        }
    }

    #[test]
    fn a_spanish_word_for_catalan_mine_has_its_catalan_translations() {
        // Tracer: the es-ca index gives `gos`.
        let lookup = spanish_with_catalan(Some(&["gos"]));
        let texts = for_pair(&lookup, Language::Ca, Language::Es);
        assert_eq!(
            texts.translations,
            Some(Listed::Items {
                label: "Catalan, for the word as a whole:",
                items: Cow::Owned(vec!["gos".to_owned()]),
            })
        );
        let said = translations_and_glosses(&texts);
        assert!(
            said.starts_with("Catalan, for the word as a whole: gos\n"),
            "{said}"
        );
        assert!(!cyrillic(&said), "{said}");
        // The article itself is as for Russian mine.
        assert_eq!(texts.senses.len(), 2);
        assert!(texts.word_synonyms.is_some());
        // The top card names Catalan.
        let language = Translating {
            my: Language::Ca,
            pressed: Language::Es,
        }
        .answer_language(Some(&lookup));
        let answer =
            super::answer_texts(texts.translations.as_ref(), &[], language).expect("an answer");
        assert_eq!(answer.label, "Catalan, for the word as a whole");

        // The pair has a source, but no index of it is imported.
        let not_imported = spanish_with_catalan(None);
        let texts = for_pair(&not_imported, Language::Ca, Language::Es);
        assert_eq!(
            texts.translations,
            Some(Listed::Missing(
                "No Spanish-Catalan dictionary is imported."
            ))
        );
        assert_eq!(texts.senses.len(), 2);

        // The index is imported and has no entry for the word.
        let no_entry = spanish_with_catalan(Some(&[]));
        let texts = for_pair(&no_entry, Language::Ca, Language::Es);
        assert_eq!(
            texts.translations,
            Some(Listed::Missing(
                "The dictionary has no Catalan translation of this word."
            ))
        );
    }

    #[test]
    fn a_word_of_my_language_shows_its_translations_into_the_pressed_language() {
        let lookup = spanish_with_catalan(Some(&["gos"]));
        let texts = for_pair(&lookup, Language::Es, Language::Ca);
        assert_eq!(
            translations_and_glosses(&texts).lines().next(),
            Some("Catalan, for the word as a whole: gos")
        );
        assert_eq!(texts.senses.len(), 2);
    }

    #[test]
    fn catalan_translations_change_nothing_for_russian_or_english_mine() {
        let lookup = spanish_with_catalan(Some(&["banc"]));
        // Russian mine: exactly as 0.3.0, the Catalan entry unseen.
        let texts = for_pair(&lookup, Language::Ru, Language::Es);
        assert_eq!(
            translations_and_glosses(&texts).lines().next(),
            Some(format!("{RUSSIAN_LABEL} банк, скамейка").as_str())
        );
        let russian_only = spanish_all();
        assert_eq!(texts, for_pair(&russian_only, Language::Ru, Language::Es));
        assert_eq!(texts, result_texts(&russian_only, None, None, None));
        // English mine: the glosses and the English translation row.
        let texts = for_pair(&lookup, Language::En, Language::Es);
        assert_eq!(
            texts.translations,
            Some(Listed::Missing(
                "No Spanish-English dictionary is imported."
            ))
        );
        assert!(!translations_and_glosses(&texts).contains("banc,"));
    }

    #[test]
    fn the_translation_lines_of_russian_read_as_in_0_3_0() {
        assert_eq!(super::translations_label(Language::Ru), RUSSIAN_LABEL);
        assert_eq!(super::no_translation(Language::Ru), NO_TRANSLATION);
        assert_eq!(
            super::missing_pair(Language::Es, Language::Ru),
            "No Spanish-Russian dictionary is imported."
        );
        assert_eq!(
            super::missing_pair(Language::Ca, Language::Ru),
            "No Catalan-Russian dictionary is imported."
        );
        assert_eq!(
            super::missing_pair(Language::En, Language::Ru),
            "No English-Russian dictionary is imported."
        );
    }

    #[test]
    fn with_russian_mine_the_texts_are_as_before() {
        let lookups = [
            Lookup::Article(article()),
            spanish_all(),
            spanish(),
            Lookup::FromRussian {
                language: Language::Es,
                translations: vec!["perro".to_owned()],
            },
        ];
        for lookup in &lookups {
            for pressed in Language::ALL {
                assert_eq!(
                    for_pair(lookup, Language::Ru, pressed),
                    result_texts(lookup, None, None, None),
                    "{lookup:?} {pressed:?}"
                );
                assert_eq!(
                    Translating {
                        my: Language::Ru,
                        pressed,
                    }
                    .answer_language(Some(lookup)),
                    if let Lookup::FromRussian { language, .. } = lookup {
                        *language
                    } else {
                        Language::Ru
                    }
                );
            }
        }
        let english = Lookup::Article(article());
        let texts = for_pair(&english, Language::Ru, Language::Es);
        assert_eq!(
            texts.translations,
            Some(Listed::Items {
                label: RUSSIAN_LABEL,
                items: Cow::Owned(vec!["раз".to_owned(), "два".to_owned()]),
            })
        );
        // The answer without the dictionary's label is still Russian's.
        let rows = [super::OnlineRow {
            label: Cow::Borrowed(ONLINE_SENTENCE_LABEL.tr()),
            line: Cow::Borrowed("Я сидел на берегу."),
            state: OnlineState::Translated,
            word: false,
            kind: super::OnlineKind::Sentence,
            no_key: false,
        }];
        let answer = super::answer_texts(None, &rows, Language::Ru).expect("an answer");
        assert_eq!(answer.label, RUSSIAN_LABEL.trim_end_matches(':'));
        let answer = super::answer_texts(None, &rows, Language::En).expect("an answer");
        assert_eq!(answer.label, "English, for the word as a whole");
        // The online answer is in my language, whatever the result: an
        // English word of English mine too, pressed Spanish.
        let english_mine = Translating {
            my: Language::En,
            pressed: Language::Es,
        };
        let english = Lookup::Article(article());
        for lookup in [
            None,
            Some(&Lookup::Pending),
            Some(&Lookup::Unfinished),
            Some(&english),
        ] {
            assert_eq!(english_mine.answer_language(lookup), Language::En);
        }
    }

    #[test]
    fn a_result_shown_for_russian_shows_no_russian_once_another_language_is_mine() {
        let mut shown = Shown::default();
        shown.show(Some(Lookup::Article(article())));
        let lookup = shown.lookup().expect("article").clone();
        let before = super::choice_texts(
            &lookup,
            None,
            None,
            NO_KEY_LOCATION,
            None,
            shown.translating(),
        );
        assert!(cyrillic(&translations_and_glosses(&before)));
        shown.set_my_language(Language::En);
        shown.set_pressed(Language::Es);
        assert_eq!(
            shown.translating(),
            Translating {
                my: Language::En,
                pressed: Language::Es,
            }
        );
        let after = super::choice_texts(
            &lookup,
            None,
            None,
            NO_KEY_LOCATION,
            None,
            shown.translating(),
        );
        let said = translations_and_glosses(&after);
        assert!(!cyrillic(&said), "{said}");
        assert_eq!(
            after.translations,
            Some(Listed::Missing(
                "No English-Spanish dictionary is imported (wikdict-en-es.index)."
            ))
        );
        // The pressed language changes nothing else that is shown.
        assert_eq!(shown.lookup(), Some(&lookup));
    }

    /// `spanish_all` read as `language`: a grouped article of Spanish or
    /// Catalan with an index of every kind.
    fn grouped_in(language: Language) -> Lookup {
        let Lookup::Grouped { grouped, .. } = spanish_all() else {
            panic!("spanish_all is grouped");
        };
        Lookup::Grouped { language, grouped }
    }

    #[test]
    fn the_window_texts_name_my_language() {
        let unsupported = Online::Refused(Refusal::UnsupportedLanguage);
        for (my, name) in [
            (Language::En, "English"),
            (Language::Es, "Spanish"),
            (Language::Ca, "Catalan"),
            (Language::Ru, "Russian"),
        ] {
            let pressed = if my == Language::Es {
                Language::Ca
            } else {
                Language::Es
            };
            let translating = Translating { my, pressed };
            // The button that sends the chosen definition.
            assert_eq!(
                super::definition_action_label(my),
                format!("Translate definition into {name}")
            );
            // The label above the translated definition, of a sense of an
            // English article and of a Catalan one, and of a gloss.
            let english = Lookup::Article(article());
            let catalan = grouped_in(Language::Ca);
            let translation = translated("definició");
            for lookup in [&english, &catalan] {
                let texts = super::choice_texts(
                    lookup,
                    Some(super::Choice::Sense(0)),
                    Some(&translation),
                    NO_KEY_LOCATION,
                    None,
                    translating,
                );
                let block = texts.senses[0]
                    .explained
                    .as_ref()
                    .and_then(|explained| explained.definition.as_ref())
                    .expect("the block of the definition");
                assert_eq!(block.label, format!("Online, this definition in {name}:"));
            }
            let texts = super::choice_texts(
                &catalan,
                Some(super::Choice::Gloss(1)),
                Some(&translation),
                NO_KEY_LOCATION,
                None,
                translating,
            );
            let block = texts
                .gloss
                .and_then(|gloss| gloss.definition)
                .expect("the block of the gloss");
            assert_eq!(block.label, format!("Online, this definition in {name}:"));
            // The hint of the glosses: with English mine a gloss is not
            // translated.
            let read = if my == Language::Es {
                Language::Ca
            } else {
                Language::Es
            };
            let lookup = grouped_in(read);
            let Some(super::GlossTexts::Glosses(glosses)) =
                super::choice_texts(&lookup, None, None, NO_KEY_LOCATION, None, translating)
                    .glosses
            else {
                panic!("glosses");
            };
            let hint = match my {
                Language::En => "Click a gloss to look the English word up.".to_owned(),
                Language::Es | Language::Ca | Language::Ru => {
                    format!("Click a gloss to see it in {name} and look the English word up.")
                }
            };
            assert_eq!(glosses.hint, hint);
            // The top card over a word translated online without a sentence.
            let lone = translated("bank");
            let rows = online_rows(
                &OnlineTexts {
                    lone: Some(&lone),
                    ..OnlineTexts::default()
                },
                NO_KEY_LOCATION,
                my,
            );
            let language = translating.answer_language(Some(&english));
            let answer = super::answer_texts(None, &rows, language).expect("an answer");
            assert_eq!(answer.label, name);
            // A language DeepL does not support, in an online row and under
            // the chosen definition.
            let refused =
                format!("DeepL does not support translation from this language into {name}.");
            let whole = Whole::Asked(unsupported.clone());
            for row in online_rows(
                &OnlineTexts {
                    word: Some(&unsupported),
                    sentence: Some(&whole),
                    lone: Some(&unsupported),
                },
                NO_KEY_LOCATION,
                my,
            ) {
                assert_eq!(row.line, refused);
            }
            let texts = super::choice_texts(
                &english,
                Some(super::Choice::Sense(0)),
                Some(&unsupported),
                NO_KEY_LOCATION,
                None,
                translating,
            );
            let block = texts.senses[0]
                .explained
                .as_ref()
                .and_then(|explained| explained.definition.as_ref())
                .expect("the block of the definition");
            assert_eq!(block.line, refused);
            // The indexes: FreeDict gives Russian only, so it is named
            // missing with Russian mine alone.
            let freedict_missing = Indexes {
                definitions: State::Open,
                translations: State::Missing,
                ..Indexes::MISSING
            };
            let both_missing = Indexes {
                definitions: State::Missing,
                ..freedict_missing
            };
            let oewn_missing = Indexes {
                translations: State::Open,
                ..both_missing
            };
            match my {
                Language::Ru => {
                    assert!(
                        indexes_text(freedict_missing, my).starts_with("No Russian translations: ")
                    );
                    assert!(
                        indexes_text(both_missing, my)
                            .starts_with("The dictionaries are not imported.")
                    );
                }
                Language::En | Language::Es | Language::Ca => {
                    assert_eq!(indexes_text(freedict_missing, my), "");
                    assert_eq!(
                        indexes_text(both_missing, my),
                        indexes_text(oewn_missing, Language::Ru)
                    );
                    assert!(indexes_text(both_missing, my).contains(OEWN.published));
                    assert!(!indexes_text(both_missing, my).contains(FREEDICT.published));
                }
            }
        }
    }

    #[test]
    fn with_another_language_mine_no_text_names_russian() {
        let states = [
            Online::Pending,
            translated("text"),
            Online::Refused(Refusal::Key),
            Online::Refused(Refusal::UnreadableKey),
            Online::Refused(Refusal::UnsafeKey),
            Online::Refused(Refusal::RejectedKey),
            Online::Refused(Refusal::Network),
            Online::Refused(Refusal::Quota),
            Online::Refused(Refusal::UnsupportedLanguage),
            Online::Refused(Refusal::TimedOut),
            Online::Refused(Refusal::Other),
        ];
        let lookups = [
            Lookup::Article(article()),
            grouped_in(Language::Es),
            grouped_in(Language::Ca),
        ];
        for my in [Language::En, Language::Es, Language::Ca] {
            let mut said = vec![super::definition_action_label(my).to_owned()];
            for pressed in [Language::En, Language::Es, Language::Ca] {
                let translating = Translating { my, pressed };
                for lookup in &lookups {
                    let language = translating.answer_language(Some(lookup));
                    let plain =
                        super::choice_texts(lookup, None, None, NO_KEY_LOCATION, None, translating);
                    for online in &states {
                        for choice in [
                            None,
                            Some(super::Choice::Sense(0)),
                            Some(super::Choice::Gloss(1)),
                        ] {
                            let texts = super::choice_texts(
                                lookup,
                                choice,
                                Some(online),
                                NO_KEY_LOCATION,
                                Some((Language::En, Language::Es)),
                                translating,
                            );
                            said.push(format!("{texts:?}"));
                            let whole = Whole::Asked(online.clone());
                            for texts in [
                                OnlineTexts {
                                    word: Some(online),
                                    sentence: Some(&whole),
                                    lone: None,
                                },
                                OnlineTexts {
                                    word: None,
                                    sentence: Some(&whole),
                                    lone: Some(online),
                                },
                                OnlineTexts {
                                    word: None,
                                    sentence: Some(&Whole::TooLong),
                                    lone: None,
                                },
                                OnlineTexts::default(),
                            ] {
                                let rows = online_rows(&texts, NO_KEY_LOCATION, my);
                                said.push(format!("{rows:?}"));
                                let answer = super::answer_texts(
                                    plain.translations.as_ref(),
                                    &rows,
                                    language,
                                );
                                said.push(format!("{answer:?}"));
                            }
                        }
                    }
                }
            }
            for definitions in STATES {
                said.push(indexes_text(
                    Indexes {
                        definitions,
                        translations: State::Missing,
                        ..Indexes::MISSING
                    },
                    my,
                ));
            }
            for text in said {
                assert!(!text.contains("Russian"), "{my:?}: {text}");
            }
        }
    }
}
