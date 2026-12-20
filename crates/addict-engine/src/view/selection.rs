//! Source messages for the read of the selection and the clipboard.

use addict_core::failure::{Ended, selection::SelectionFailure};

use super::NOTHING_SELECTED_TEXT;

/// The source line when the read of the selection and the clipboard gave no
/// text. Shell failures, including an unverified copy, and both controller
/// outcomes use the same message and manual lookup path (AD-7).
pub fn selection_failure_text(failure: &Ended<SelectionFailure>) -> String {
    match failure {
        Ended::Shell(SelectionFailure::NoPermission)
        | Ended::Shell(SelectionFailure::WrongApp)
        | Ended::Shell(SelectionFailure::CopyUnverified)
        | Ended::Shell(SelectionFailure::Unavailable)
        | Ended::Shell(SelectionFailure::Cancelled)
        | Ended::DeadlinePassed
        | Ended::Unfinished => NOTHING_SELECTED_TEXT.tr().to_owned(),
    }
}
