use addict_core::failure::Ended;
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum KeyStoreFailure {
    Invalid,
    NoPlace,
    Unavailable,
    Cancelled,
    Failed { detail: String },
}
impl From<addict_core::failure::key_store::KeyStoreFailure> for KeyStoreFailure {
    fn from(value: addict_core::failure::key_store::KeyStoreFailure) -> Self {
        match value {
            addict_core::failure::key_store::KeyStoreFailure::Invalid => Self::Invalid,
            addict_core::failure::key_store::KeyStoreFailure::NoPlace => Self::NoPlace,
            addict_core::failure::key_store::KeyStoreFailure::Unavailable => Self::Unavailable,
            addict_core::failure::key_store::KeyStoreFailure::Cancelled => Self::Cancelled,
            addict_core::failure::key_store::KeyStoreFailure::Failed(detail) => {
                Self::Failed { detail }
            }
        }
    }
}
impl From<KeyStoreFailure> for addict_core::failure::key_store::KeyStoreFailure {
    fn from(value: KeyStoreFailure) -> Self {
        match value {
            KeyStoreFailure::Invalid => Self::Invalid,
            KeyStoreFailure::NoPlace => Self::NoPlace,
            KeyStoreFailure::Unavailable => Self::Unavailable,
            KeyStoreFailure::Cancelled => Self::Cancelled,
            KeyStoreFailure::Failed { detail } => Self::Failed(detail),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum KeyStoreResult {
    Success,
    Failed { failure: KeyStoreFailure },
    DeadlinePassed,
    Unfinished,
}
impl From<KeyStoreResult>
    for Result<(), addict_core::failure::Ended<addict_core::failure::key_store::KeyStoreFailure>>
{
    fn from(value: KeyStoreResult) -> Self {
        match value {
            KeyStoreResult::Success => Ok(()),
            KeyStoreResult::Failed { failure } => Err(Ended::Shell(failure.into())),
            KeyStoreResult::DeadlinePassed => Err(Ended::DeadlinePassed),
            KeyStoreResult::Unfinished => Err(Ended::Unfinished),
        }
    }
}

impl From<Result<(), Ended<addict_core::failure::key_store::KeyStoreFailure>>> for KeyStoreResult {
    fn from(value: Result<(), Ended<addict_core::failure::key_store::KeyStoreFailure>>) -> Self {
        match value {
            Ok(()) => Self::Success,
            Err(Ended::Shell(failure)) => Self::Failed {
                failure: failure.into(),
            },
            Err(Ended::DeadlinePassed) => Self::DeadlinePassed,
            Err(Ended::Unfinished) => Self::Unfinished,
        }
    }
}

#[cfg(test)]
mod tests {
    use addict_deepl::key::{KeyError, Secret};

    use crate::{KeyRead, KeyReadFailure};

    #[test]
    fn loaded_key_is_validated() {
        let valid = KeyRead::Loaded {
            key: " fixture-key:fx ".into(),
        };
        assert_eq!(
            Result::<Secret, KeyError>::from(valid).unwrap().secret(),
            "fixture-key:fx"
        );

        for key in ["", "  ", "invalid key"] {
            let loaded = KeyRead::Loaded { key: key.into() };
            assert_eq!(
                Result::<Secret, KeyError>::from(loaded),
                Err(KeyError::Empty)
            );
        }
    }

    #[test]
    fn key_read_failures_round_trip() {
        for (error, failure) in [
            (KeyError::NoDirectory, KeyReadFailure::NoDirectory),
            (KeyError::Missing, KeyReadFailure::Missing),
            (KeyError::Unreadable, KeyReadFailure::Unreadable),
            (KeyError::TooOpen, KeyReadFailure::TooOpen),
            (KeyError::Empty, KeyReadFailure::Empty),
        ] {
            assert_eq!(KeyReadFailure::from(error), failure);
            assert_eq!(KeyError::from(failure.clone()), error);
            assert_eq!(Result::from(KeyRead::Failed { failure }), Err(error));
        }
    }
}
