use std::sync::Arc;

use addict_core::failure::Ended;

use crate::{ForeignImage, controller};
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CaptureFailure {
    NoPermission,
    Cancelled,
    Ended,
    Unavailable,
    Failed { detail: String },
    NoImage,
}
impl From<addict_core::failure::capture::CaptureFailure> for CaptureFailure {
    fn from(value: addict_core::failure::capture::CaptureFailure) -> Self {
        match value {
            addict_core::failure::capture::CaptureFailure::NoPermission => Self::NoPermission,
            addict_core::failure::capture::CaptureFailure::Cancelled => Self::Cancelled,
            addict_core::failure::capture::CaptureFailure::Ended => Self::Ended,
            addict_core::failure::capture::CaptureFailure::Unavailable => Self::Unavailable,
            addict_core::failure::capture::CaptureFailure::Failed(detail) => {
                Self::Failed { detail }
            }
            addict_core::failure::capture::CaptureFailure::NoImage => Self::NoImage,
        }
    }
}
impl From<CaptureFailure> for addict_core::failure::capture::CaptureFailure {
    fn from(value: CaptureFailure) -> Self {
        match value {
            CaptureFailure::NoPermission => Self::NoPermission,
            CaptureFailure::Cancelled => Self::Cancelled,
            CaptureFailure::Ended => Self::Ended,
            CaptureFailure::Unavailable => Self::Unavailable,
            CaptureFailure::Failed { detail } => Self::Failed(detail),
            CaptureFailure::NoImage => Self::NoImage,
        }
    }
}
#[derive(uniffi::Enum)]
pub enum CaptureResult {
    Success { image: Arc<dyn ForeignImage> },
    Failed { failure: CaptureFailure },
    DeadlinePassed,
    Unfinished,
}
impl From<CaptureResult>
    for Result<
        controller::ImageRef,
        addict_core::failure::Ended<addict_core::failure::capture::CaptureFailure>,
    >
{
    fn from(value: CaptureResult) -> Self {
        match value {
            CaptureResult::Success { image } => Ok(controller::ImageRef::new(image)),
            CaptureResult::Failed { failure } => Err(Ended::Shell(failure.into())),
            CaptureResult::DeadlinePassed => Err(Ended::DeadlinePassed),
            CaptureResult::Unfinished => Err(Ended::Unfinished),
        }
    }
}

/// The Swift image inside `image`, or None for an image this shell did not
/// create. Callers end the request with NoImage rather than panic on the
/// controller thread.
pub(crate) fn foreign_image(image: &controller::ImageRef) -> Option<Arc<dyn ForeignImage>> {
    image.downcast_ref::<Arc<dyn ForeignImage>>().cloned()
}

impl From<Result<controller::ImageRef, Ended<addict_core::failure::capture::CaptureFailure>>>
    for CaptureResult
{
    fn from(
        value: Result<controller::ImageRef, Ended<addict_core::failure::capture::CaptureFailure>>,
    ) -> Self {
        match value {
            Ok(image) => match foreign_image(&image) {
                Some(image) => Self::Success { image },
                None => Self::Failed {
                    failure: CaptureFailure::NoImage,
                },
            },
            Err(Ended::Shell(failure)) => Self::Failed {
                failure: failure.into(),
            },
            Err(Ended::DeadlinePassed) => Self::DeadlinePassed,
            Err(Ended::Unfinished) => Self::Unfinished,
        }
    }
}
