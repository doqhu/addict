use addict_dictionary::sources;
use addict_engine::view::about;

#[derive(uniffi::Record)]
pub struct AboutInfo {
    pub name: String,
    pub summary: String,
    pub version: String,
    pub license: String,
    pub repository: String,
    pub repository_text: String,
    pub window_title: String,
    pub about_label: String,
    pub credits_label: String,
    pub version_label: String,
    pub license_label: String,
    pub source_label: String,
    pub sections: Vec<CreditSection>,
}

#[derive(uniffi::Record)]
pub struct CreditSection {
    pub title: String,
    pub rows: Vec<CreditRow>,
}

#[derive(uniffi::Record)]
pub struct CreditRow {
    pub name: String,
    pub credit: String,
    pub license: String,
}

#[uniffi::export]
pub fn about_info() -> AboutInfo {
    AboutInfo {
        name: about::NAME.into(),
        summary: about::SUMMARY.tr().into(),
        version: about::version().into(),
        license: about::license().into(),
        repository: about::REPOSITORY.into(),
        repository_text: about::repository_text().into(),
        window_title: about::WINDOW_TITLE.tr().into(),
        about_label: about::ABOUT_LABEL.tr().into(),
        credits_label: about::CREDITS_LABEL.tr().into(),
        version_label: about::VERSION_LABEL.tr().into(),
        license_label: about::LICENSE_LABEL.tr().into(),
        source_label: about::SOURCE_LABEL.tr().into(),
        sections: sources::SECTIONS
            .iter()
            .map(|(title, rows)| CreditSection {
                title: (*title).into(),
                rows: rows
                    .iter()
                    .map(|row| CreditRow {
                        name: row.index.into(),
                        credit: row.credit.into(),
                        license: row.license.into(),
                    })
                    .collect(),
            })
            .chain(std::iter::once(software()))
            .collect(),
    }
}

/// Software only the Mac app ships, so it stays out of the shared sources
/// and `CREDITS`. Sparkle's licence file, at its 2.10.1 tag, names MIT for
/// Sparkle and sais-lite, BSD-2-Clause for bsdiff and SUSignatureVerifier,
/// and zlib for its Ed25519 code.
fn software() -> CreditSection {
    CreditSection {
        title: addict_core::tr!("Software").into(),
        rows: vec![CreditRow {
            name: "Sparkle".into(),
            credit: "Sparkle Project (https://sparkle-project.org)".into(),
            license: "MIT; BSD-2-Clause; Zlib".into(),
        }],
    }
}
