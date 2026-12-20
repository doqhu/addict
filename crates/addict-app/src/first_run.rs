//! GTK widgets for the download offer.

use addict_core::tr;
use std::cell::{Cell, RefCell};

use addict_controller::{FirstRunStep, FirstRunView, SettingsView};
use addict_core::translation::Source as Language;
use addict_dictionary::release::Published;
use addict_engine::view::{first_run::*, settings::my_language_names};
use gtk::{glib, prelude::*};

use crate::settings::label;

struct Row {
    name: String,
    /// The whole line, tinted while its source runs.
    line: gtk::Box,
    /// The title of its source, or why it failed.
    sub: gtk::Label,
    /// The check of an installed source.
    icon: gtk::Image,
    /// The progress of a running source.
    bar: gtk::ProgressBar,
    status: gtk::Label,
    cancel: gtk::Button,
}

/// A vertical box with `classes`.
fn column(spacing: i32, classes: &[&str]) -> gtk::Box {
    gtk::Box::builder()
        .orientation(gtk::Orientation::Vertical)
        .spacing(spacing)
        .css_classes(classes.to_vec())
        .build()
}

/// A horizontal box with `classes`.
fn line(spacing: i32, classes: &[&str]) -> gtk::Box {
    gtk::Box::builder()
        .orientation(gtk::Orientation::Horizontal)
        .spacing(spacing)
        .css_classes(classes.to_vec())
        .build()
}

/// A label on one line.
fn single(text: &str, classes: &[&str]) -> gtk::Label {
    let single = label(text, classes);
    single.set_wrap(false);
    single
}

/// A round mark holding a check, `classes` giving its size and colours.
fn check(classes: &[&str], pixels: i32) -> gtk::Box {
    let mark = line(0, classes);
    mark.set_halign(gtk::Align::Center);
    mark.set_valign(gtk::Align::Center);
    let image = gtk::Image::from_icon_name("object-select-symbolic");
    image.set_pixel_size(pixels);
    image.set_hexpand(true);
    image.set_halign(gtk::Align::Center);
    mark.append(&image);
    mark
}

/// The card of the three figures of the offer.
fn figures_card(indexes: &[Published]) -> gtk::Box {
    let card = line(0, &["first-run-card", "first-run-figures"]);
    card.set_homogeneous(true);
    for (i, (value, caption)) in figures(indexes).into_iter().enumerate() {
        let cell = column(0, &["figure"]);
        if i > 0 {
            cell.add_css_class("divided");
        }
        cell.append(&single(&value, &["figure-value"]));
        cell.append(&single(caption, &["hint"]));
        card.append(&cell);
    }
    card
}

/// The card of a group once every source is installed.
fn group_card(group: &Group) -> gtk::Box {
    let card = line(12, &["first-run-card", "group-card"]);
    let text = column(1, &[]);
    text.set_hexpand(true);
    text.append(&single(group.name, &["group-name"]));
    text.append(&single(&group_text(&group.indexes), &["hint"]));
    card.append(&text);
    let mark = check(&["group-check"], 14);
    mark.update_property(&[gtk::accessible::Property::Label(INSTALLED.tr())]);
    card.append(&mark);
    card
}

/// The row of `published`, whose Cancel calls `on_cancel` with its name.
fn source_row(published: &Published, on_cancel: &std::rc::Rc<dyn Fn(Option<String>)>) -> Row {
    let line_box = line(12, &["first-run-row"]);
    if let Some(credit) = row_credit_text(&published.name) {
        line_box.set_tooltip_text(Some(&credit));
    }
    let text = column(1, &[]);
    text.set_hexpand(true);
    text.set_valign(gtk::Align::Center);
    text.append(&single(&published.name, &["row-name"]));
    let title = describe(&published.name).map_or("", |(_, title)| title);
    let sub = single(title, &["row-sub"]);
    sub.set_ellipsize(gtk::pango::EllipsizeMode::End);
    sub.set_visible(!title.is_empty());
    text.append(&sub);
    line_box.append(&text);

    let icon = gtk::Image::from_icon_name("object-select-symbolic");
    icon.add_css_class("row-check");
    icon.set_visible(false);
    let bar = gtk::ProgressBar::builder()
        .css_classes(["row-bar"])
        .valign(gtk::Align::Center)
        .visible(false)
        .build();
    let status = single(&offered_text(published), &["row-status"]);
    status.set_valign(gtk::Align::Center);
    let cancel = gtk::Button::builder()
        .icon_name("window-close-symbolic")
        .css_classes(["row-cancel"])
        .tooltip_text(tr!("Cancel {name}", name = published.name))
        .valign(gtk::Align::Center)
        .visible(false)
        .build();
    cancel.update_property(&[gtk::accessible::Property::Label(&tr!(
        "Cancel {name}",
        name = published.name
    ))]);
    let pressed = on_cancel.clone();
    let which = published.name.clone();
    cancel.connect_clicked(move |_| pressed(Some(which.clone())));
    // Cancel keeps its place on every row, so that the states line up.
    let slot = line(0, &["cancel-slot"]);
    slot.set_valign(gtk::Align::Center);
    slot.append(&cancel);
    for widget in [
        icon.upcast_ref::<gtk::Widget>(),
        bar.upcast_ref(),
        status.upcast_ref(),
        slot.upcast_ref(),
    ] {
        line_box.append(widget);
    }
    Row {
        name: published.name.clone(),
        line: line_box,
        sub,
        icon,
        bar,
        status,
        cancel,
    }
}

