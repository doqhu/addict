use std::{fs, path::Path};

use addict_controller::first_run_choice_path;
use addict_dictionary::{
    format::{Contents, Headword, SenseRecord, encode},
    import::{Source, index_path},
};

pub fn prepare_profile(profile: &Path) -> Result<(), Box<dyn std::error::Error>> {
    // Refuse to write into any existing profile, even an empty one.
    fs::create_dir(profile)?;
    let config = profile.join("config");
    let data = profile.join("data");
    fs::create_dir(&config)?;
    fs::create_dir(&data)?;
    fs::create_dir(profile.join("cache"))?;
    fs::write(
        first_run_choice_path(Some(&config)).expect("fixture config path"),
        "declined\n",
    )?;
    let index = encode(&Contents {
        source: "oewn".to_owned(),
        senses: vec![
            SenseRecord {
                definition: "the ground alongside a river".to_owned(),
                members: vec!["bank".to_owned()],
                ..Default::default()
            },
            SenseRecord {
                definition: "a financial institution".to_owned(),
                members: vec!["bank".to_owned()],
                ..Default::default()
            },
        ],
        headwords: vec![Headword {
            word: "bank".to_owned(),
            senses: vec![0, 1],
            ..Default::default()
        }],
        ..Default::default()
    })?;
    fs::write(index_path(&data, Source::Oewn), index)?;
    Ok(())
}
