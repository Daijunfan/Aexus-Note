use super::graph_title;

#[test]
fn original_linear_algebra_labels_match() {
    for (source, expected) in [
        (
            r"x_1 = e_1, \quad x_2 = e_2, \quad x_3 = e_3, \quad x_4 = e_4",
            "x₁ = e₁, x₂ = e₂, x₃ = e₃, x₄ = e₄",
        ),
        (
            r"\xi_1, \xi_2 \in V_1 \cap V_2 \subset \mathbb{R}^4",
            "ξ₁, ξ₂ ∈ V₁ ∩ V₂ ⊂ ℝ⁴",
        ),
        (
            r"R^4 \to R^3, \quad \lambda_1 \neq \lambda_2",
            "R⁴ → R³, λ₁ ≠ λ₂",
        ),
        (r"E_{12}, E_{21}, E_{22} \in M_2(\mathbb{R})", "E₁₂, E₂₁, E₂₂ ∈ M₂(ℝ)"),
        (r"A^{-1} = \frac{1}{\det(A)} A^T", "A⁻¹ = 1/det(A) Aᵀ"),
    ] {
        assert_eq!(graph_title(source), expected, "{source}");
    }
}

#[test]
fn original_structured_math_labels_match() {
    for (source, expected) in [
        (r"\dfrac{a + b}{c}", "(a + b)/c"),
        (r"\sqrt{x^2 + y^2}", "√(x² + y²)"),
        (r"\begin{bmatrix} 1 & 0 \\ 0 & 1 \end{bmatrix}", "[1, 0; 0, 1]"),
        (r"设 $\xi_1 \in V_1 \cap V_2$ 且 $\|x\| \le 1$", "设 ξ₁ ∈ V₁ ∩ V₂ 且 ‖x‖ ≤ 1"),
        (
            r"\forall x \in \mathbb{R}, \exists y \ge 0 \implies x \cdot y \to \infty",
            "∀ x ∈ ℝ, ∃ y ≥ 0 ⇒ x · y → ∞",
        ),
    ] {
        assert_eq!(graph_title(source), expected, "{source}");
    }
}

#[test]
fn original_non_math_labels_remain_untouched() {
    for source in [
        "@djf_mac @research-execution",
        "aexus_notes.sqlite",
        "snake_case_identifier_v2",
        r#"{"status": "ok", "count": 42}"#,
        "Budget is $10 and $20 total",
        "如果两个线性变换对每个基向量的作用都相同",
    ] {
        assert_eq!(graph_title(source), source);
    }
}

#[test]
fn swift_character_properties_cover_numeric_ideographs_and_combining_space() {
    assert_eq!(graph_title(r"\sqrt{三三}"), "√三三");
    assert_eq!(graph_title("$三 个$"), "$三 个$");
    assert_eq!(graph_title("\\frac \u{0301}{1}{2}"), "1/2");
}
