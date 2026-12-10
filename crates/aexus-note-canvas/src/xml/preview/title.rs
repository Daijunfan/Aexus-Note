use regex::Regex;
use std::sync::LazyLock;

static SPEC_FOOTER: LazyLock<Option<Regex>> = LazyLock::new(|| {
    Regex::new(r#"(?is)<div[^>]*\bdata-aexus-spec\s*=\s*["']1["'][^>]*>.*?</div>"#).ok()
});
static LATEX_FOOTER: LazyLock<Option<Regex>> = LazyLock::new(|| {
    Regex::new(r"(?is)<hr\b[^>]*>\s*\$\$.*$").ok()
});

/// DrawioLabelSanitizer.primaryNoteTitle, retaining the shared plainTitle rules.
pub(super) fn primary(raw: &str) -> String {
    let mut label = raw.to_owned();
    if raw.contains('<') {
        for pattern in [&SPEC_FOOTER, &LATEX_FOOTER] {
            if let Some(regex) = pattern.as_ref() {
                label = regex.replace_all(&label, "").into_owned();
            }
        }
    }
    crate::xml::plain_label(&label)
}
