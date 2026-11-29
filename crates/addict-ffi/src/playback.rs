#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum PlaybackFailure {
    Network,
    Cancelled,
    Failed { detail: String },
}
impl From<addict_core::failure::playback::PlaybackFailure> for PlaybackFailure {
    fn from(value: addict_core::failure::playback::PlaybackFailure) -> Self {
        match value {
            addict_core::failure::playback::PlaybackFailure::Network => Self::Network,
            addict_core::failure::playback::PlaybackFailure::Cancelled => Self::Cancelled,
            addict_core::failure::playback::PlaybackFailure::Failed(detail) => {
                Self::Failed { detail }
            }
        }
    }
}
impl From<PlaybackFailure> for addict_core::failure::playback::PlaybackFailure {
    fn from(value: PlaybackFailure) -> Self {
        match value {
            PlaybackFailure::Network => Self::Network,
            PlaybackFailure::Cancelled => Self::Cancelled,
            PlaybackFailure::Failed { detail } => Self::Failed(detail),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum PlaybackResult {
    Success,
    Failed { failure: PlaybackFailure },
}
impl From<PlaybackResult> for Result<(), addict_core::failure::playback::PlaybackFailure> {
    fn from(value: PlaybackResult) -> Self {
        match value {
            PlaybackResult::Success => Ok(()),
            PlaybackResult::Failed { failure } => Err(failure.into()),
        }
    }
}

impl From<Result<(), addict_core::failure::playback::PlaybackFailure>> for PlaybackResult {
    fn from(value: Result<(), addict_core::failure::playback::PlaybackFailure>) -> Self {
        match value {
            Ok(()) => Self::Success,
            Err(failure) => Self::Failed {
                failure: failure.into(),
            },
        }
    }
}
