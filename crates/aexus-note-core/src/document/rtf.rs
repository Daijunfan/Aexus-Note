//! Plaintext RTF reader. The reference importer also discards attributed styling.
//! Unicode/fallback and group semantics follow Microsoft's RTF 1.9.1 specification;
//! NeXTGraphic follows Apple's RTF extension and becomes one attachment character.
mod codepages;

use crate::{Error, Result};
use std::collections::HashMap;

const MAX_GROUP_DEPTH: usize = 512;

#[derive(Clone)]
struct Group {
    codepage: i32,
    font: Option<i32>,
    unicode_fallback: usize,
    skipped: bool,
    font_table: bool,
    ignorable: bool,
    unicode_children: Option<u8>,
}

impl Default for Group {
    fn default() -> Self {
        Self {
            codepage: 1252, font: None, unicode_fallback: 1, skipped: false,
            font_table: false, ignorable: false, unicode_children: None,
        }
    }
}

#[derive(Default)]
struct Font {
    charset: Option<i32>,
    codepage: Option<i32>,
}

struct Reader<'a> {
    bytes: &'a [u8],
    position: usize,
    group: Group,
    parents: Vec<Group>,
    fonts: HashMap<i32, Font>,
    default_font: Option<i32>,
    document_codepage: i32,
    fallback_remaining: usize,
    pending_bytes: Vec<u8>,
    text: Vec<u16>,
    attachment_marker: bool,
    header_seen: bool,
    closed: bool,
}

pub(crate) fn decode(bytes: &[u8]) -> Result<String> {
    let bytes = bytes.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(bytes);
    let start = bytes.iter().position(|byte| !byte.is_ascii_whitespace())
        .ok_or_else(|| Error::Message("RTF input is empty.".into()))?;
    let bytes = &bytes[start..];
    if !bytes.starts_with(b"{\\rtf") {
        return Err(Error::Message("RTF input must start with an RTF document header.".into()));
    }
    Reader {
        bytes, position: 0, group: Group::default(), parents: Vec::new(),
        fonts: HashMap::new(), default_font: None, document_codepage: 1252,
        fallback_remaining: 0, pending_bytes: Vec::new(), text: Vec::new(),
        attachment_marker: false, header_seen: false, closed: false,
    }.read()
}

