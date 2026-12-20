//! Window lifecycle and the settings writes that must finish before exit.

use std::collections::HashMap;

use addict_engine::{view::fatal, work::Job};

use crate::{Effect, Model, RequestId, ViewState};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FatalView {
    pub heading: String,
    pub text: String,
    pub restart: String,
}

#[derive(Default)]
pub(crate) struct Lifecycle {
    panel_open: bool,
    quit: Quit,
    /// The quit that was asked for is a restart.
    restart: bool,
    pub(crate) writes: HashMap<RequestId, Job>,
}

#[derive(Default, PartialEq, Eq)]
enum Quit {
    #[default]
    Running,
    Requested,
    Emitted,
}

impl Model {
    pub(crate) fn reopened(&mut self, effects: &mut Vec<Effect>) {
        self.lifecycle.panel_open = true;
        effects.push(Effect::ShowPanel {
            read_sequence: None,
        });
    }

    pub(crate) fn panel_closed(&mut self) {
        self.lifecycle.panel_open = false;
    }

    pub(crate) fn quit_requested(&mut self) {
        if self.lifecycle.quit == Quit::Running {
            self.lifecycle.quit = Quit::Requested;
        }
    }

    /// A restart is a quit, so it waits for the pending writes too.
    pub(crate) fn restart_pressed(&mut self) {
        if self.lifecycle.quit == Quit::Running {
            self.lifecycle.restart = true;
        }
        self.quit_requested();
    }

    pub(crate) fn finish_quit(&mut self, effects: &mut Vec<Effect>) {
        if self.lifecycle.quit == Quit::Requested
            && self.lifecycle.writes.is_empty()
            && !self.settings.waiting_for_writes()
            && !self.downloads.waiting_for_choice()
        {
            self.lifecycle.quit = Quit::Emitted;
            effects.push(if self.lifecycle.restart {
                Effect::Restart
            } else {
                Effect::Quit
            });
        }
    }

    pub(crate) fn quit_emitted(&self) -> bool {
        self.lifecycle.quit == Quit::Emitted
    }

    pub(crate) fn fatal_view(&self) -> ViewState {
        ViewState {
            revision: self.revision + 1,
            fatal: Some(FatalView {
                heading: fatal::HEADING.tr().to_owned(),
                text: fatal::TEXT.tr().to_owned(),
                restart: fatal::RESTART.tr().to_owned(),
            }),
            ..ViewState::default()
        }
    }
}
