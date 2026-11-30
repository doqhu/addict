use std::{
    ffi::OsString,
    os::unix::ffi::{OsStrExt, OsStringExt},
    path::PathBuf,
};

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FileChoiceFailure {
    NotLocal,
    Unavailable,
    Cancelled,
    Failed { detail: String },
}
impl From<addict_core::failure::file_choice::FileChoiceFailure> for FileChoiceFailure {
    fn from(value: addict_core::failure::file_choice::FileChoiceFailure) -> Self {
        match value {
            addict_core::failure::file_choice::FileChoiceFailure::NotLocal => Self::NotLocal,
            addict_core::failure::file_choice::FileChoiceFailure::Unavailable => Self::Unavailable,
            addict_core::failure::file_choice::FileChoiceFailure::Cancelled => Self::Cancelled,
            addict_core::failure::file_choice::FileChoiceFailure::Failed(detail) => {
                Self::Failed { detail }
            }
        }
    }
}
impl From<FileChoiceFailure> for addict_core::failure::file_choice::FileChoiceFailure {
    fn from(value: FileChoiceFailure) -> Self {
        match value {
            FileChoiceFailure::NotLocal => Self::NotLocal,
            FileChoiceFailure::Unavailable => Self::Unavailable,
            FileChoiceFailure::Cancelled => Self::Cancelled,
            FileChoiceFailure::Failed { detail } => Self::Failed(detail),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FileChoiceResult {
    Success { path: Vec<u8> },
    Failed { failure: FileChoiceFailure },
}
impl From<FileChoiceResult>
    for Result<PathBuf, addict_core::failure::file_choice::FileChoiceFailure>
{
    fn from(value: FileChoiceResult) -> Self {
        match value {
            FileChoiceResult::Success { path } => Ok(OsString::from_vec(path).into()),
            FileChoiceResult::Failed { failure } => Err(failure.into()),
        }
    }
}

impl From<Result<PathBuf, addict_core::failure::file_choice::FileChoiceFailure>>
    for FileChoiceResult
{
    fn from(value: Result<PathBuf, addict_core::failure::file_choice::FileChoiceFailure>) -> Self {
        match value {
            Ok(path) => Self::Success {
                path: path.as_os_str().as_bytes().to_vec(),
            },
            Err(failure) => Self::Failed {
                failure: failure.into(),
            },
        }
    }
}
