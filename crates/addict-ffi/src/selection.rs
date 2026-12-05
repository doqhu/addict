use addict_core::failure::Ended;

use crate::controller;
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum SelectionFailure {
    NoPermission,
    WrongApp,
    Unavailable,
    Cancelled,
    CopyUnverified,
}
impl From<addict_core::failure::selection::SelectionFailure> for SelectionFailure {
    fn from(value: addict_core::failure::selection::SelectionFailure) -> Self {
        match value {
            addict_core::failure::selection::SelectionFailure::NoPermission => Self::NoPermission,
            addict_core::failure::selection::SelectionFailure::WrongApp => Self::WrongApp,
            addict_core::failure::selection::SelectionFailure::Unavailable => Self::Unavailable,
            addict_core::failure::selection::SelectionFailure::Cancelled => Self::Cancelled,
            addict_core::failure::selection::SelectionFailure::CopyUnverified => {
                Self::CopyUnverified
            }
        }
    }
}
impl From<SelectionFailure> for addict_core::failure::selection::SelectionFailure {
    fn from(value: SelectionFailure) -> Self {
        match value {
            SelectionFailure::NoPermission => Self::NoPermission,
            SelectionFailure::WrongApp => Self::WrongApp,
            SelectionFailure::Unavailable => Self::Unavailable,
            SelectionFailure::Cancelled => Self::Cancelled,
            SelectionFailure::CopyUnverified => Self::CopyUnverified,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SelectionText {
    pub selection: Option<String>,
    pub clipboard: Option<String>,
}
impl From<SelectionText> for controller::SelectionText {
    fn from(value: SelectionText) -> Self {
        let SelectionText {
            selection,
            clipboard,
        } = value;
        Self {
            selection,
            clipboard,
        }
    }
}
impl From<controller::SelectionText> for SelectionText {
    fn from(value: controller::SelectionText) -> Self {
        let controller::SelectionText {
            selection,
            clipboard,
        } = value;
        Self {
            selection,
            clipboard,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum SelectionResult {
    Success { text: SelectionText },
    Failed { failure: SelectionFailure },
    DeadlinePassed,
    Unfinished,
}
impl From<SelectionResult>
    for Result<
        controller::SelectionText,
        addict_core::failure::Ended<addict_core::failure::selection::SelectionFailure>,
    >
{
    fn from(value: SelectionResult) -> Self {
        match value {
            SelectionResult::Success { text } => Ok(text.into()),
            SelectionResult::Failed { failure } => Err(Ended::Shell(failure.into())),
            SelectionResult::DeadlinePassed => Err(Ended::DeadlinePassed),
            SelectionResult::Unfinished => Err(Ended::Unfinished),
        }
    }
}

impl
    From<
        Result<controller::SelectionText, Ended<addict_core::failure::selection::SelectionFailure>>,
    > for SelectionResult
{
    fn from(
        value: Result<
            controller::SelectionText,
            Ended<addict_core::failure::selection::SelectionFailure>,
        >,
    ) -> Self {
        match value {
            Ok(text) => Self::Success { text: text.into() },
            Err(Ended::Shell(failure)) => Self::Failed {
                failure: failure.into(),
            },
            Err(Ended::DeadlinePassed) => Self::DeadlinePassed,
            Err(Ended::Unfinished) => Self::Unfinished,
        }
    }
}
