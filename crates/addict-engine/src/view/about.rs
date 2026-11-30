//! About window text shared by both desktop shells.

pub const NAME: &str = "Addict";
pub const SUMMARY: &str = "A contextual dictionary for your desktop.";
pub const REPOSITORY: &str = "https://github.com/doqhu/addict";
pub const WINDOW_TITLE: &str = "About Addict";
pub const ABOUT_LABEL: &str = "About";
pub const CREDITS_LABEL: &str = "Credits";
pub const VERSION_LABEL: &str = "Version";
pub const LICENSE_LABEL: &str = "License";
pub const SOURCE_LABEL: &str = "Source";

pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

pub fn license() -> &'static str {
    env!("CARGO_PKG_LICENSE")
}

pub fn repository_text() -> &'static str {
    REPOSITORY.trim_start_matches("https://")
}