impl Reader<'_> {
    fn error(&self, message: impl AsRef<str>) -> Error {
        Error::Message(format!("Invalid RTF at byte {}: {}", self.position, message.as_ref()))
    }

    fn read(mut self) -> Result<String> {
        while self.position < self.bytes.len() {
            let byte = self.bytes[self.position];
            self.position += 1;
            if self.closed {
                if !byte.is_ascii_whitespace() { return Err(self.error("data follows the root group")); }
                continue;
            }
            match byte {
                b'{' => self.open_group()?,
                b'}' => self.close_group()?,
                b'\\' => self.control()?,
                b'\r' | b'\n' => {}
                _ => self.byte(byte)?,
            }
        }
        if !self.closed || !self.parents.is_empty() || !self.header_seen {
            return Err(self.error("unclosed group or missing RTF version"));
        }
        if self.attachment_marker { return Err(self.error("missing NeXTGraphic attachment marker")); }
        String::from_utf16(&self.text)
            .map_err(|_| self.error("unpaired Unicode surrogate"))
    }

    fn open_group(&mut self) -> Result<()> {
        self.flush_bytes()?;
        self.fallback_remaining = 0;
        if self.parents.len() >= MAX_GROUP_DEPTH {
            return Err(self.error("group nesting exceeds the supported depth"));
        }
        let skip_ansi = if let Some(previous) = self.group.unicode_children {
            let count = previous.checked_add(1).ok_or_else(|| self.error("too many Unicode alternatives"))?;
            if count > 2 { return Err(self.error("too many Unicode alternatives")); }
            self.group.unicode_children = Some(count);
            count == 1
        } else { false };
        let parent = self.group.clone();
        self.parents.push(parent);
        self.group.ignorable = false;
        self.group.unicode_children = None;
        self.group.skipped |= skip_ansi;
        Ok(())
    }

    fn close_group(&mut self) -> Result<()> {
        self.flush_bytes()?;
        self.fallback_remaining = 0;
        if self.group.unicode_children.is_some_and(|count| count != 2) {
            return Err(self.error("Unicode alternative requires ANSI and Unicode child groups"));
        }
        self.group = self.parents.pop().ok_or_else(|| self.error("unmatched closing brace"))?;
        if self.parents.is_empty() { self.closed = true; }
        Ok(())
    }

    fn codepage(&self) -> Result<i32> {
        let font = self.group.font.or(self.default_font).and_then(|id| self.fonts.get(&id));
        if let Some(explicit) = font.and_then(|font| font.codepage) { return Ok(explicit); }
        font.and_then(|font| font.charset)
            .map(|charset| codepages::charset_codepage(charset, self.group.codepage))
            .unwrap_or(Ok(self.group.codepage))
    }

    fn flush_bytes(&mut self) -> Result<()> {
        if self.pending_bytes.is_empty() { return Ok(()); }
        let text = codepages::decode(&self.pending_bytes, self.codepage()?)?;
        self.text.extend(text.encode_utf16());
        self.pending_bytes.clear();
        Ok(())
    }

    fn byte(&mut self, byte: u8) -> Result<()> {
        if self.fallback_remaining > 0 { self.fallback_remaining -= 1; return Ok(()); }
        if self.group.skipped { return Ok(()); }
        if self.attachment_marker {
            if byte != 0xac { return Err(self.error("NeXTGraphic must be followed by its attachment marker")); }
            self.attachment_marker = false;
            return Ok(());
        }
        if byte == 0 { return Err(self.error("NUL byte in document text")); }
        self.pending_bytes.push(byte);
        Ok(())
    }

    fn character(&mut self, character: char) -> Result<()> {
        if self.group.skipped { return Ok(()); }
        self.flush_bytes()?;
        if self.attachment_marker {
            if character != '\u{fffc}' && character != '\u{00ac}' {
                return Err(self.error("NeXTGraphic must be followed by its attachment marker"));
            }
            self.attachment_marker = false;
            return Ok(());
        }
        let mut units = [0; 2];
        self.text.extend(character.encode_utf16(&mut units).iter().copied());
        Ok(())
    }

    fn control(&mut self) -> Result<()> {
        let symbol = *self.bytes.get(self.position).ok_or_else(|| self.error("unfinished escape"))?;
        self.position += 1;
        if symbol == b'\'' {
            let high = *self.bytes.get(self.position).ok_or_else(|| self.error("unfinished hex escape"))?;
            let low = *self.bytes.get(self.position + 1).ok_or_else(|| self.error("unfinished hex escape"))?;
            self.position += 2;
            let high = char::from(high).to_digit(16).ok_or_else(|| self.error("invalid hex escape"))?;
            let low = char::from(low).to_digit(16).ok_or_else(|| self.error("invalid hex escape"))?;
            let byte = u8::try_from(high * 16 + low).map_err(|_| self.error("invalid hex escape"))?;
            return self.byte(byte);
        }
        if !symbol.is_ascii_alphabetic() {
            if self.fallback_remaining > 0 { self.fallback_remaining -= 1; return Ok(()); }
            return match symbol {
                b'\\' | b'{' | b'}' => self.byte(symbol),
                b'*' => { self.flush_bytes()?; self.group.ignorable = true; Ok(()) }
                b'~' => self.character('\u{00a0}'),
                b'_' => self.character('\u{2011}'),
                b'-' => self.character('\u{00ad}'),
                b'\r' | b'\n' => self.character('\n'),
                _ => Ok(()),
            };
        }
        let start = self.position - 1;
        while self.bytes.get(self.position).is_some_and(u8::is_ascii_alphabetic) { self.position += 1; }
        if self.position - start > 32 { return Err(self.error("control word exceeds 32 letters")); }
        let input = self.bytes;
        let word = std::str::from_utf8(&input[start..self.position])
            .map_err(|_| self.error("non-ASCII control word"))?;
        let numeric_start = self.position;
        if self.bytes.get(self.position) == Some(&b'-')
            && self.bytes.get(self.position + 1).is_some_and(u8::is_ascii_digit) {
            self.position += 1;
        }
        let digits = self.position;
        while self.bytes.get(self.position).is_some_and(u8::is_ascii_digit) { self.position += 1; }
        let parameter = if self.position > digits {
            Some(std::str::from_utf8(&self.bytes[numeric_start..self.position])
                .map_err(|_| self.error("invalid numeric parameter"))?
                .parse::<i32>().map_err(|_| self.error("numeric parameter out of range"))?)
        } else { None };
        if self.bytes.get(self.position) == Some(&b' ') { self.position += 1; }
        if word == "bin" {
            let count = usize::try_from(parameter.ok_or_else(|| self.error("bin requires a byte count"))?)
                .map_err(|_| self.error("negative binary byte count"))?;
            self.position = self.position.checked_add(count)
                .filter(|end| *end <= self.bytes.len()).ok_or_else(|| self.error("truncated binary payload"))?;
            if self.fallback_remaining > 0 { self.fallback_remaining -= 1; return Ok(()); }
            if self.group.skipped { return Ok(()); }
            return Err(self.error("binary data is unsupported outside an object destination"));
        }
        if self.fallback_remaining > 0 { self.fallback_remaining -= 1; return Ok(()); }
        self.flush_bytes()?;
        self.word(word, parameter)
    }

    fn number(&self, word: &str, parameter: Option<i32>) -> Result<i32> {
        parameter.ok_or_else(|| self.error(format!("control {word} requires a number")))
    }

    fn word(&mut self, word: &str, parameter: Option<i32>) -> Result<()> {
        let ignorable = std::mem::take(&mut self.group.ignorable);
        if ignorable && !matches!(word, "ud" | "shppict" | "NeXTGraphic") {
            self.group.skipped = true;
        }
        match word {
            "rtf" => {
                if self.header_seen || self.parents.len() != 1 || parameter != Some(1) {
                    return Err(self.error("unsupported or misplaced RTF version"));
                }
                self.header_seen = true;
            }
            "fonttbl" => { self.group.font_table = true; self.group.skipped = true; }
            "f" => { self.group.font = Some(self.number(word, parameter)?); }
            "deff" => { self.default_font = Some(self.number(word, parameter)?); }
            "fcharset" if self.group.font_table => {
                let charset = self.number(word, parameter)?;
                let id = self.group.font.ok_or_else(|| self.error("font charset has no font number"))?;
                self.fonts.entry(id).or_default().charset = Some(charset);
            }
            "cpg" if self.group.font_table => {
                let codepage = self.number(word, parameter)?;
                let id = self.group.font.ok_or_else(|| self.error("font codepage has no font number"))?;
                self.fonts.entry(id).or_default().codepage = Some(codepage);
            }
            _ if self.group.skipped => {}
            "ansi" => { self.group.codepage = 1252; self.document_codepage = 1252; }
            "mac" => { self.group.codepage = 10000; self.document_codepage = 10000; }
            "pc" => { self.group.codepage = 437; self.document_codepage = 437; }
            "pca" => { self.group.codepage = 850; self.document_codepage = 850; }
            "ansicpg" => {
                self.document_codepage = self.number(word, parameter)?;
                self.group.codepage = self.document_codepage;
            }
            "cpg" => { self.group.codepage = self.number(word, parameter)?; }
            "plain" => { self.group.font = self.default_font; self.group.codepage = self.document_codepage; }
            "uc" => {
                self.group.unicode_fallback = usize::try_from(self.number(word, parameter)?)
                    .map_err(|_| self.error("negative Unicode fallback count"))?;
            }
            "u" => {
                let value = self.number(word, parameter)?;
                if !(-32768..=65535).contains(&value) { return Err(self.error("Unicode code unit out of range")); }
                let unit = u16::try_from(value.rem_euclid(65536)).map_err(|_| self.error("invalid Unicode unit"))?;
                if self.attachment_marker && (unit == 0xfffc || unit == 0x00ac) {
                    self.attachment_marker = false;
                } else if self.attachment_marker {
                    return Err(self.error("NeXTGraphic must be followed by its attachment marker"));
                } else { self.text.push(unit); }
                self.fallback_remaining = self.group.unicode_fallback;
            }
            "upr" => { self.group.unicode_children = Some(0); }
            "ud" | "shppict" => {}
            "NeXTGraphic" => {
                self.character('\u{fffc}')?;
                self.attachment_marker = true;
                self.group.skipped = true;
            }
            "pict" | "object" => {
                self.character('\u{fffc}')?;
                self.group.skipped = true;
            }
            "shp" | "footnote" | "moMath" | "mmath" => {
                return Err(self.error(format!("unsupported text-bearing destination {word}; native conversion is required")));
            }
            word if skipped_destination(word) => { self.group.skipped = true; }
            "par" | "line" | "row" | "nestrow" => self.character('\n')?,
            "tab" | "cell" | "nestcell" => self.character('\t')?,
            "page" | "sect" => self.character('\u{000c}')?,
            "emdash" => self.character('\u{2014}')?,
            "endash" => self.character('\u{2013}')?,
            "emspace" => self.character('\u{2003}')?,
            "enspace" => self.character('\u{2002}')?,
            "qmspace" => self.character('\u{2005}')?,
            "bullet" => self.character('\u{2022}')?,
            "lquote" => self.character('\u{2018}')?,
            "rquote" => self.character('\u{2019}')?,
            "ldblquote" => self.character('\u{201c}')?,
            "rdblquote" => self.character('\u{201d}')?,
            "zwj" => self.character('\u{200d}')?,
            "zwnj" => self.character('\u{200c}')?,
            "ltrmark" => self.character('\u{200e}')?,
            "rtlmark" => self.character('\u{200f}')?,
            _ => {}
        }
        Ok(())
    }
}

fn skipped_destination(word: &str) -> bool {
    matches!(word,
        "colortbl" | "stylesheet" | "info" | "filetbl" | "revtbl" | "rsidtbl"
        | "listtable" | "listoverridetable" | "listpicture" | "list" | "listlevel"
        | "pgptbl" | "protusertbl" | "xmlnstbl" | "datastore" | "themedata"
        | "colorschememapping" | "latentstyles" | "generator" | "userprops"
        | "docvar" | "header" | "headerf" | "headerl" | "headerr"
        | "footer" | "footerf" | "footerl" | "footerr" | "annotation"
        | "atnauthor" | "atndate" | "atnid" | "atnref" | "atntime"
        | "fldinst" | "datafield" | "formfield" | "bkmkstart" | "bkmkend"
        | "xe" | "tc" | "tcn" | "nonshppict" | "pn" | "pnseclvl"
        | "htmltag" | "mhtmltag" | "xmlopen" | "xmlclose" | "xmlattrname"
        | "xmlattrvalue" | "objdata" | "objclass" | "objname" | "fontemb"
        | "fontfile" | "fname" | "falt" | "panose"
    )
}
