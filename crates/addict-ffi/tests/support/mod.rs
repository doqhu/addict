use std::{fs, path::Path};

use addict_controller::first_run_choice_path;
use addict_core::dictionary::{Audio, EntryIdentity, LexicalEntry, PartOfSpeech, Pronunciation};
use addict_dictionary::{
    format::{Contents, EntryRecord, Headword, SenseRecord, encode},
    import::{Source, index_path},
};

const BANK_AUDIO: &str = "https://recordings.example.invalid/bank.wav";
// The recording cache key for BANK_AUDIO. Keeping the URL independent of the
// profile directory lets the hosted test copy the entire fixture verbatim.
const BANK_CACHE_FILE: &str =
    "a3dbc525b0a87f65a701b38c67847b9224eafb837af4d44c949bd092156e92f6.wav";

pub fn prepare_profile(profile: &Path) -> Result<(), Box<dyn std::error::Error>> {
    // Refuse to write into any existing profile, even an empty one.
    fs::create_dir(profile)?;
    let config = profile.join("config");
    let data = profile.join("data");
    fs::create_dir(&config)?;
    fs::create_dir(&data)?;
    let recordings = profile.join("cache/recordings");
    fs::create_dir_all(&recordings)?;
    fs::write(recordings.join(BANK_CACHE_FILE), fixture_recording())?;
    fs::write(
        first_run_choice_path(Some(&config)).expect("fixture config path"),
        "declined\n",
    )?;
    let index = encode(&Contents {
        source: "oewn".to_owned(),
        senses: vec![
            SenseRecord {
                part_of_speech: PartOfSpeech::from_label("noun"),
                definition: "the ground alongside a river".to_owned(),
                members: vec!["bank".to_owned(), "shore".to_owned()],
                ..Default::default()
            },
            SenseRecord {
                part_of_speech: PartOfSpeech::from_label("noun"),
                definition: "a financial institution".to_owned(),
                members: vec!["bank".to_owned()],
                ..Default::default()
            },
        ],
        headwords: vec![
            Headword {
                word: "bank".to_owned(),
                senses: vec![0, 1],
                entries: vec![EntryRecord {
                    entry: LexicalEntry {
                        identity: EntryIdentity {
                            source: "oewn".to_owned(),
                            headword: "bank".to_owned(),
                            id: "bank-n".to_owned(),
                        },
                        part_of_speech: PartOfSpeech::from_label("noun"),
                        pronunciations: vec![
                            Pronunciation {
                                text: Some("bæŋk".to_owned()),
                                notation: Some("IPA".to_owned()),
                                labels: vec!["US".to_owned()],
                                audio: vec![Audio {
                                    url: BANK_AUDIO.to_owned(),
                                    format: Some("wav".to_owned()),
                                }],
                                ..Default::default()
                            },
                            Pronunciation {
                                text: Some("baŋk".to_owned()),
                                notation: Some("IPA".to_owned()),
                                labels: vec!["GB".to_owned()],
                                ..Default::default()
                            },
                        ],
                    },
                    senses: vec![0, 1],
                }],
                ..Default::default()
            },
            Headword {
                word: "shore".to_owned(),
                senses: vec![0],
                ..Default::default()
            },
        ],
        ..Default::default()
    })?;
    fs::write(index_path(&data, Source::Oewn), index)?;
    let translations = encode(&Contents {
        source: "freedict".to_owned(),
        headwords: vec![Headword {
            word: "bank".to_owned(),
            translations: vec!["берег".to_owned(), "банк".to_owned()],
            ..Default::default()
        }],
        ..Default::default()
    })?;
    fs::write(index_path(&data, Source::Freedict), translations)?;
    Ok(())
}

// A short audible 500 Hz tone, in mono 16-bit PCM WAV. The fixture needs
// neither a network request nor an external media generator.
fn fixture_recording() -> Vec<u8> {
    const SAMPLE_RATE: u32 = 8_000;
    const SAMPLES: u32 = SAMPLE_RATE / 4;
    const DATA_SIZE: u32 = SAMPLES * 2;
    let mut wav = b"RIFF".to_vec();
    wav.extend((36 + DATA_SIZE).to_le_bytes());
    wav.extend(b"WAVEfmt ");
    wav.extend(16_u32.to_le_bytes()); // PCM header size
    wav.extend(1_u16.to_le_bytes()); // PCM format
    wav.extend(1_u16.to_le_bytes()); // mono
    wav.extend(SAMPLE_RATE.to_le_bytes());
    wav.extend((SAMPLE_RATE * 2).to_le_bytes());
    wav.extend(2_u16.to_le_bytes()); // block alignment
    wav.extend(16_u16.to_le_bytes()); // bits per sample
    wav.extend(b"data");
    wav.extend(DATA_SIZE.to_le_bytes());
    for sample in 0..SAMPLES {
        let phase = (sample % 16) as i16;
        let amplitude = (8 - (phase - 8).abs()) * 500 - 2_000;
        wav.extend(amplitude.to_le_bytes());
    }
    wav
}