/// Selects `language` in `dropdown` while `rendering` is set, so that its
/// handler takes it for no choice.
fn render_language(dropdown: &gtk::DropDown, rendering: &Cell<bool>, language: Language) {
    let Some(index) = Language::ALL.iter().position(|one| *one == language) else {
        return;
    };
    rendering.set(true);
    dropdown.set_selected(index as u32);
    rendering.set(false);
}

/// The dialog of the offer.
pub struct Offer {
    window: gtk::Window,
    recovery: bool,
    hero: gtk::Box,
    indicator: gtk::Label,
    indicator_row: gtk::Box,
    step_dots: gtk::Label,
    shortcuts: gtk::Box,
    shortcut_rows: gtk::Box,
    shortcut_action: gtk::Box,
    configure: RefCell<Option<(addict_platform::shortcut::KeyOwner, gtk::Button, gtk::Label)>>,
    total: gtk::Label,
    how: gtk::Box,
    ready: gtk::Label,
    back: gtk::Button,
    forward: gtk::Button,
    start: gtk::Button,
    done_mark: gtk::Box,
    eyebrow: gtk::Label,
    heading: gtk::Label,
    lead: gtk::Label,
    /// The my-language choice of the first-run offer, and the flag that
    /// keeps its rendering from being taken for a choice.
    language: gtk::Box,
    my_language: gtk::DropDown,
    rendering: std::rc::Rc<Cell<bool>>,
    /// Holds the card of the figures.
    figures: gtk::Box,
    progress: gtk::Box,
    current: gtk::Label,
    bytes: gtk::Label,
    bar: gtk::ProgressBar,
    counts: gtk::Label,
    list: gtk::ScrolledWindow,
    list_box: gtk::Box,
    cards: gtk::Grid,
    rows: RefCell<Vec<Row>>,
    on_cancel: std::rc::Rc<dyn Fn(Option<String>)>,
    note: gtk::Label,
    credit: gtk::Label,
    footer: gtk::Box,
    download: gtk::Button,
    not_now: gtk::Button,
    cancel: gtk::Button,
    close: gtk::Button,
}

