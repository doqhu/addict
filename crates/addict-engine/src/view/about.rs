//! About window text shared by both desktop shells.

use addict_core::{i18n::Msg, msg};
pub const NAME: &str = "Addict";
pub const SUMMARY: Msg = msg!("A contextual dictionary for your desktop.");
pub const REPOSITORY: &str = "https://github.com/doqhu/addict";
pub const WINDOW_TITLE: Msg = msg!("About Addict");
pub const ABOUT_LABEL: Msg = msg!("About");
pub const CREDITS_LABEL: Msg = msg!("Credits");
pub const VERSION_LABEL: Msg = msg!("Version");
pub const LICENSE_LABEL: Msg = msg!("License");
pub const SOURCE_LABEL: Msg = msg!("Source");

pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

pub fn license() -> &'static str {
    env!("CARGO_PKG_LICENSE")
}

pub fn repository_text() -> &'static str {
    REPOSITORY.trim_start_matches("https://")
}
