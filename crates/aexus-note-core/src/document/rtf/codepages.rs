//! RTF font charsets are Windows identifiers, not encoding_rs label numbers.
use crate::{Error, Result};
use encoding_rs::Encoding;

pub(super) fn charset_codepage(charset: i32, fallback: i32) -> Result<i32> {
    let codepage = match charset {
        0 => 1252, 1 => fallback, 2 => 42,
        77 => 10000, 78 => 10001, 79 => 10003, 80 => 10008, 81 => 10002,
        83 => 10005, 84 => 10004, 85 => 10006, 86 => 10081,
        87 => 10021, 88 => 10029, 89 => 10007,
        128 => 932, 129 => 949, 130 => 1361, 134 => 936, 136 => 950,
        161 => 1253, 162 => 1254, 163 => 1258, 177 => 1255, 178 => 1256,
        186 => 1257, 204 => 1251, 222 => 874, 238 => 1250,
        254 => 437, 255 => 850,
        _ => return Err(Error::Message(format!("Unsupported RTF font charset {charset}."))),
    };
    Ok(codepage)
}

pub(super) fn decode(bytes: &[u8], codepage: i32) -> Result<String> {
    let label = match codepage {
        874 => "windows-874".to_owned(),
        932 => "shift_jis".to_owned(),
        936 => "gbk".to_owned(),
        949 => "euc-kr".to_owned(),
        950 => "big5".to_owned(),
        1250..=1258 => format!("windows-{codepage}"),
        10000 => "macintosh".to_owned(),
        10007 => "x-mac-cyrillic".to_owned(),
        20127 => {
            if bytes.is_ascii() {
                return String::from_utf8(bytes.to_vec()).map_err(|error| Error::Message(error.to_string()));
            }
            return Err(Error::Message("RTF ASCII text contains non-ASCII bytes.".into()));
        }
        20866 => "koi8-r".to_owned(),
        21866 => "koi8-u".to_owned(),
        28591 => return Ok(bytes.iter().map(|byte| char::from(*byte)).collect()),
        28592 => "iso-8859-2".to_owned(),
        28595 => "iso-8859-5".to_owned(),
        28597 => "iso-8859-7".to_owned(),
        28599 => "iso-8859-9".to_owned(),
        28605 => "iso-8859-15".to_owned(),
        54936 => "gb18030".to_owned(),
        65001 => "utf-8".to_owned(),
        _ => return Err(Error::Message(format!(
            "Unsupported RTF codepage {codepage}; supply a convertedDocuments entry from a native reader."
        ))),
    };
    let encoding = Encoding::for_label_no_replacement(label.as_bytes())
        .ok_or_else(|| Error::Message(format!("RTF decoder does not support {label}.")))?;
    encoding.decode_without_bom_handling_and_without_replacement(bytes)
        .map(|text| text.into_owned())
        .ok_or_else(|| Error::Message(format!("Invalid byte sequence in RTF codepage {codepage}.")))
}
