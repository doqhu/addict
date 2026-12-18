use addict_engine::view;
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Article {
    pub headword: Option<String>,
    pub message: Option<String>,
    pub definitions_label: String,
    pub definitions: Vec<String>,
    pub contents: ArticleContents,
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ArticleContents {
    pub line: Option<String>,
    pub analysis: Analysis,
    pub elsewhere: Option<String>,
    pub senses_label: String,
    pub hint: Option<String>,
    pub senses: Vec<SenseText>,
    pub translations: Option<Listed>,
    pub word_synonyms: Option<SynonymTexts>,
    pub glosses: Option<GlossTexts>,
    pub gloss: Option<ChosenGloss>,
    pub pronunciations: Vec<PronunciationText>,
    pub pronunciation_more: Option<String>,
}
impl From<view::ResultTexts<'_>> for ArticleContents {
    fn from(value: view::ResultTexts<'_>) -> Self {
        let view::ResultTexts {
            line,
            analysis,
            elsewhere,
            senses_label,
            hint,
            senses,
            translations,
            word_synonyms,
            glosses,
            gloss,
            pronunciations,
        } = value;
        Self {
            line: line.map(Into::into),
            analysis: analysis.into(),
            elsewhere,
            senses_label: senses_label.into(),
            hint: hint.map(Into::into),
            senses: senses.into_iter().map(Into::into).collect(),
            translations: translations.map(Into::into),
            word_synonyms: word_synonyms.map(Into::into),
            glosses: glosses.map(Into::into),
            gloss: gloss.map(Into::into),
            pronunciation_more: more_label(pronunciations.len(), view::PRONUNCIATION_PREVIEW),
            pronunciations: pronunciations.into_iter().map(Into::into).collect(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SenseText {
    pub number: u64,
    pub pos: Option<String>,
    pub definition: String,
    pub count: Option<String>,
    pub explained: Option<Explained>,
}
impl From<view::SenseText<'_>> for SenseText {
    fn from(value: view::SenseText<'_>) -> Self {
        let view::SenseText {
            number,
            pos,
            definition,
            count,
            explained,
        } = value;
        Self {
            number: number as u64,
            pos: pos.map(Into::into),
            definition: definition.into(),
            count,
            explained: explained.map(Into::into),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Explained {
    pub mark: String,
    pub definition: Option<Block>,
    pub synonyms: Listed,
    pub synonym_more: Option<String>,
}
impl From<view::Explained<'_>> for Explained {
    fn from(value: view::Explained<'_>) -> Self {
        let view::Explained {
            mark,
            definition,
            synonyms,
        } = value;
        Self {
            mark: mark.into(),
            definition: definition.map(Into::into),
            synonym_more: match &synonyms {
                view::Listed::Items { items, .. } => more_label(items.len(), view::SYNONYM_PREVIEW),
                view::Listed::Missing(_) => None,
            },
            synonyms: synonyms.into(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Block {
    pub label: String,
    pub line: String,
}
impl From<view::Block<'_>> for Block {
    fn from(value: view::Block<'_>) -> Self {
        let view::Block { label, line } = value;
        Self {
            label: label.into(),
            line: line.into(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Analysis {
    pub lines: Vec<AnalysisLine>,
    pub note: Option<String>,
}
impl From<view::Analysis> for Analysis {
    fn from(value: view::Analysis) -> Self {
        let view::Analysis { lines, note } = value;
        Self {
            lines: lines.into_iter().map(Into::into).collect(),
            note,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AnalysisLine {
    pub lemma: String,
    pub groups: Vec<AnalysisGroup>,
}
impl From<view::AnalysisLine> for AnalysisLine {
    fn from(value: view::AnalysisLine) -> Self {
        let view::AnalysisLine { lemma, groups } = value;
        Self {
            lemma,
            groups: groups.into_iter().map(Into::into).collect(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AnalysisGroup {
    pub persons: Option<String>,
    pub tense: Option<String>,
    pub mood: Option<String>,
}
impl From<view::AnalysisGroup> for AnalysisGroup {
    fn from(value: view::AnalysisGroup) -> Self {
        let view::AnalysisGroup {
            persons,
            tense,
            mood,
        } = value;
        Self {
            persons,
            tense: tense.map(Into::into),
            mood: mood.map(Into::into),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PronunciationText {
    pub headword: String,
    pub transcription: Option<String>,
    pub labels: Vec<String>,
    pub audio: Option<String>,
    pub commons_url: Option<String>,
}
impl From<view::PronunciationText<'_>> for PronunciationText {
    fn from(value: view::PronunciationText<'_>) -> Self {
        let view::PronunciationText {
            headword,
            transcription,
            labels,
            audio,
        } = value;
        Self {
            headword: headword.into(),
            transcription: transcription.map(Into::into),
            labels: labels.into_iter().map(Into::into).collect(),
            audio: audio.map(Into::into),
            commons_url: audio
                .and_then(addict_engine::recording::CommonsFile::from_recording_url)
                .map(|file| file.page_url().into()),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ChosenGloss {
    pub index: u64,
    pub definition: Option<Block>,
    pub no_key: bool,
}
impl From<view::ChosenGloss<'_>> for ChosenGloss {
    fn from(value: view::ChosenGloss<'_>) -> Self {
        let view::ChosenGloss {
            index,
            definition,
            no_key,
        } = value;
        Self {
            index: index as u64,
            definition: definition.map(Into::into),
            no_key,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Glosses {
    pub label: String,
    pub count: String,
    pub hint: String,
    pub groups: Vec<GlossGroup>,
    pub forms: Vec<FormRow>,
    pub all: Vec<String>,
}
impl From<view::Glosses<'_>> for Glosses {
    fn from(value: view::Glosses<'_>) -> Self {
        let view::Glosses {
            label,
            count,
            hint,
            groups,
            forms,
            all,
        } = value;
        Self {
            label: label.into(),
            count,
            hint: hint.into(),
            groups: groups.into_iter().map(Into::into).collect(),
            forms: forms.into_iter().map(Into::into).collect(),
            all: all.to_vec(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct GlossGroup {
    pub pos: Option<String>,
    pub rows: Vec<GlossRow>,
}
impl From<view::GlossGroup<'_>> for GlossGroup {
    fn from(value: view::GlossGroup<'_>) -> Self {
        let view::GlossGroup { pos, rows } = value;
        Self {
            pos: pos.map(Into::into),
            rows: rows.into_iter().map(Into::into).collect(),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct GlossRow {
    pub index: u64,
    pub number: u64,
    pub head: String,
    pub qualifier: Option<String>,
    pub lookup: Option<String>,
}
impl From<view::GlossRow<'_>> for GlossRow {
    fn from(value: view::GlossRow<'_>) -> Self {
        let view::GlossRow {
            index,
            number,
            head,
            qualifier,
            lookup,
        } = value;
        Self {
            index: index as u64,
            number: number as u64,
            head: head.into(),
            qualifier: qualifier.map(Into::into),
            lookup: lookup.map(Into::into),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FormRow {
    pub number: u64,
    pub description: String,
    pub lemma: String,
    pub qualifier: Option<String>,
    pub analysis: Option<AnalysisLine>,
}
impl From<view::FormRow<'_>> for FormRow {
    fn from(value: view::FormRow<'_>) -> Self {
        let view::FormRow {
            number,
            description,
            lemma,
            qualifier,
            analysis,
        } = value;
        Self {
            number: number as u64,
            description,
            lemma: lemma.into(),
            qualifier: qualifier.map(Into::into),
            analysis: analysis.map(Into::into),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum Listed {
    Items { label: String, items: Vec<String> },
    Missing { line: String },
}
impl From<view::Listed<'_>> for Listed {
    fn from(v: view::Listed<'_>) -> Self {
        match v {
            view::Listed::Items { label, items } => Self::Items {
                label: label.into(),
                items: items.into_owned(),
            },
            view::Listed::Missing(line) => Self::Missing { line: line.into() },
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum GlossTexts {
    Glosses { glosses: Glosses },
    Missing { line: String },
}
impl From<view::GlossTexts<'_>> for GlossTexts {
    fn from(v: view::GlossTexts<'_>) -> Self {
        match v {
            view::GlossTexts::Glosses(g) => Self::Glosses { glosses: g.into() },
            view::GlossTexts::Missing(line) => Self::Missing { line: line.into() },
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SynonymGroup {
    pub headword: String,
    pub definition: String,
    pub metadata: Option<String>,
    pub synonyms: Vec<String>,
    pub synonym_more: Option<String>,
    /// The grammatical class as a tag ("noun"), when the source gives one.
    pub pos: Option<String>,
    /// What the card's head says the meaning is: the source's description,
    /// else the definition.
    pub summary: Option<String>,
    /// How many synonyms the meaning has ("3 synonyms").
    pub count: String,
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum SynonymTexts {
    Groups {
        label: String,
        count: String,
        groups: Vec<SynonymGroup>,
    },
    Missing {
        line: String,
    },
}
impl From<view::SynonymTexts<'_>> for SynonymTexts {
    fn from(v: view::SynonymTexts<'_>) -> Self {
        match v {
            view::SynonymTexts::Groups {
                label,
                count,
                groups,
            } => Self::Groups {
                label: label.into(),
                count,
                groups: groups
                    .into_iter()
                    .map(|group| SynonymGroup {
                        headword: group.headword.clone(),
                        definition: group.definition.clone(),
                        metadata: group.metadata.as_ref().map(|m| m.label().to_owned()),
                        synonyms: group.synonyms.clone(),
                        synonym_more: more_label(group.synonyms.len(), view::SYNONYM_PREVIEW),
                        pos: view::synonym_class(group).map(str::to_owned),
                        summary: view::synonym_description(group).map(str::to_owned),
                        count: view::synonyms_count(group.synonyms.len()),
                    })
                    .collect(),
            },
            view::SynonymTexts::Missing(line) => Self::Missing { line: line.into() },
        }
    }
}

fn more_label(count: usize, preview: usize) -> Option<String> {
    (count > preview).then(|| view::show_more(count - preview))
}
