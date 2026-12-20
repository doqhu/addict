//! The fatal screen shown when the controller stops after a panic.

use addict_core::{i18n::Msg, msg};
pub const HEADING: Msg = msg!("Addict encountered an error");
pub const TEXT: Msg = msg!("Restart Addict to continue.");
pub const RESTART: Msg = msg!("Restart");
