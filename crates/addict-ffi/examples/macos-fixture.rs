//! Creates a fresh, isolated fixture profile for the hosted test and Intel check.

use std::{env, path::PathBuf};

#[path = "../tests/support/mod.rs"]
mod support;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = env::args_os().skip(1);
    let profile = match (args.next(), args.next()) {
        (Some(path), None) => PathBuf::from(path),
        _ => return Err("usage: macos-fixture <new-profile-directory>".into()),
    };
    support::prepare_profile(&profile)
}
