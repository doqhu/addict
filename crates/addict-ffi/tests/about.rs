use addict_dictionary::sources;
use addict_engine::view::about;
use addict_ffi::{about_info, shell_quit_limit_ms};

#[test]
fn about_uses_the_same_text_and_every_credit_row_as_gtk_then_the_mac_software() {
    let info = about_info();
    assert_eq!(info.summary, about::SUMMARY.tr());
    assert_eq!(info.summary, "A contextual dictionary for your desktop.");
    assert_eq!(info.name, about::NAME);
    assert_eq!(info.version, about::version());
    assert_eq!(info.license, about::license());
    assert_eq!(info.repository, about::REPOSITORY);
    assert_eq!(info.repository_text, about::repository_text());
    // The shared sections, then the Mac-only software.
    assert_eq!(info.sections.len(), sources::SECTIONS.len() + 1);
    for (section, (title, rows)) in info.sections.iter().zip(sources::SECTIONS) {
        assert_eq!(section.title, title.tr());
        assert_eq!(section.rows.len(), rows.len());
        for (credit, row) in section.rows.iter().zip(rows) {
            assert_eq!(credit.name, row.index);
            assert_eq!(credit.credit, row.credit);
            assert_eq!(credit.license, row.license);
        }
    }
    let software = info.sections.last().unwrap();
    assert_eq!(software.title, "Software");
    assert_eq!(software.rows.len(), 1);
    assert_eq!(software.rows[0].name, "Sparkle");
    assert_eq!(
        software.rows[0].credit,
        "Sparkle Project (https://sparkle-project.org)"
    );
    assert_eq!(software.rows[0].license, "MIT; BSD-2-Clause; Zlib");
    assert_eq!(shell_quit_limit_ms(), 2_000);
}
