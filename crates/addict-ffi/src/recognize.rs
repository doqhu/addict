use addict_core::failure::Ended;
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum OcrFailure {
    NoImage,
    EngineMissing,
    LanguageMissing,
    Failed { detail: String },
    Empty,
    Unavailable,
    Cancelled,
}
impl From<addict_core::failure::recognize::OcrFailure> for OcrFailure {
    fn from(value: addict_core::failure::recognize::OcrFailure) -> Self {
        match value {
            addict_core::failure::recognize::OcrFailure::NoImage => Self::NoImage,
            addict_core::failure::recognize::OcrFailure::EngineMissing => Self::EngineMissing,
            addict_core::failure::recognize::OcrFailure::LanguageMissing => Self::LanguageMissing,
            addict_core::failure::recognize::OcrFailure::Failed(detail) => Self::Failed { detail },
            addict_core::failure::recognize::OcrFailure::Empty => Self::Empty,
            addict_core::failure::recognize::OcrFailure::Unavailable => Self::Unavailable,
            addict_core::failure::recognize::OcrFailure::Cancelled => Self::Cancelled,
        }
    }
}
impl From<OcrFailure> for addict_core::failure::recognize::OcrFailure {
    fn from(value: OcrFailure) -> Self {
        match value {
            OcrFailure::NoImage => Self::NoImage,
            OcrFailure::EngineMissing => Self::EngineMissing,
            OcrFailure::LanguageMissing => Self::LanguageMissing,
            OcrFailure::Failed { detail } => Self::Failed(detail),
            OcrFailure::Empty => Self::Empty,
            OcrFailure::Unavailable => Self::Unavailable,
            OcrFailure::Cancelled => Self::Cancelled,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum RecognizeResult {
    Success { text: String },
    Failed { failure: OcrFailure },
    DeadlinePassed,
    Unfinished,
}
impl From<RecognizeResult>
    for Result<String, addict_core::failure::Ended<addict_core::failure::recognize::OcrFailure>>
{
    fn from(value: RecognizeResult) -> Self {
        match value {
            RecognizeResult::Success { text } => Ok(text),
            RecognizeResult::Failed { failure } => Err(Ended::Shell(failure.into())),
            RecognizeResult::DeadlinePassed => Err(Ended::DeadlinePassed),
            RecognizeResult::Unfinished => Err(Ended::Unfinished),
        }
    }
}

impl From<Result<String, Ended<addict_core::failure::recognize::OcrFailure>>> for RecognizeResult {
    fn from(value: Result<String, Ended<addict_core::failure::recognize::OcrFailure>>) -> Self {
        match value {
            Ok(text) => Self::Success { text },
            Err(Ended::Shell(failure)) => Self::Failed {
                failure: failure.into(),
            },
            Err(Ended::DeadlinePassed) => Self::DeadlinePassed,
            Err(Ended::Unfinished) => Self::Unfinished,
        }
    }
}
