import XCTest
@testable import AexusCore

final class LaTeXDisplayFormatterTests: XCTestCase {

    func testUserRealMathNotesFormatCleanly() {
        // Exact user real-world linear algebra notes
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"x_1 = e_1, \quad x_2 = e_2, \quad x_3 = e_3, \quad x_4 = e_4"#),
            "x₁ = e₁, x₂ = e₂, x₃ = e₃, x₄ = e₄"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"\xi_1, \xi_2 \in V_1 \cap V_2 \subset \mathbb{R}^4"#),
            "ξ₁, ξ₂ ∈ V₁ ∩ V₂ ⊂ ℝ⁴"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"R^4 \to R^3, \quad \lambda_1 \neq \lambda_2"#),
            "R⁴ → R³, λ₁ ≠ λ₂"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"E_{12}, E_{21}, E_{22} \in M_2(\mathbb{R})"#),
            "E₁₂, E₂₁, E₂₂ ∈ M₂(ℝ)"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"A^{-1} = \frac{1}{\det(A)} A^T"#),
            "A⁻¹ = 1/det(A) Aᵀ"
        )
    }

    func testFractionsRootsMatricesAndDollarSpans() {
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"\dfrac{a + b}{c}"#),
            "(a + b)/c"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"\sqrt{x^2 + y^2}"#),
            "√(x² + y²)"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"\begin{bmatrix} 1 & 0 \\ 0 & 1 \end{bmatrix}"#),
            "[1, 0; 0, 1]"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"设 $\xi_1 \in V_1 \cap V_2$ 且 $\|x\| \le 1$"#),
            "设 ξ₁ ∈ V₁ ∩ V₂ 且 ‖x‖ ≤ 1"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"\forall x \in \mathbb{R}, \exists y \ge 0 \implies x \cdot y \to \infty"#),
            "∀ x ∈ ℝ, ∃ y ≥ 0 ⇒ x · y → ∞"
        )
    }

    func testNonMathIdentifiersProseAndJSONRemainUntouched() {
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay("@djf_mac @research-execution"),
            "@djf_mac @research-execution"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay("aexus_notes.sqlite"),
            "aexus_notes.sqlite"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay("snake_case_identifier_v2"),
            "snake_case_identifier_v2"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay(#"{"status": "ok", "count": 42}"#),
            #"{"status": "ok", "count": 42}"#
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay("Budget is $10 and $20 total"),
            "Budget is $10 and $20 total"
        )
        XCTAssertEqual(
            LaTeXDisplayFormatter.formatForDisplay("如果两个线性变换对每个基向量的作用都相同"),
            "如果两个线性变换对每个基向量的作用都相同"
        )
    }
}