impl Offer {
    /// Builds the dialog, hidden, above `parent`, with a row for each of
    /// `indexes`, grouped by language. `on_download` and `on_not_now` run at
    /// a press of their buttons; Not now also closes the dialog. `on_cancel`
    /// runs at a press of a row's Cancel, with its name, and of the
    /// dialog's, with `None`. Esc and the title bar close it and choose
    /// nothing. With `my`, the dialog shows the my-language choice at that
    /// language, and `on_my_language` runs with the language the user
    /// chooses in it; the caller lists its indexes ([`Offer::list`]).
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        parent: &impl IsA<gtk::Window>,
        indexes: &[Published],
        recovery: bool,
        my: Option<Language>,
        on_my_language: impl Fn(Language) + 'static,
        on_download: impl Fn() + 'static,
        on_not_now: impl Fn() + 'static,
        on_cancel: impl Fn(Option<String>) + 'static,
    ) -> Self {
        let on_cancel: std::rc::Rc<dyn Fn(Option<String>)> = std::rc::Rc::new(on_cancel);

        let done_mark = check(&["done-mark"], 26);
        done_mark.set_visible(false);
        let eyebrow = single(
            &eyebrow_text(recovery, indexes.len()),
            &["section-label", "eyebrow", "warn"],
        );
        let heading = label(
            if recovery {
                RECOVERY_HEADING.tr()
            } else {
                HEADING.tr()
            },
            &["first-run-heading"],
        );
        let lead = label(BODY.tr(), &["first-run-lead"]);

        let my_language = gtk::DropDown::from_strings(&my_language_names());
        my_language.set_valign(gtk::Align::Center);
        my_language.update_property(&[gtk::accessible::Property::Label(MY_LANGUAGE.tr())]);
        let rendering = std::rc::Rc::new(Cell::new(false));
        let language_name = single(MY_LANGUAGE.tr(), &["strong"]);
        language_name.set_hexpand(true);
        let choice = line(12, &[]);
        choice.append(&language_name);
        choice.append(&my_language);
        let language = column(4, &["first-run-language"]);
        language.set_margin_top(6);
        language.append(&choice);
        language.append(&label(MY_LANGUAGE_HINT.tr(), &["hint"]));
        language.set_visible(my.is_some());

        let hero = column(8, &[]);
        for widget in [
            done_mark.upcast_ref::<gtk::Widget>(),
            eyebrow.upcast_ref(),
            heading.upcast_ref(),
            lead.upcast_ref(),
            language.upcast_ref(),
        ] {
            hero.append(widget);
        }

        let indicator = single("", &["hint"]);
        let step_dots = single("", &["hint"]);
        let indicator_row = line(8, &[]);
        indicator_row.append(&step_dots);
        indicator_row.append(&indicator);
        indicator_row.set_visible(false);
        let shortcut_rows = column(8, &[]);
        let shortcut_action = column(4, &[]);
        let shortcuts = column(8, &[]);
        shortcuts.append(&shortcut_rows);
        shortcuts.append(&shortcut_action);
        shortcuts.append(&label(SHORTCUTS_NOTE.tr(), &["hint"]));
        shortcuts.set_visible(false);
        let how = column(8, &["first-run-card", "first-run-how"]);
        how.set_visible(false);
        let ready = label("", &["hint"]);
        ready.set_justify(gtk::Justification::Center);
        ready.set_xalign(0.5);
        ready.set_halign(gtk::Align::Center);
        ready.set_visible(false);

        let figures = column(0, &[]);

        let current = single(INSTALLING.tr(), &["strong"]);
        current.set_hexpand(true);
        current.set_ellipsize(gtk::pango::EllipsizeMode::End);
        let bytes = single("", &["hint", "figures-tabular"]);
        let top = line(12, &[]);
        top.append(&current);
        top.append(&bytes);
        let bar = gtk::ProgressBar::builder()
            .css_classes(["first-run-bar"])
            .build();
        let counts = single("", &["hint", "figures-tabular"]);
        let progress = column(10, &["first-run-card", "first-run-progress"]);
        progress.append(&top);
        progress.append(&bar);
        progress.append(&counts);
        progress.set_visible(false);

        let list_box = column(1, &["first-run-groups"]);
        let list = gtk::ScrolledWindow::builder()
            .hscrollbar_policy(gtk::PolicyType::Never)
            .propagate_natural_height(true)
            .max_content_height(340)
            .css_classes(["first-run-list"])
            .overflow(gtk::Overflow::Hidden)
            .child(&list_box)
            .build();

        let cards = gtk::Grid::builder()
            .column_spacing(10)
            .row_spacing(10)
            .column_homogeneous(true)
            .visible(false)
            .build();

        let total = label("", &["hint"]);
        total.set_halign(gtk::Align::Fill);
        total.set_visible(false);
        let note = label(CREDIT.tr(), &["hint"]);
        note.set_hexpand(true);
        let credit = label(CREDIT.tr(), &["hint"]);
        credit.set_justify(gtk::Justification::Center);
        credit.set_halign(gtk::Align::Center);
        credit.set_xalign(0.5);
        credit.set_visible(false);

        let not_now = gtk::Button::builder()
            .label(if recovery { CLOSE.tr() } else { NOT_NOW.tr() })
            .css_classes(["first-run-button"])
            .build();
        let download_content = line(8, &[]);
        download_content.append(&gtk::Image::from_icon_name("folder-download-symbolic"));
        download_content.append(&gtk::Label::new(Some(if recovery {
            DOWNLOAD.tr()
        } else {
            TITLE.tr()
        })));
        let download = gtk::Button::builder()
            .child(&download_content)
            .css_classes(["save"])
            .build();
        download.update_property(&[gtk::accessible::Property::Label(if recovery {
            DOWNLOAD.tr()
        } else {
            TITLE.tr()
        })]);
        let cancel = gtk::Button::builder()
            .label(CANCEL_ALL.tr())
            .css_classes(["first-run-button"])
            .visible(false)
            .build();
        let close = gtk::Button::builder()
            .label(CLOSE.tr())
            .css_classes(["save"])
            .visible(false)
            .build();
        let back = gtk::Button::with_label(BACK.tr());
        back.add_css_class("first-run-button");
        let forward = gtk::Button::with_label(CONTINUE.tr());
        forward.add_css_class("save");
        let start = gtk::Button::with_label(START.tr());
        start.add_css_class("save");
        for button in [&back, &forward, &start] {
            button.set_visible(false);
        }
        let buttons = line(10, &[]);
        buttons.set_valign(gtk::Align::Center);
        if !recovery {
            buttons.set_halign(gtk::Align::End);
            buttons.set_hexpand(true);
        }
        if recovery {
            buttons.append(&not_now);
        }
        for button in [&back, &forward, &download, &cancel, &close, &start] {
            buttons.append(button);
        }
        let footer = line(16, &[]);
        footer.append(&note);
        if !recovery {
            footer.append(&not_now);
        }
        footer.append(&buttons);

        let content = column(18, &[]);
        content.set_margin_top(26);
        content.set_margin_bottom(24);
        content.set_margin_start(28);
        content.set_margin_end(28);
        for widget in [
            indicator_row.upcast_ref::<gtk::Widget>(),
            hero.upcast_ref(),
            shortcuts.upcast_ref(),
            figures.upcast_ref(),
            progress.upcast_ref(),
            list.upcast_ref(),
            cards.upcast_ref(),
            total.upcast_ref(),
            how.upcast_ref(),
            ready.upcast_ref(),
            credit.upcast_ref(),
            footer.upcast_ref(),
        ] {
            content.append(widget);
        }

        let title = if recovery {
            TITLE.tr()
        } else {
            WINDOW_TITLE.tr()
        };
        let window = gtk::Window::builder()
            .title(title)
            .transient_for(parent)
            .default_width(560)
            .resizable(false)
            .hide_on_close(true)
            .titlebar(&crate::resident::header_bar(title))
            .child(&content)
            .css_classes(["addict", "settings", "first-run"])
            .build();
        let escape = gtk::EventControllerKey::new();
        let esc = window.downgrade();
        escape.connect_key_pressed(move |_, key, _, _| {
            if key == gtk::gdk::Key::Escape {
                if let Some(window) = esc.upgrade() {
                    window.close();
                }
                glib::Propagation::Stop
            } else {
                glib::Propagation::Proceed
            }
        });
        window.add_controller(escape);

        if let Some(my) = my {
            render_language(&my_language, &rendering, my);
        }
        let guard = rendering.clone();
        my_language.connect_selected_notify(move |dropdown| {
            if !guard.get()
                && let Some(chosen) = Language::ALL.get(dropdown.selected() as usize)
            {
                on_my_language(*chosen);
            }
        });
        download.connect_clicked(move |_| on_download());
        let closing = window.downgrade();
        not_now.connect_clicked(move |_| {
            on_not_now();
            if let Some(window) = closing.upgrade() {
                window.close();
            }
        });
        let cancel_all = on_cancel.clone();
        cancel.connect_clicked(move |_| cancel_all(None));
        let closing = window.downgrade();
        close.connect_clicked(move |_| {
            if let Some(window) = closing.upgrade() {
                window.close();
            }
        });
        let offer = Self {
            window,
            recovery,
            hero,
            indicator,
            indicator_row,
            step_dots,
            shortcuts,
            shortcut_rows,
            shortcut_action,
            configure: RefCell::new(None),
            total,
            how,
            ready,
            back,
            forward,
            start,
            done_mark,
            eyebrow,
            heading,
            lead,
            language,
            my_language,
            rendering,
            figures,
            progress,
            current,
            bytes,
            bar,
            counts,
            list,
            list_box,
            cards,
            rows: RefCell::new(Vec::new()),
            on_cancel,
            note,
            credit,
            footer,
            download,
            not_now,
            cancel,
            close,
        };
        offer.list(indexes);
        if !recovery {
            offer.listing(FirstRunStep::MyLanguage);
        }
        offer
    }

    pub fn connect_steps(
        &self,
        back: impl Fn() + 'static,
        forward: impl Fn() + 'static,
        start: impl Fn() + 'static,
        configure: impl Fn() + 'static,
        owner: addict_platform::shortcut::KeyOwner,
    ) {
        self.back.connect_clicked(move |_| back());
        self.forward.connect_clicked(move |_| forward());
        self.start.connect_clicked(move |_| start());
        let (line, button, status) = crate::settings::shortcut_configuration(owner, configure);
        self.shortcut_action.append(&line);
        self.shortcut_action.append(&status);
        *self.configure.borrow_mut() = Some((owner, button, status));
    }

    pub fn render_shortcut_action(&self, settings: &SettingsView) {
        use addict_engine::view::settings::change_sensitive;
        if let Some((owner, button, status)) = &*self.configure.borrow() {
            button.set_sensitive(
                *owner == addict_platform::shortcut::KeyOwner::Hyprland
                    || change_sensitive(
                        matches!(settings.binding, addict_engine::view::Binding::Bound),
                        settings.rebinding,
                    ),
            );
            if *owner == addict_platform::shortcut::KeyOwner::Portal {
                crate::settings::say_in(status, &settings.status_line);
            }
        }
    }

    pub fn listing(&self, step: FirstRunStep) {
        let language = step == FirstRunStep::MyLanguage;
        let shortcuts = step == FirstRunStep::Shortcuts;
        let confirm = step == FirstRunStep::Confirm;
        self.eyebrow.set_visible(language);
        self.heading.set_label(match step {
            FirstRunStep::MyLanguage => HEADING.tr(),
            FirstRunStep::Shortcuts => SHORTCUTS_HEADING.tr(),
            FirstRunStep::Confirm => TITLE.tr(),
        });
        if language {
            self.lead.set_label(LANGUAGE_BODY.tr());
        } else if confirm {
            self.lead.set_label(BODY.tr());
        }
        self.language.set_visible(language);
        self.shortcuts.set_visible(shortcuts);
        self.figures.set_visible(false);
        self.list.set_visible(confirm);
        self.total.set_visible(confirm);
        self.note.set_visible(false);
        self.back.set_visible(!language);
        self.forward.set_visible(!confirm);
        self.download.set_visible(confirm);
        self.focus_action();
    }

    pub fn first_run_text(&self, view: &FirstRunView, step: Option<FirstRunStep>) {
        self.indicator_row.set_visible(view.step_line.is_some());
        self.step_dots.set_label(match step {
            Some(FirstRunStep::MyLanguage) => "● ○ ○",
            Some(FirstRunStep::Shortcuts) => "● ● ○",
            _ => "● ● ●",
        });
        self.indicator
            .set_label(view.step_line.as_deref().unwrap_or_default());
        match step {
            Some(FirstRunStep::Shortcuts) => {
                self.lead.set_label(&view.shortcuts_body);
                while let Some(child) = self.shortcut_rows.first_child() {
                    self.shortcut_rows.remove(&child);
                }
                for shortcut in &view.shortcuts {
                    let row = line(12, &["first-run-card", "first-run-shortcut"]);
                    let text = column(4, &[]);
                    text.set_hexpand(true);
                    text.append(&label(shortcut.title, &["strong"]));
                    text.append(&label(shortcut.description, &["hint"]));
                    row.append(&text);
                    row.append(&label(&shortcut.binding, &["hint"]));
                    self.shortcut_rows.append(&row);
                }
            }
            Some(FirstRunStep::Confirm) => {
                self.total.set_label(&view.total_line);
                self.download.set_sensitive(!self.rows.borrow().is_empty());
            }
            Some(FirstRunStep::MyLanguage) => {}
            None => {
                self.ready.set_label(&view.ready_line);
                while let Some(child) = self.how.first_child() {
                    self.how.remove(&child);
                }
                self.how.append(&label(HOW_IT_WORKS.tr(), &["strong"]));
                for (index, point) in view.how_it_works.iter().enumerate() {
                    let point = label(&format!("{}. {point}", index + 1), &[]);
                    point.set_halign(gtk::Align::Fill);
                    self.how.append(&point);
                }
            }
        }
    }

    fn focus_action(&self) {
        if let Some(button) = [
            &self.forward,
            &self.download,
            &self.cancel,
            &self.start,
            &self.close,
            &self.not_now,
        ]
        .into_iter()
        .find(|button| button.is_visible() && button.is_sensitive())
        {
            self.window.set_default_widget(Some(button));
            button.grab_focus();
        }
    }

    /// The dialog lists `indexes`, grouped by language, in place of what it
    /// listed, and its figures and cards are theirs.
    pub fn list(&self, indexes: &[Published]) {
        for container in [&self.figures, &self.list_box] {
            while let Some(child) = container.first_child() {
                container.remove(&child);
            }
        }
        while let Some(child) = self.cards.first_child() {
            self.cards.remove(&child);
        }
        self.figures.append(&figures_card(indexes));
        self.eyebrow
            .set_label(&eyebrow_text(self.recovery, indexes.len()));
        let groups = groups(indexes);
        let mut rows = Vec::new();
        for group in &groups {
            let head = line(12, &["group-head"]);
            let name = single(group.name, &["section-label"]);
            name.set_hexpand(true);
            head.append(&name);
            head.append(&single(
                &group_text(&group.indexes),
                &["hint", "group-size"],
            ));
            self.list_box.append(&head);
            for published in &group.indexes {
                let row = source_row(published, &self.on_cancel);
                self.list_box.append(&row.line);
                rows.push(row);
            }
        }
        for (i, group) in groups.iter().enumerate() {
            let i = i32::try_from(i).unwrap_or(i32::MAX);
            self.cards.attach(&group_card(group), i % 2, i / 2, 1, 1);
        }
        *self.rows.borrow_mut() = rows;
    }

    /// Shows `language` in the my-language choice without choosing it.
    pub fn render_my_language(&self, language: Language) {
        render_language(&self.my_language, &self.rendering, language);
    }

    #[cfg(test)]
    pub(crate) fn first_run_actions(&self) -> (&gtk::Button, &gtk::Button, &gtk::Box) {
        (&self.download, &self.start, &self.how)
    }

    #[cfg(test)]
    pub(crate) fn step_controls(&self) -> (&gtk::Button, &gtk::Button, &gtk::Label, &gtk::Label) {
        (&self.back, &self.forward, &self.indicator, &self.total)
    }

    #[cfg(test)]
    pub(crate) fn my_language(&self) -> &gtk::DropDown {
        &self.my_language
    }

    /// The names of the rows, in their order.
    #[cfg(test)]
    pub(crate) fn listed(&self) -> Vec<String> {
        self.rows
            .borrow()
            .iter()
            .map(|row| row.name.clone())
            .collect()
    }

    /// Whether the my-language choice is shown.
    #[cfg(test)]
    pub(crate) fn shows_my_language(&self) -> bool {
        self.language.is_visible()
    }

    #[cfg(test)]
    pub(crate) fn window(&self) -> &gtk::Window {
        &self.window
    }

    /// Closes the dialog: a recovery offer left with nothing to list.
    pub fn close(&self) {
        self.window.close();
    }

    /// Shows the dialog and focuses the current action.
    pub fn present(&self) {
        self.window.present();
        self.focus_action();
    }

    /// The installs run: the figures give way to the progress card, and
    /// Download and Not now to Cancel all.
    pub fn installing(&self) {
        self.eyebrow.remove_css_class("warn");
        self.eyebrow.add_css_class("accent");
        self.heading.set_label(INSTALLING_HEADING.tr());
        self.lead.set_label(INSTALLING_BODY.tr());
        self.language.set_visible(false);
        self.shortcuts.set_visible(false);
        self.back.set_visible(false);
        self.forward.set_visible(false);
        self.list.set_visible(true);
        self.eyebrow.set_visible(self.recovery);
        self.how.set_visible(!self.recovery);
        self.total.set_visible(false);
        self.note.set_visible(self.recovery);
        self.figures.set_visible(false);
        self.progress.set_visible(true);
        self.note.set_label(RETRY.tr());
        self.download.set_visible(false);
        self.not_now.set_visible(false);
        self.cancel.set_visible(true);
        self.focus_action();
    }

    /// Every row says where its source stands in `queue`, and the card
    /// above them how the whole stands.
    pub fn show(&self, queue: &Queue) {
        for (published, state) in queue.rows() {
            self.show_row(&published.name, state, published.size);
        }
        let progress = progress(queue);
        self.current.set_label(&progress.current);
        self.bytes.set_label(&progress.bytes);
        self.bar.set_fraction(progress.fraction);
        self.counts.set_label(&progress.counts);
        if let Some(step) = &progress.step {
            self.eyebrow.set_label(step);
        }
    }

    /// The row of `name` says `state`, for an asset of `size` bytes. Its
    /// Cancel is there while the source has not ended.
    pub fn show_row(&self, name: &str, state: &RowState, size: u64) {
        let rows = self.rows.borrow();
        let Some(row) = rows.iter().find(|row| row.name == name) else {
            return;
        };
        row.line.remove_css_class("running");
        row.status.set_css_classes(&["row-status"]);
        row.icon.set_visible(false);
        row.bar.set_visible(false);
        let status = if !self.recovery && matches!(state, RowState::Running { .. }) {
            INSTALLING.tr().to_owned()
        } else {
            state.text(size)
        };
        row.status.set_label(&status);
        match state {
            RowState::Running { received } => {
                row.line.add_css_class("running");
                row.status.add_css_class("running");
                row.bar.set_visible(true);
                row.bar
                    .set_fraction(percent(*received, size) as f64 / 100.0);
            }
            RowState::Installed => {
                row.icon.set_visible(true);
                row.status.add_css_class("good");
            }
            RowState::Failed(message) => {
                row.status.add_css_class("failed");
                row.sub.set_label(&reason_text(name, message));
                row.sub.add_css_class("failed");
                row.sub.set_tooltip_text(Some(message));
                row.sub.set_visible(true);
            }
            RowState::Queued | RowState::Cancelled => {}
        }
        row.cancel.set_visible(state.is_open());
    }

    /// Renders the final result. The controller's presentation counter
    /// determines when the window is shown again.
    pub fn ended(&self, heading: &str, line: &str, complete: bool) {
        self.heading.set_label(heading);
        if complete && !self.recovery {
            self.lead.set_label(READY_BODY.tr());
        } else {
            self.lead.set_label(line);
        }
        self.eyebrow.set_visible(false);
        self.indicator_row.set_visible(false);
        self.how.set_visible(false);
        self.figures.set_visible(false);
        self.progress.set_visible(false);
        for row in self.rows.borrow().iter() {
            row.cancel.set_visible(false);
        }
        if complete {
            self.done_mark.set_visible(true);
            self.hero.set_halign(gtk::Align::Center);
            for text in [&self.heading, &self.lead] {
                text.set_halign(gtk::Align::Center);
                text.set_justify(gtk::Justification::Center);
                text.set_xalign(0.5);
            }
            self.list.set_visible(false);
            self.cards.set_visible(self.recovery);
            self.note.set_visible(false);
            self.credit.set_visible(true);
            self.footer.set_halign(gtk::Align::Center);
            if !self.recovery {
                self.ready.set_visible(true);
            }
        } else {
            self.note.set_visible(true);
            self.note.set_label(if self.recovery {
                CREDIT.tr()
            } else {
                AFTER_FAILURE.tr()
            });
        }
        self.download.set_visible(false);
        self.not_now.set_visible(false);
        self.cancel.set_visible(false);
        self.start.set_visible(complete && !self.recovery);
        self.close.set_visible(!self.start.is_visible());
        self.focus_action();
    }
}

