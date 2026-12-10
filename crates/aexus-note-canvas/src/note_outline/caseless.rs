//! Unicode D145 canonical caseless matching for first-title suppression.
//! Normalize before folding so U+0345 cannot move an accent onto a new starter.

use super::casefold_data;
use unicode_normalization::UnicodeNormalization;

pub(super) fn equal(left: &str, right: &str) -> bool {
    if left == right {
        return true;
    }
    if left.is_ascii() && right.is_ascii() {
        return left.eq_ignore_ascii_case(right);
    }
    canonical_fold(left).eq(canonical_fold(right))
}

fn canonical_fold(input: &str) -> impl Iterator<Item = char> + '_ {
    input
        .nfd()
        .flat_map(|character| {
            let mapped = casefold_data::lookup(character);
            // C/F mappings are complete replacements; unlisted scalars retain
            // their original value, including uppercase Cherokee characters.
            mapped
                .is_none()
                .then_some(character)
                .into_iter()
                .chain(mapped.unwrap_or("").chars())
        })
        .nfd()
}

#[cfg(test)]
mod tests {
    use super::equal;

    #[test]
    fn ascii_fast_paths_keep_punctuation_and_length() {
        assert!(equal("", ""));
        assert!(equal("Page_42", "pAGE_42"));
        assert!(!equal("notes", "note"));
        assert!(!equal("page-42", "page_42"));
    }

    #[test]
    fn canonical_equivalence_preserves_accents() {
        assert!(equal("\u{00c9}", "E\u{0301}"));
        assert!(equal("CAF\u{00c9}", "cafe\u{0301}"));
        assert!(!equal("caf\u{00e9}", "cafe"));
    }

    #[test]
    fn full_casefold_expands_sharp_s() {
        assert!(equal("Stra\u{00df}e", "STRASSE"));
        assert!(equal("\u{1e9e}", "ss"));
        assert!(!equal("Stra\u{00df}e", "STRASE"));
    }

    #[test]
    fn greek_sigma_forms_match() {
        assert!(equal("\u{03c2}", "\u{03c3}"));
        assert!(equal("\u{03a3}", "\u{03c2}"));
    }

    #[test]
    fn ypogegrammeni_is_reordered_before_folding() {
        // NFD moves the acute (ccc 230) before ypogegrammeni (ccc 240).
        // Folding then turns U+0345 into the separate iota starter.
        assert!(equal("\u{03b1}\u{0345}\u{0301}", "\u{03ac}\u{03b9}"));
        assert!(equal("\u{03b1}\u{0301}\u{0345}", "\u{03ac}\u{03b9}"));
        assert!(!equal("\u{03b1}\u{0345}\u{0301}", "\u{03b1}\u{03b9}\u{0301}"));
    }

    #[test]
    fn default_fold_keeps_turkic_distinctions() {
        assert!(equal("\u{0130}", "i\u{0307}"));
        assert!(!equal("\u{0130}", "i"));
        assert!(!equal("I", "\u{0131}"));
    }

    #[test]
    fn compatibility_forms_stay_distinct() {
        assert!(equal("\u{24b6}", "\u{24d0}"));
        assert!(!equal("\u{24b6}", "a"));
        assert!(!equal("\u{24d0}", "A"));
    }

    #[test]
    fn unmapped_scalars_remain_original() {
        assert!(equal("\u{13a0}", "\u{ab70}"));
        assert!(equal("A\u{1f9ea}笔记", "a\u{1f9ea}笔记"));
        assert!(!equal("A\u{1f9ea}笔记", "a\u{1f52c}笔记"));
    }

    #[test]
    fn outline_skips_caseless_body_title_without_consuming_section_ids() {
        for (title, first_body) in [
            ("Stra\u{00df}e", "STRASSE"),
            ("\u{00c9}", "E\u{0301}"),
        ] {
            let payload = serde_json::json!({
                "note": {
                    "id": "00000000-0000-0000-0000-000000000001",
                    "title": title,
                    "document": {
                        "segments": [{
                            "richText": {
                                "paragraphs": [
                                    {
                                        "id": "00000000-0000-0000-0000-000000000002",
                                        "style": "body",
                                        "runs": [{"text": first_body}]
                                    },
                                    {
                                        "id": "00000000-0000-0000-0000-000000000003",
                                        "style": "heading",
                                        "runs": [{"text": "Section"}]
                                    },
                                    {
                                        "id": "00000000-0000-0000-0000-000000000004",
                                        "style": "subheading",
                                        "runs": [{"text": "Detail"}]
                                    }
                                ]
                            }
                        }]
                    }
                }
            });
            let compiled = super::super::compile(&payload)
                .expect("A rich-text note must compile into an outline.");
            assert_eq!(compiled["nodeCount"].as_u64(), Some(3), "{title:?}");
            assert_eq!(compiled["edgeCount"].as_u64(), Some(2), "{title:?}");
            let xml = compiled["xml"].as_str().expect("The outline includes XML.");
            for id in ["sec_1", "sec_2", "root_0"] {
                assert!(xml.contains(&format!("id=\"{id}\"")), "{title:?}: {id}");
            }
            assert!(!xml.contains("id=\"sec_3\""), "{title:?}");
        }
    }
}
