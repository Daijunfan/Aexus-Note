use super::parse;

fn assert_bits(cases: &[(&str, u64)]) {
    for &(text, expected) in cases {
        assert_eq!(parse(text).map(f64::to_bits), Some(expected), "{text}");
    }
}

#[test]
fn hexadecimal_normals_round_once_to_even() {
    assert_bits(&[
        ("0x10", 0x4030_0000_0000_0000),
        ("0x.8", 0x3fe0_0000_0000_0000),
        ("0x00.0001", 0x3ef0_0000_0000_0000),
        // Half an ulp after an even significand rounds down.
        ("0x1.00000000000008", 0x3ff0_0000_0000_0000),
        // A nonzero tail beyond the stored 64 bits breaks the tie.
        ("0x1.000000000000080000000000000000000001", 0x3ff0_0000_0000_0001),
        ("0x1.000000000000080000000000000000000000", 0x3ff0_0000_0000_0000),
        // Half an ulp after an odd significand rounds up.
        ("0x1.00000000000018", 0x3ff0_0000_0000_0002),
        // The carry can change the exponent.
        ("0x1.fffffffffffff8", 0x4000_0000_0000_0000),
        // The largest binary64 integer below Swift Int's exclusive upper bound.
        ("0x1fffffffffffffp10", 0x43df_ffff_ffff_ffff),
    ]);
}

#[test]
fn hexadecimal_subnormals_round_across_zero_and_normal_boundaries() {
    assert_bits(&[
        ("0x1p-1076", 0x0000_0000_0000_0000),
        ("0x1p-1075", 0x0000_0000_0000_0000),
        ("-0x1p-1075", 0x8000_0000_0000_0000),
        ("0x1.000000000000000000000000001p-1075", 0x0000_0000_0000_0001),
        ("0x1p-1074", 0x0000_0000_0000_0001),
        ("0x3p-1075", 0x0000_0000_0000_0002),
        ("0x5p-1075", 0x0000_0000_0000_0002),
        ("0x1.ffffffffffffep-1023", 0x000f_ffff_ffff_ffff),
        ("0x1.fffffffffffffp-1023", 0x0010_0000_0000_0000),
        ("0x1p-1022", 0x0010_0000_0000_0000),
    ]);
}

#[test]
fn hexadecimal_overflow_and_unbounded_exponent_text_preserve_sign() {
    assert_bits(&[
        ("0x1.fffffffffffffp1023", 0x7fef_ffff_ffff_ffff),
        ("0x1.fffffffffffff7p1023", 0x7fef_ffff_ffff_ffff),
        ("0x1.fffffffffffff8p1023", 0x7ff0_0000_0000_0000),
        ("0x1p1024", 0x7ff0_0000_0000_0000),
        ("-0x1p1024", 0xfff0_0000_0000_0000),
        ("0x1p999999999999999999999999999999999999999999", 0x7ff0_0000_0000_0000),
        ("-0x1p-999999999999999999999999999999999999999999", 0x8000_0000_0000_0000),
        ("-0x0p999999999999999999999999999999999999999999", 0x8000_0000_0000_0000),
    ]);
}

#[test]
fn geometry_tokens_require_complete_syntax_without_trimming() {
    for text in [
        "", "+", "-", " 16", "16 ", "0x", "0x.", "0x+1", "0x1..0",
        "0x1p", "0x1p+", "0x1p-", "0x1p1.0", "0x1p0suffix", "0x1p 2",
        "0x1p²", "0x1p0\0", "0x1\n", "nan(", "nan(1))", "nan(1)tail",
    ] {
        assert!(parse(text).is_none(), "{text:?}");
    }
}

#[test]
fn accepted_nan_tokens_preserve_nonfinite_geometry_classification() {
    for text in ["nan", "NAN", "snan", "SnAn", "nan()", "NaN(0x10)"] {
        assert!(parse(text).is_some_and(f64::is_nan), "{text}");
    }
    assert!(parse("-nan").is_some_and(|value| value.is_nan() && value.is_sign_negative()));
    assert!(parse("+nan").is_some_and(|value| value.is_nan() && value.is_sign_positive()));
}
