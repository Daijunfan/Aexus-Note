//! Exact hexadecimal conversion for native preview geometry.
//!
//! Swift's Double(String) accepts hexadecimal significands with an optional
//! binary exponent. Decimal conversion uses Rust's correctly rounded parser.
//! Hexadecimal conversion below keeps a 64-bit prefix and a sticky tail, then
//! rounds once to binary64 (including subnormals), using roundTiesToEven.
//! Sources:
//! https://developer.apple.com/documentation/swift/double/init(_:)-5wmm8
//! https://github.com/swiftlang/swift/blob/main/stdlib/public/core/FloatingPointFromString.swift

const SIGN_BIT: u64 = 1_u64 << 63;
const FRACTION_BITS: u32 = 52;
const HIDDEN_BIT: u64 = 1_u64 << FRACTION_BITS;
const INFINITY_BITS: u64 = 0x7ff0_0000_0000_0000;
const QUIET_NAN_BITS: u64 = INFINITY_BITS | (HIDDEN_BIT >> 1);

fn hex_digit(byte: u8) -> Option<u8> {
    match byte {
        b'0'..=b'9' => Some(byte - b'0'),
        b'a'..=b'f' => Some(byte - b'a' + 10),
        b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    }
}

#[derive(Default)]
struct Significand {
    prefix: u64,
    stored_bits: u32,
    bit_length: i128,
    tail_nonzero: bool,
}

impl Significand {
    fn push(&mut self, digit: u8) {
        for shift in (0..4).rev() {
            let bit = (digit >> shift) & 1;
            if self.stored_bits == 0 && bit == 0 {
                continue;
            }
            self.bit_length += 1;
            if self.stored_bits < 64 {
                self.prefix = (self.prefix << 1) | u64::from(bit);
                self.stored_bits += 1;
            } else {
                self.tail_nonzero |= bit != 0;
            }
        }
    }

    /// Keeps at most 53 significant bits and rounds the discarded bits once.
    fn rounded(&self, kept_bits: u32) -> u64 {
        if self.stored_bits <= kept_bits {
            return self.prefix << (kept_bits - self.stored_bits);
        }
        let discarded = self.stored_bits - kept_bits;
        // Kept zero bits is needed at the half-minimum-subnormal boundary.
        let retained = if kept_bits == 0 { 0 } else { self.prefix >> discarded };
        let half = 1_u64 << (discarded - 1);
        let guard = self.prefix & half != 0;
        let sticky = self.tail_nonzero || self.prefix & (half - 1) != 0;
        retained + u64::from(guard && (sticky || retained & 1 != 0))
    }

    fn magnitude_bits(&self, mut exponent: i128) -> u64 {
        if self.bit_length == 0 || exponent < -1075 {
            return 0;
        }
        if exponent > 1023 {
            return INFINITY_BITS;
        }
        if exponent < -1022 {
            // Multiples of 2^-1074. Rounding can carry directly into the
            // smallest normal value, whose bit pattern is HIDDEN_BIT.
            return self.rounded((exponent + 1075) as u32);
        }
        let mut significand = self.rounded(FRACTION_BITS + 1);
        if significand == HIDDEN_BIT << 1 {
            significand >>= 1;
            exponent += 1;
        }
        if exponent > 1023 {
            return INFINITY_BITS;
        }
        (((exponent + 1023) as u64) << FRACTION_BITS) | (significand & (HIDDEN_BIT - 1))
    }
}

fn exponent(mut bytes: impl Iterator<Item = u8>) -> Option<i128> {
    let first = bytes.next()?;
    let (negative, first_digit) = match first {
        b'-' => (true, bytes.next()?),
        b'+' => (false, bytes.next()?),
        digit => (false, digit),
    };
    if !first_digit.is_ascii_digit() {
        return None;
    }
    let mut magnitude = i128::from(first_digit - b'0');
    for digit in bytes {
        if !digit.is_ascii_digit() {
            return None;
        }
        magnitude = magnitude.saturating_mul(10).saturating_add(i128::from(digit - b'0'));
    }
    // A usize-sized input has at most 4 * usize::MAX significand bits.
    // An exponent overflowing i128 cannot be cancelled back into binary64's
    // range by that finite significand, so saturation preserves the result.
    Some(if negative { -magnitude } else { magnitude })
}

/// Parses the unsigned portion after a validated hexadecimal prefix.
fn hexadecimal(text: &str, negative: bool) -> Option<f64> {
    let mut bytes = text.bytes().peekable();
    let mut significand = Significand::default();
    let mut point = false;
    let mut any_digit = false;
    let mut fractional_digits = 0_i128;
    while let Some(&byte) = bytes.peek() {
        if byte == b'.' && !point {
            point = true;
            bytes.next();
        } else if let Some(digit) = hex_digit(byte) {
            significand.push(digit);
            any_digit = true;
            if point {
                fractional_digits += 1;
            }
            bytes.next();
        } else {
            break;
        }
    }
    if !any_digit {
        return None;
    }
    let explicit_exponent = match bytes.next() {
        None => 0,
        Some(b'p' | b'P') => exponent(bytes)?,
        _ => return None,
    };
    let position = significand.bit_length - 1 - 4 * fractional_digits;
    let bits = significand.magnitude_bits(explicit_exponent.saturating_add(position));
    Some(f64::from_bits(bits | if negative { SIGN_BIT } else { 0 }))
}

fn nan_token(text: &str) -> bool {
    if text.eq_ignore_ascii_case("snan") {
        return true;
    }
    let Some(prefix) = text.get(..3) else { return false };
    if !prefix.eq_ignore_ascii_case("nan") {
        return false;
    }
    let suffix = &text[3..];
    if suffix.is_empty() {
        return true;
    }
    let Some(payload) = suffix.strip_prefix('(').and_then(|value| value.strip_suffix(')')) else {
        return false;
    };
    // Darwin's strtod ignores an invalid payload but consumes it only up to
    // its first closing parenthesis. Extra text after that parenthesis fails
    // Swift's full-token check. A NUL cannot occur in an XML attribute.
    !payload.bytes().any(|byte| matches!(byte, b')' | 0))
}

/// Parses the native geometry token without trimming or accepting a prefix.
///
/// The compatibility policy follows Swift 6.2.3's Darwin C-locale strtod path
/// plus its bare-snan special case, independently of the host C library.
/// The target runtime's lexical baseline still needs the external differential gate.
/// NaN payloads are intentionally canonicalized: representable()
/// rejects every NaN before geometry is stored, so no payload is observable.
/// https://github.com/swiftlang/swift/blob/swift-6.2.3-RELEASE/stdlib/public/stubs/Stubs.cpp
/// https://github.com/apple-oss-distributions/Libc/blob/main/stdlib/strtofp.c
pub(super) fn parse(text: &str) -> Option<f64> {
    let (negative, unsigned) = match text.as_bytes().first()? {
        b'-' => (true, &text[1..]),
        b'+' => (false, &text[1..]),
        _ => (false, text),
    };
    if let Some(hex) = unsigned.strip_prefix("0x").or_else(|| unsigned.strip_prefix("0X")) {
        return hexadecimal(hex, negative);
    }
    if nan_token(unsigned) {
        let sign = if negative { SIGN_BIT } else { 0 };
        return Some(f64::from_bits(QUIET_NAN_BITS | sign));
    }
    text.parse().ok()
}

#[cfg(test)]
mod tests;