impl Drop for Offer {
    fn drop(&mut self) {
        self.window.destroy();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "needs a display; run alone"]
    fn first_run_renders_and_clears_portal_shortcut_status() {
        gtk::init().expect("a display");
        let parent = gtk::Window::new();
        let offer = Offer::new(
            &parent,
            &[],
            false,
            Some(Language::Ru),
            |_| {},
            || {},
            || {},
            |_| {},
        );
        offer.connect_steps(
            || {},
            || {},
            || {},
            || {},
            addict_platform::shortcut::KeyOwner::Portal,
        );
        offer.listing(FirstRunStep::Shortcuts);
        let mut settings = addict_controller::ViewState::default().settings;
        settings.status_line = addict_engine::view::settings::REBINDING.tr().to_owned();
        offer.render_shortcut_action(&settings);

        let status = offer.configure.borrow().as_ref().unwrap().2.clone();
        assert!(status.get_visible());
        assert_eq!(status.label(), "Choose the keys in the system's dialog.");

        settings.status_line.clear();
        offer.render_shortcut_action(&settings);
        assert!(!status.get_visible());
        assert_eq!(status.label(), "");
    }

    /// An entry of `name` whose asset has `size` bytes.
    fn entry(name: &str, size: u64) -> Published {
        Published {
            name: name.to_owned(),
            format: addict_dictionary::format::VERSION,
            size,
            sha256: "0".repeat(64),
        }
    }

