use std::{os::unix::ffi::OsStrExt, sync::Arc};

use addict_core::failure::{Ended, recognize::OcrFailure};

use crate::{ForeignImage, Language, Timing, capture, controller};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ReadMode {
    Selection,
    ClipboardOnly,
}

impl From<controller::ReadMode> for ReadMode {
    fn from(value: controller::ReadMode) -> Self {
        match value {
            controller::ReadMode::Selection => Self::Selection,
            controller::ReadMode::ClipboardOnly => Self::ClipboardOnly,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CaptureEvidence {
    Recognized,
    Empty,
    Cancelled,
    Ended,
    Unavailable,
    CaptureFailed,
    NoImage,
    CaptureTimedOut,
    OcrNoImage,
    TesseractMissing,
    LanguageMissing,
    OcrFailed,
    OcrTimedOut,
    Unfinished,
}
impl From<addict_engine::evidence::Read> for CaptureEvidence {
    fn from(value: addict_engine::evidence::Read) -> Self {
        match value {
            addict_engine::evidence::Read::Recognized => Self::Recognized,
            addict_engine::evidence::Read::Empty => Self::Empty,
            addict_engine::evidence::Read::Cancelled => Self::Cancelled,
            addict_engine::evidence::Read::Ended => Self::Ended,
            addict_engine::evidence::Read::Unavailable => Self::Unavailable,
            addict_engine::evidence::Read::CaptureFailed => Self::CaptureFailed,
            addict_engine::evidence::Read::NoImage => Self::NoImage,
            addict_engine::evidence::Read::CaptureTimedOut => Self::CaptureTimedOut,
            addict_engine::evidence::Read::OcrNoImage => Self::OcrNoImage,
            addict_engine::evidence::Read::TesseractMissing => Self::TesseractMissing,
            addict_engine::evidence::Read::LanguageMissing => Self::LanguageMissing,
            addict_engine::evidence::Read::OcrFailed => Self::OcrFailed,
            addict_engine::evidence::Read::OcrTimedOut => Self::OcrTimedOut,
            addict_engine::evidence::Read::Unfinished => Self::Unfinished,
        }
    }
}
impl From<CaptureEvidence> for addict_engine::evidence::Read {
    fn from(value: CaptureEvidence) -> Self {
        match value {
            CaptureEvidence::Recognized => Self::Recognized,
            CaptureEvidence::Empty => Self::Empty,
            CaptureEvidence::Cancelled => Self::Cancelled,
            CaptureEvidence::Ended => Self::Ended,
            CaptureEvidence::Unavailable => Self::Unavailable,
            CaptureEvidence::CaptureFailed => Self::CaptureFailed,
            CaptureEvidence::NoImage => Self::NoImage,
            CaptureEvidence::CaptureTimedOut => Self::CaptureTimedOut,
            CaptureEvidence::OcrNoImage => Self::OcrNoImage,
            CaptureEvidence::TesseractMissing => Self::TesseractMissing,
            CaptureEvidence::LanguageMissing => Self::LanguageMissing,
            CaptureEvidence::OcrFailed => Self::OcrFailed,
            CaptureEvidence::OcrTimedOut => Self::OcrTimedOut,
            CaptureEvidence::Unfinished => Self::Unfinished,
        }
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum LookupEvidence {
    Article,
    NoEntry,
    NotImported,
    Unreadable,
    Unfinished,
}
impl From<addict_engine::evidence::Answered> for LookupEvidence {
    fn from(value: addict_engine::evidence::Answered) -> Self {
        match value {
            addict_engine::evidence::Answered::Article => Self::Article,
            addict_engine::evidence::Answered::NoEntry => Self::NoEntry,
            addict_engine::evidence::Answered::NotImported => Self::NotImported,
            addict_engine::evidence::Answered::Unreadable => Self::Unreadable,
            addict_engine::evidence::Answered::Unfinished => Self::Unfinished,
        }
    }
}
impl From<LookupEvidence> for addict_engine::evidence::Answered {
    fn from(value: LookupEvidence) -> Self {
        match value {
            LookupEvidence::Article => Self::Article,
            LookupEvidence::NoEntry => Self::NoEntry,
            LookupEvidence::NotImported => Self::NotImported,
            LookupEvidence::Unreadable => Self::Unreadable,
            LookupEvidence::Unfinished => Self::Unfinished,
        }
    }
}
#[derive(uniffi::Enum)]
pub enum PanelEffect {
    HidePanel,
    Quit,
    Restart,
    ReadLoginItem,
    BindShortcuts,
    ConfigureShortcuts,
    OpenUrl {
        url: String,
    },
    WriteClipboard {
        text: String,
    },
    CaptureArea {
        id: u64,
        read_sequence: u64,
        activation_token: Option<String>,
    },
    Recognize {
        id: u64,
        image: Arc<dyn ForeignImage>,
        language: Language,
        read_sequence: u64,
    },
    Cancel {
        id: u64,
    },
    ReadSelection {
        id: u64,
        read_sequence: u64,
        mode: ReadMode,
    },
    ShowPanel {
        read_sequence: Option<u64>,
    },
    Play {
        id: u64,
        path: Vec<u8>,
    },
    PresentCapture {
        read_sequence: u64,
        retry: bool,
    },
    RecordCapture {
        read: CaptureEvidence,
        timing: Timing,
    },
    ChooseFile {
        id: u64,
    },
    RecordLookup {
        answered: LookupEvidence,
    },
    RecordOnline {
        record: EvidenceRecord,
    },
    RemoveKey {
        id: u64,
    },
    StoreKey {
        id: u64,
        key: String,
    },
    SetLoginItem {
        id: u64,
        on: bool,
    },
}
/// Every effect reaches Swift except a Recognize whose image this shell did
/// not create. That request ends instead: the error is the NoImage result to
/// dispatch for it, so the request still gets exactly one terminal result.
impl TryFrom<controller::Effect> for PanelEffect {
    type Error = controller::Event;

    fn try_from(value: controller::Effect) -> Result<Self, controller::Event> {
        Ok(match value {
            controller::Effect::HidePanel => Self::HidePanel,
            controller::Effect::Quit => Self::Quit,
            controller::Effect::Restart => Self::Restart,
            controller::Effect::ReadLoginItem => Self::ReadLoginItem,
            controller::Effect::BindShortcuts => Self::BindShortcuts,
            controller::Effect::ConfigureShortcuts => Self::ConfigureShortcuts,
            controller::Effect::OpenUrl { url } => Self::OpenUrl { url },
            controller::Effect::WriteClipboard { text } => Self::WriteClipboard { text },
            controller::Effect::CaptureArea {
                id,
                read_sequence,
                activation_token,
            } => Self::CaptureArea {
                id: id.into(),
                read_sequence,
                activation_token,
            },
            controller::Effect::Recognize {
                id,
                image,
                language,
                read_sequence,
            } => {
                let Some(image) = capture::foreign_image(&image) else {
                    return Err(controller::Event::TextRecognized {
                        id,
                        result: Err(Ended::Shell(OcrFailure::NoImage)),
                        timing: Default::default(),
                    });
                };
                Self::Recognize {
                    id: id.into(),
                    image,
                    language: language.into(),
                    read_sequence,
                }
            }
            controller::Effect::Cancel(id) => Self::Cancel { id: id.into() },
            controller::Effect::ReadSelection {
                id,
                read_sequence,
                mode,
            } => Self::ReadSelection {
                id: id.into(),
                read_sequence,
                mode: mode.into(),
            },
            controller::Effect::ShowPanel { read_sequence } => Self::ShowPanel { read_sequence },
            controller::Effect::Play { id, path } => Self::Play {
                id: id.into(),
                path: path.as_os_str().as_bytes().to_vec(),
            },
            controller::Effect::PresentCapture {
                read_sequence,
                retry,
            } => Self::PresentCapture {
                read_sequence,
                retry,
            },
            controller::Effect::RecordCapture { read, timing } => Self::RecordCapture {
                read: read.into(),
                timing: timing.into(),
            },
            controller::Effect::ChooseFile { id } => Self::ChooseFile { id: id.into() },
            controller::Effect::RecordLookup(answered) => Self::RecordLookup {
                answered: answered.into(),
            },
            controller::Effect::RecordOnline(record) => Self::RecordOnline {
                record: record.into(),
            },
            controller::Effect::RemoveKey { id } => Self::RemoveKey { id: id.into() },
            controller::Effect::StoreKey { id, key } => Self::StoreKey {
                id: id.into(),
                key: key.secret().to_owned(),
            },
            controller::Effect::SetLoginItem { id, on } => Self::SetLoginItem { id: id.into(), on },
        })
    }
}
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EvidenceRecord {
    pub event: String,
    pub invocation_id: Option<String>,
    pub details_json: String,
}
impl From<addict_engine::evidence::Record> for EvidenceRecord {
    fn from(value: addict_engine::evidence::Record) -> Self {
        let (event, invocation_id, details) = value.into_parts();
        Self {
            event: event.to_owned(),
            invocation_id,
            details_json: details.to_string(),
        }
    }
}
