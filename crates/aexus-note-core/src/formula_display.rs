//! Presentation-only port of AexusCore's LaTeXDisplayFormatter.
//! Shared by graph titles and the editable labels of subpage links.

mod commands;
mod numeric;
mod scripts;
mod spans;
mod structure;
mod tables;

use unicode_segmentation::UnicodeSegmentation;

pub(super) const LITERAL_LBRACE: &str = "\u{E000}";
pub(super) const LITERAL_RBRACE: &str = "\u{E001}";

fn restore_literal_braces(text: String) -> String {
    if text.contains(LITERAL_LBRACE) || text.contains(LITERAL_RBRACE) {
        text.replace(LITERAL_LBRACE, "{").replace(LITERAL_RBRACE, "}")
    } else {
        text
    }
}

pub fn format_formula_display(raw: &str) -> String {
    if raw.is_empty() || !raw.contains(['\\', '_', '^', '$']) {
        return raw.to_owned();
    }
    // Some pasted display-math titles have the literal expanded delimiter
    // instead of "$$". Only unwrap it around a recognized formula.
    let raw = raw.strip_prefix("70711").and_then(|s| s.strip_suffix("70711"))
        .filter(|s| commands::recognized(s) || scripts::candidate(s, true) || scripts::candidate(s, false))
        .unwrap_or(raw);
    if !raw.contains(['\\', '$', '^']) && !scripts::candidate(raw, true) {
        return raw.to_owned();
    }
    let text = if raw.contains('$') {
        spans::dollar_delimited(raw)
    } else {
        raw.to_owned()
    };
    let bare_tex =
        commands::recognized(&text) || text.contains("_{") || text.contains("^{");
    if !bare_tex && !scripts::candidate(&text, true) && !scripts::candidate(&text, false) {
        return restore_literal_braces(text);
    }
    restore_literal_braces(math_fragment(&text, bare_tex))
}

fn math_fragment(input: &str, strip_braces: bool) -> String {
    // Only dollar_delimited consumes matched delimiters. A remaining '$'
    // may be a price alongside a formula in the same title.
    let mut text = structure::fold_environments(input);
    text = structure::expand_structured(&text);
    text = commands::replace(&text);
    text = scripts::convert(&text);
    if strip_braces {
        text = text.replace("{}", "");
        if !text.contains("{ ") {
            text = text.replace(['{', '}'], "");
        }
    }
    normalize_whitespace(&text)
}

fn normalize_whitespace(input: &str) -> String {
    let mut output = String::with_capacity(input.len());
    let mut previous_space = false;
    for value in graphemes(input) {
        if matches!(value, " " | "\t") {
            if !previous_space {
                output.push(' ');
                previous_space = true;
            }
        } else {
            if matches!(value, "," | ";") && previous_space && output.ends_with(' ') {
                output.pop();
            }
            output.push_str(value);
            previous_space = false;
        }
    }
    trim_spaces(&output).to_owned()
}

fn graphemes(input: &str) -> Vec<&str> {
    input.graphemes(true).collect()
}

fn letter(value: &str) -> bool {
    value.chars().next().is_some_and(|c| c.is_ascii_alphabetic())
}

fn latin_letter(value: &str) -> bool {
    value.chars().next().is_some_and(|c| {
        c.is_ascii_alphabetic() || (('\u{00C0}'..='\u{024F}').contains(&c) && c.is_alphabetic())
    })
}

fn numeric(value: &str) -> bool {
    value.chars().next().is_some_and(numeric::is_numeric)
}

fn whitespace(value: &str) -> bool {
    value.chars().next().is_some_and(char::is_whitespace)
}

/// Foundation CharacterSet.whitespaces does not remove line endings.
fn trim_spaces(value: &str) -> &str {
    value.trim_matches(|character| {
        matches!(
            character,
            '\t' | ' ' | '\u{00a0}' | '\u{1680}' | '\u{2000}'..='\u{200a}'
                | '\u{202f}' | '\u{205f}' | '\u{3000}'
        )
    })
}

