use addict_dictionary::sources;
use addict_engine::view::about;
use addict_ffi::{about_info, shell_quit_limit_ms};

#[test]
fn about_uses_the_same_text_and_every_credit_row_as_gtk() {
    let info = about_info();
    assert_eq!(info.summary, about::SUMMARY);
    assert_eq!(info.summary, "A contextual dictionary for your desktop.");
    assert_eq!(info.name, about::NAME);
    assert_eq!(info.version, about::version());
    assert_eq!(info.license, about::license());
    assert_eq!(info.repository, about::REPOSITORY);
    assert_eq!(info.repository_text, about::repository_text());
    assert_eq!(info.sections.len(), sources::SECTIONS.len());
    for (section, (title, rows)) in info.sections.iter().zip(sources::SECTIONS) {
        assert_eq!(section.title, title);
        assert_eq!(section.rows.len(), rows.len());
        for (credit, row) in section.rows.iter().zip(rows) {
            assert_eq!(credit.name, row.index);
            assert_eq!(credit.credit, row.credit);
            assert_eq!(credit.license, row.license);
        }
    }
    assert_eq!(shell_quit_limit_ms(), 2_000);
}
