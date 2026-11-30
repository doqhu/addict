use addict_core::failure::Ended;
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum StartupFailure {
    Refused,
    Unavailable,
    NoAnswer,
    Failed { detail: String },
}
impl From<addict_core::failure::login_item::StartupFailure> for StartupFailure {
    fn from(value: addict_core::failure::login_item::StartupFailure) -> Self {
        match value {
            addict_core::failure::login_item::StartupFailure::Refused => Self::Refused,
            addict_core::failure::login_item::StartupFailure::Unavailable => Self::Unavailable,
            addict_core::failure::login_item::StartupFailure::NoAnswer => Self::NoAnswer,
            addict_core::failure::login_item::StartupFailure::Failed(detail) => {
                Self::Failed { detail }
            }
        }
    }
}
impl From<StartupFailure> for addict_core::failure::login_item::StartupFailure {
    fn from(value: StartupFailure) -> Self {
        match value {
            StartupFailure::Refused => Self::Refused,
            StartupFailure::Unavailable => Self::Unavailable,
            StartupFailure::NoAnswer => Self::NoAnswer,
            StartupFailure::Failed { detail } => Self::Failed(detail),
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LoginItemShown {
    pub on: bool,
    pub legacy: bool,
}
impl From<LoginItemShown> for addict_core::failure::login_item::LoginItemShown {
    fn from(value: LoginItemShown) -> Self {
        let LoginItemShown { on, legacy } = value;
        Self { on, legacy }
    }
}
impl From<addict_core::failure::login_item::LoginItemShown> for LoginItemShown {
    fn from(value: addict_core::failure::login_item::LoginItemShown) -> Self {
        let addict_core::failure::login_item::LoginItemShown { on, legacy } = value;
        Self { on, legacy }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum StartupEnd {
    Done {
        on: bool,
    },
    NotAsked {
        detail: String,
    },
    Failed {
        failure: StartupFailure,
    },
    Revoked {
        save: String,
    },
    NotRevoked {
        save: String,
        revoke: StartupFailure,
    },
    DisabledUnsaved {
        save: String,
    },
}
impl From<addict_core::failure::login_item::StartupEnd> for StartupEnd {
    fn from(value: addict_core::failure::login_item::StartupEnd) -> Self {
        match value {
            addict_core::failure::login_item::StartupEnd::Done(on) => Self::Done { on },
            addict_core::failure::login_item::StartupEnd::NotAsked(detail) => {
                Self::NotAsked { detail }
            }
            addict_core::failure::login_item::StartupEnd::Failed(failure) => Self::Failed {
                failure: failure.into(),
            },
            addict_core::failure::login_item::StartupEnd::Revoked { save } => {
                Self::Revoked { save }
            }
            addict_core::failure::login_item::StartupEnd::NotRevoked { save, revoke } => {
                Self::NotRevoked {
                    save,
                    revoke: revoke.into(),
                }
            }
            addict_core::failure::login_item::StartupEnd::DisabledUnsaved { save } => {
                Self::DisabledUnsaved { save }
            }
        }
    }
}
impl From<StartupEnd> for addict_core::failure::login_item::StartupEnd {
    fn from(value: StartupEnd) -> Self {
        match value {
            StartupEnd::Done { on } => Self::Done(on),
            StartupEnd::NotAsked { detail } => Self::NotAsked(detail),
            StartupEnd::Failed { failure } => Self::Failed(failure.into()),
            StartupEnd::Revoked { save } => Self::Revoked { save },
            StartupEnd::NotRevoked { save, revoke } => Self::NotRevoked {
                save,
                revoke: revoke.into(),
            },
            StartupEnd::DisabledUnsaved { save } => Self::DisabledUnsaved { save },
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum LoginItemResult {
    Success { state: StartupEnd },
    Failed { failure: StartupFailure },
    DeadlinePassed,
    Unfinished,
}
impl From<LoginItemResult>
    for Result<
        addict_core::failure::login_item::StartupEnd,
        addict_core::failure::Ended<addict_core::failure::login_item::StartupFailure>,
    >
{
    fn from(value: LoginItemResult) -> Self {
        match value {
            LoginItemResult::Success { state } => Ok(state.into()),
            LoginItemResult::Failed { failure } => Err(Ended::Shell(failure.into())),
            LoginItemResult::DeadlinePassed => Err(Ended::DeadlinePassed),
            LoginItemResult::Unfinished => Err(Ended::Unfinished),
        }
    }
}

impl
    From<
        Result<
            addict_core::failure::login_item::StartupEnd,
            Ended<addict_core::failure::login_item::StartupFailure>,
        >,
    > for LoginItemResult
{
    fn from(
        value: Result<
            addict_core::failure::login_item::StartupEnd,
            Ended<addict_core::failure::login_item::StartupFailure>,
        >,
    ) -> Self {
        match value {
            Ok(state) => Self::Success {
                state: state.into(),
            },
            Err(Ended::Shell(failure)) => Self::Failed {
                failure: failure.into(),
            },
            Err(Ended::DeadlinePassed) => Self::DeadlinePassed,
            Err(Ended::Unfinished) => Self::Unfinished,
        }
    }
}