fn read_argument(chars: &[&str], index: usize) -> Option<(String, usize)> {
    let mut cursor = index;
    while cursor < chars.len() && whitespace(chars[cursor]) {
        cursor += 1;
    }
    let value = *chars.get(cursor)?;
    if value == "{" {
        let start = cursor + 1;
        let mut end = start;
        let mut depth = 1;
        while end < chars.len() {
            if chars[end] == "\\" && end + 1 < chars.len() {
                end += 2;
                continue;
            }
            if chars[end] == "{" {
                depth += 1;
            } else if chars[end] == "}" {
                depth -= 1;
                if depth == 0 {
                    return Some((chars[start..end].concat(), end + 1));
                }
            }
            end += 1;
        }
        return Some((chars[start..].concat(), chars.len()));
    }
    if value == "\\" {
        let mut end = cursor + 1;
        while end < chars.len() && letter(chars[end]) {
            end += 1;
        }
        if end == cursor + 1 && end < chars.len() {
            end += 1;
        }
        return Some((chars[cursor..end].concat(), end));
    }
    Some((value.to_owned(), cursor + 1))
}

#[cfg(test)]
mod tests {
    use super::format_formula_display;

    #[test]
    fn cjk_adjacent_latex_converts_while_snake_case_is_preserved() {
        assert_eq!(format_formula_display("向量x_1"), "向量x₁");
        assert_eq!(format_formula_display("x_1的性质"), "x₁的性质");
        assert_eq!(format_formula_display("向量x_i与y_2的和"), "向量xᵢ与y₂的和");
        assert_eq!(format_formula_display("e^x的导数"), "eˣ的导数");
        assert_eq!(format_formula_display(r"\alpha的性质"), "α的性质");
        assert_eq!(format_formula_display("向量_1"), "向量_1");
        assert_eq!(format_formula_display("snake_case_v2"), "snake_case_v2");
        assert_eq!(format_formula_display("snake_case_identifier_v2"), "snake_case_identifier_v2");
        assert_eq!(format_formula_display("x_1_label"), "x_1_label");
        assert_eq!(format_formula_display("foo_bar"), "foo_bar");
    }

    #[test]
    fn nested_braced_scripts_recurse_cleanly() {
        assert_eq!(format_formula_display("e^{x^2}"), "e^(x²)");
        assert_eq!(format_formula_display("x_{a_1}"), "xₐ₁");
        assert_eq!(format_formula_display("e^{x^{y^2}}"), "e^(x^(y²))");
        assert_eq!(format_formula_display("a_{i_1 + i_2}"), "aᵢ₁₊ᵢ₂");
        assert_eq!(format_formula_display("x_{z_1}"), "x_z₁");
        assert_eq!(format_formula_display("e^{2x}"), "e²ˣ");
        assert_eq!(format_formula_display("a_{ij}"), "aᵢⱼ");
    }

    #[test]
    fn escaped_set_braces_survive_brace_stripping() {
        assert_eq!(format_formula_display(r"S = \{x_1, x_2\}"), "S = {x₁, x₂}");
        assert_eq!(format_formula_display(r"$S = \{x_1, x_2\}$"), "S = {x₁, x₂}");
        assert_eq!(format_formula_display(r"\lbrace x_1 \rbrace"), "{ x₁ }");
        assert_eq!(
            format_formula_display(r"\lbrace x_1, x_2 \rbrace \subset \mathbb{R}"),
            "{ x₁, x₂ } ⊂ ℝ"
        );
        assert_eq!(format_formula_display(r"\{x_1, x_2\}^2"), "{x₁, x₂}²");
        assert_eq!(
            format_formula_display(r"$S = \{x_1\}$ and \alpha"),
            "S = {x₁} and α"
        );
    }

    #[test]
    fn numeric_coefficient_subscripts_convert_without_breaking_identifiers() {
        assert_eq!(format_formula_display("y_1 = 2x_1"), "y₁ = 2x₁");
        assert_eq!(format_formula_display("$3a_n + 2b_n$"), "3aₙ + 2bₙ");
        assert_eq!(format_formula_display("3a_n"), "3aₙ");
        assert_eq!(format_formula_display("12x_1"), "12x₁");
        assert_eq!(format_formula_display("系数2x_1"), "系数2x₁");
        assert_eq!(format_formula_display("v2x_1"), "v2x_1");
        assert_eq!(format_formula_display("v12x_1"), "v12x_1");
        assert_eq!(format_formula_display("v2_beta"), "v2_beta");
        assert_eq!(format_formula_display("snake_case_v2"), "snake_case_v2");
        assert_eq!(format_formula_display("_2x_1"), "_2x_1");
        assert_eq!(format_formula_display("@2x_1"), "@2x_1");
    }
}
