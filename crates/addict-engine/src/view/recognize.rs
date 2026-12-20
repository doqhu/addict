//! Source messages for text recognition.

use addict_core::tr;
use std::borrow::Cow;

use addict_core::{
    failure::{Ended, recognize::OcrFailure},
    translation::Source as Language,
};

use super::capture::{NO_SNAPSHOT_FILE, with_retry};

/// The name of `language` before "OCR data" in the line of missing data.
fn no_ocr_data(language: Language) -> &'static str {
    match language {
        Language::En => tr!("English OCR data is not installed."),
        Language::Es => tr!("Spanish OCR data is not installed."),
        Language::Ca => tr!("Catalan OCR data is not installed."),
        Language::Ru => tr!("Russian OCR data is not installed."),
    }
}

/// The source line when the recognizer gave no text. The platform supplies
/// the matching install hint for an engine or language-data failure.
pub fn recognize_failure_text(
    failure: &Ended<OcrFailure>,
    language: Language,
    install_hint: Option<&str>,
) -> Cow<'static, str> {
    match failure {
        Ended::Shell(OcrFailure::NoImage) => with_retry(NO_SNAPSHOT_FILE.tr()),
        Ended::Shell(OcrFailure::EngineMissing) => {
            with_install_hint(tr!("Tesseract is not installed.").into(), install_hint)
        }
        Ended::Shell(OcrFailure::LanguageMissing) => {
            with_install_hint(no_ocr_data(language).into(), install_hint)
        }
        Ended::Shell(OcrFailure::Failed(detail)) => {
            tr!("Text recognition failed: {detail}", detail = detail).into()
        }
        Ended::Shell(OcrFailure::Empty) => tr!("No text was recognized.").into(),
        Ended::Shell(OcrFailure::Unavailable) => {
            tr!("Text recognition is not available here.").into()
        }
        Ended::Shell(OcrFailure::Cancelled) => tr!("Text recognition was cancelled.").into(),
        Ended::DeadlinePassed => tr!("Text recognition took too long.").into(),
        Ended::Unfinished => with_retry(tr!("The capture did not finish.")),
    }
}

fn with_install_hint(line: Cow<'static, str>, hint: Option<&str>) -> Cow<'static, str> {
    match hint {
        Some(hint) => tr!("{line} Install it with: {hint}", line = line, hint = hint).into(),
        None => line,
    }
}