    /// Draws the dialog into the PNG file `ADDICT_SHOT` names: as offered,
    /// or, with `ADDICT_SHOT_STATE=installing` or `ended`, in that state.
    /// Run by hand, and alone, as `draws_the_window_into_a_png` is;
    /// `ADDICT_SHOT_LANGUAGE=es`, `ca` or `ru` draws it in that language, and
    /// `ADDICT_SHOT_SCHEME=dark` or `light` draws it in that scheme.
    #[test]
    #[ignore = "opens a window; run alone with ADDICT_SHOT=<file.png>"]
    fn draws_the_offer_into_a_png() {
        let path = std::env::var("ADDICT_SHOT").expect("ADDICT_SHOT");
        crate::locale::set_for_shot();
        gtk::init().expect("a display");
        crate::style::install();
        let scheme = match std::env::var("ADDICT_SHOT_SCHEME").as_deref() {
            Ok("dark") => Some(gtk::InterfaceColorScheme::Dark),
            Ok("light") => Some(gtk::InterfaceColorScheme::Light),
            _ => None,
        };
        if let Some(scheme) = scheme {
            gtk::Settings::default()
                .expect("settings")
                .set_gtk_interface_color_scheme(scheme);
        }
        let parent = gtk::Window::new();
        let indexes: Vec<Published> = [
            ("oewn", 5_936_412),
            ("freedict", 4_477_832),
            ("wikdict-es-ru", 455_188),
            ("kaikki-es-Espanol", 31_450_328),
            ("omw-es", 2_990_976),
            ("kaikki-en-Spanish", 24_882_036),
            ("wikdict-ca-ru", 283_076),
            ("dbnary-ca", 12_662_468),
            ("sinonims-cat", 1_466_508),
            ("kaikki-en-Catalan", 6_575_224),
            ("wikdict-ru-en", 1_474_032),
            ("wikdict-ru-es", 511_408),
            ("wikdict-ru-ca", 361_780),
        ]
        .into_iter()
        .map(|(name, size)| entry(name, size))
        .collect();
        let offer = Offer::new(
            &parent,
            &indexes,
            false,
            Some(Language::Ru),
            |_| {},
            || {},
            || {},
            |_| {},
        );
        offer.present();
        let state = std::env::var("ADDICT_SHOT_STATE");
        let (step, step_line) = match state.as_deref() {
            Ok("shortcuts") => (Some(FirstRunStep::Shortcuts), Some(step_text(2))),
            Ok("confirm") => (Some(FirstRunStep::Confirm), Some(step_text(3))),
            Ok("installing") => (None, Some(step_text(3))),
            Ok("complete" | "ended") => (None, None),
            _ => (Some(FirstRunStep::MyLanguage), Some(step_text(1))),
        };
        offer.connect_steps(
            || {},
            || {},
            || {},
            || {},
            addict_platform::shortcut::KeyOwner::Portal,
        );
        if let Some(step) = step {
            offer.listing(step);
        }
        offer.first_run_text(
            &FirstRunView {
                step_line,
                total_line: total_text(Language::Ru, &indexes),
                shortcuts_body: "They work in every app.".into(),
                shortcuts: vec![
                    addict_controller::FirstRunShortcut {
                        title: addict_engine::view::settings::READ_SHORTCUT.tr(),
                        description: READ_DESCRIPTION.tr(),
                        binding: "Super+Q".into(),
                    },
                    addict_controller::FirstRunShortcut {
                        title: addict_engine::view::settings::CAPTURE_SHORTCUT.tr(),
                        description: CAPTURE_DESCRIPTION.tr(),
                        binding: "Super+Shift+Q".into(),
                    },
                ],
                how_it_works: how_it_works("Super+Q", Some("Super+Shift+Q"), None),
                ready_line: ready_text("Addict lives in the tray.", "Super+Q"),
            },
            step,
        );
        let mut queue = Queue::new(indexes);
        if state.as_deref() == Ok("complete") {
            offer.installing();
            while let Some(published) = queue.next() {
                queue.finished(&published.name, Ok(()));
            }
            offer.show(&queue);
            offer.ended(ended_heading(&queue), &summary_text(&queue), true);
        } else if matches!(state.as_deref(), Ok("installing" | "ended")) {
            offer.installing();
            queue.next();
            queue.finished("oewn", Ok(()));
            queue.next();
            queue.finished("freedict", Ok(()));
            queue.next();
            queue.finished(
                "wikdict-es-ru",
                Err("cannot download wikdict-es-ru: the server answered HTTP 503".to_owned()),
            );
            queue.next();
            queue.progress("kaikki-es-Espanol", 20_128_210);
            if state.as_deref() == Ok("ended") {
                queue.cancel_all();
            }
            offer.show(&queue);
            if state.as_deref() == Ok("ended") {
                offer.ended(ended_heading(&queue), &summary_text(&queue), false);
            }
        }
        let context = glib::MainContext::default();
        let until = std::time::Instant::now() + std::time::Duration::from_millis(1500);
        while std::time::Instant::now() < until {
            context.iteration(false);
        }
        let window = &offer.window;
        let (width, height) = (window.width(), window.height());
        let paintable = gtk::WidgetPaintable::new(Some(window));
        let snapshot = gtk::Snapshot::new();
        paintable.snapshot(&snapshot, f64::from(width), f64::from(height));
        let node = snapshot.to_node().expect("something drawn");
        let renderer = window
            .native()
            .expect("a native")
            .renderer()
            .expect("a renderer");
        let texture = renderer.render_texture(&node, None);
        texture.save_to_png(&path).expect("the PNG");
        window.destroy();
        parent.destroy();
    }
}
