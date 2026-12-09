import Foundation
import CoreGraphics

/// Chunked contiguous UTF-8 byte arena used to stage SQLite column payloads off-thread without per-row allocations.
internal struct ByteSlab {
    struct SliceRef {
        let chunk: Int32
        let offset: Int32
        let length: Int32
        static let empty = SliceRef(chunk: -1, offset: 0, length: 0)
    }

    private let chunkCapacity: Int
    private var chunks: [[UInt8]] = []

    init(chunkCapacity: Int = 4 * 1024 * 1024) {
        self.chunkCapacity = max(4096, chunkCapacity)
    }

    mutating func append(_ pointer: UnsafePointer<UInt8>, count: Int) -> SliceRef {
        guard count > 0 else { return .empty }
        if chunks.isEmpty || chunks[chunks.count - 1].capacity - chunks[chunks.count - 1].count < count {
            var next: [UInt8] = []
            next.reserveCapacity(max(chunkCapacity, count))
            chunks.append(next)
        }
        let chunkIndex = chunks.count - 1
        let offset = chunks[chunkIndex].count
        chunks[chunkIndex].append(contentsOf: UnsafeBufferPointer(start: pointer, count: count))
        return SliceRef(chunk: Int32(chunkIndex), offset: Int32(offset), length: Int32(count))
    }

    func withBytes<R>(_ ref: SliceRef, _ body: (UnsafePointer<UInt8>, Int) throws -> R) rethrows -> R {
        let length = Int(ref.length)
        if length == 0 || ref.chunk < 0 {
            var dummy: UInt8 = 0
            return try body(&dummy, 0)
        }
        return try chunks[Int(ref.chunk)].withUnsafeBufferPointer { buffer in
            try body(buffer.baseAddress!.advanced(by: Int(ref.offset)), length)
        }
    }

    func decodeString(_ ref: SliceRef) -> String {
        guard ref.length > 0 else { return "" }
        return withBytes(ref) { String(decoding: UnsafeBufferPointer(start: $0, count: $1), as: UTF8.self) }
    }
}

/// Fast-path UTF-8 primitives for SQLite UUIDs, tag arrays, and standard `.richText` `NoteDocument` blobs.
/// Any unsupported syntax or edge case returns `nil` so callers fall back transparently to Foundation `JSONDecoder`/`JSONEncoder`.
internal enum FastNoteDocumentCodec {
    private static let hexUpper: [UInt8] = Array("0123456789ABCDEF".utf8)

    @inline(__always)
    private static func hexNibble(_ byte: UInt8) -> UInt8 {
        if byte >= 0x30 && byte <= 0x39 { return byte &- 0x30 }
        let lower = byte | 0x20
        if lower >= 0x61 && lower <= 0x66 { return lower &- 0x57 }
        return 0xFF
    }

    @inline(__always)
    private static func hexByte(_ base: UnsafePointer<UInt8>, _ offset: Int) -> UInt16 {
        let hi = hexNibble(base[offset])
        let lo = hexNibble(base[offset &+ 1])
        return (hi | lo) < 16 ? UInt16((hi &<< 4) | lo) : 0xFFFF
    }

    @inline(__always)
    static func parseUUID(base: UnsafePointer<UInt8>, count: Int) -> UUID? {
        guard count == 36,
              base[8] == 0x2D, base[13] == 0x2D, base[18] == 0x2D, base[23] == 0x2D else { return nil }
        let b0 = hexByte(base, 0), b1 = hexByte(base, 2), b2 = hexByte(base, 4), b3 = hexByte(base, 6)
        let b4 = hexByte(base, 9), b5 = hexByte(base, 11)
        let b6 = hexByte(base, 14), b7 = hexByte(base, 16)
        let b8 = hexByte(base, 19), b9 = hexByte(base, 21)
        let b10 = hexByte(base, 24), b11 = hexByte(base, 26), b12 = hexByte(base, 28)
        let b13 = hexByte(base, 30), b14 = hexByte(base, 32), b15 = hexByte(base, 34)
        let combined = b0 | b1 | b2 | b3 | b4 | b5 | b6 | b7 | b8 | b9 | b10 | b11 | b12 | b13 | b14 | b15
        guard combined <= 0xFF else { return nil }
        return UUID(uuid: (
            UInt8(b0), UInt8(b1), UInt8(b2), UInt8(b3),
            UInt8(b4), UInt8(b5), UInt8(b6), UInt8(b7),
            UInt8(b8), UInt8(b9), UInt8(b10), UInt8(b11),
            UInt8(b12), UInt8(b13), UInt8(b14), UInt8(b15)
        ))
    }

    static func decodeStringArray(base: UnsafePointer<UInt8>, count: Int) -> [String]? {
        var reader = Reader(base: base, count: count)
        reader.skipWhitespace()
        guard reader.consume(0x5B) else { return nil } // '['
        reader.skipWhitespace()
        if reader.consume(0x5D) {
            reader.skipWhitespace()
            return reader.isAtEnd ? [] : nil
        }
        var items: [String] = []
        items.reserveCapacity(4)
        while true {
            reader.skipWhitespace()
            guard let value = reader.readString() else { return nil }
            items.append(value)
            reader.skipWhitespace()
            if reader.consume(0x2C) { continue } // ','
            guard reader.consume(0x5D) else { return nil } // ']'
            reader.skipWhitespace()
            return reader.isAtEnd ? items : nil
        }
    }

    static func decodeDocument(base: UnsafePointer<UInt8>, count: Int) -> NoteDocument? {
        var reader = Reader(base: base, count: count)
        reader.skipWhitespace()
        guard reader.consume(0x7B) else { return nil } // '{'
        var schemaVersion = 0
        var hasSchemaVersion = false
        var segments: [DocumentSegment] = []
        var hasSegments = false
        reader.skipWhitespace()
        if !reader.consume(0x7D) {
            while true {
                reader.skipWhitespace()
                guard let key = reader.readRawASCIIKey() else { return nil }
                reader.skipWhitespace()
                guard reader.consume(0x3A) else { return nil } // ':'
                reader.skipWhitespace()
                if key.equals("schemaVersion") {
                    guard let v = reader.readInt() else { return nil }
                    schemaVersion = v
                    hasSchemaVersion = true
                } else if key.equals("segments") {
                    guard let parsed = reader.readSegments() else { return nil }
                    segments = parsed
                    hasSegments = true
                } else {
                    return nil
                }
                reader.skipWhitespace()
                if reader.consume(0x2C) { continue }
                guard reader.consume(0x7D) else { return nil }
                break
            }
        }
        reader.skipWhitespace()
        guard reader.isAtEnd, hasSchemaVersion, hasSegments else { return nil }
        return NoteDocument(schemaVersion: schemaVersion, segments: segments)
    }

    static func encodeDocument(_ document: NoteDocument) -> Data? {
        var out: [UInt8] = []
        let estimatedParagraphs = document.segments.reduce(0) { sum, seg in
            if case .richText(_, let paragraphs) = seg { return sum + paragraphs.count }
            return sum
        }
        out.reserveCapacity(max(128, estimatedParagraphs * 220))
        out.append(contentsOf: #"{"schemaVersion":"#.utf8)
        appendInt(document.schemaVersion, to: &out)
        out.append(contentsOf: #","segments":["#.utf8)
        for (segIndex, segment) in document.segments.enumerated() {
            guard case .richText(let segId, let paragraphs) = segment else { return nil }
            if segIndex > 0 { out.append(0x2C) }
            out.append(contentsOf: #"{"richText":{"id":""#.utf8)
            appendUUID(segId, to: &out)
            out.append(contentsOf: #"","paragraphs":["#.utf8)
            for (pIndex, paragraph) in paragraphs.enumerated() {
                guard paragraph.taskMeta == nil else { return nil }
                if pIndex > 0 { out.append(0x2C) }
                out.append(contentsOf: #"{"id":""#.utf8)
                appendUUID(paragraph.id, to: &out)
                out.append(contentsOf: #"","style":""#.utf8)
                out.append(contentsOf: paragraph.style.rawValue.utf8)
                out.append(contentsOf: #"","runs":["#.utf8)
                for (rIndex, run) in paragraph.runs.enumerated() {
                    guard run.link == nil, run.fontSizeDelta.isFinite else { return nil }
                    if rIndex > 0 { out.append(0x2C) }
                    out.append(contentsOf: #"{"id":""#.utf8)
                    appendUUID(run.id, to: &out)
                    out.append(contentsOf: #"","text":"#.utf8)
                    appendJSONString(run.text, to: &out)
                    out.append(contentsOf: #","isBold":"#.utf8)
                    appendBool(run.isBold, to: &out)
                    out.append(contentsOf: #","isItalic":"#.utf8)
                    appendBool(run.isItalic, to: &out)
                    out.append(contentsOf: #","isUnderline":"#.utf8)
                    appendBool(run.isUnderline, to: &out)
                    out.append(contentsOf: #","isStrikethrough":"#.utf8)
                    appendBool(run.isStrikethrough, to: &out)
                    out.append(contentsOf: #","isInlineCode":"#.utf8)
                    appendBool(run.isInlineCode, to: &out)
                    if let highlight = run.highlight {
                        out.append(contentsOf: #","highlight":""#.utf8)
                        out.append(contentsOf: highlight.rawValue.utf8)
                        out.append(0x22)
                    }
                    if let highlightHex = run.highlightHex {
                        out.append(contentsOf: #","highlightHex":"#.utf8)
                        appendJSONString(highlightHex, to: &out)
                    }
                    if let textColorHex = run.textColorHex {
                        out.append(contentsOf: #","textColorHex":"#.utf8)
                        appendJSONString(textColorHex, to: &out)
                    }
                    out.append(contentsOf: #","fontSizeDelta":"#.utf8)
                    let delta = Double(run.fontSizeDelta)
                    if delta == 0 {
                        out.append(0x30)
                    } else if delta.rounded() == delta, abs(delta) < 1_000_000 {
                        appendInt(Int(delta), to: &out)
                    } else {
                        out.append(contentsOf: String(delta).utf8)
                    }
                    if let tagName = run.tagName {
                        out.append(contentsOf: #","tagName":"#.utf8)
                        appendJSONString(tagName, to: &out)
                    }
                    if let mathResult = run.mathResult {
                        out.append(contentsOf: #","mathResult":"#.utf8)
                        appendJSONString(mathResult, to: &out)
                    }
                    if let latexExpression = run.latexExpression {
                        out.append(contentsOf: #","latexExpression":"#.utf8)
                        appendJSONString(latexExpression, to: &out)
                    }
                    out.append(0x7D)
                }
                out.append(contentsOf: #"],"isChecked":"#.utf8)
                appendBool(paragraph.isChecked, to: &out)
                out.append(contentsOf: #","indentLevel":"#.utf8)
                appendInt(paragraph.indentLevel, to: &out)
                out.append(contentsOf: #","isCollapsed":"#.utf8)
                appendBool(paragraph.isCollapsed, to: &out)
                if let codeLanguage = paragraph.codeLanguage {
                    out.append(contentsOf: #","codeLanguage":"#.utf8)
                    appendJSONString(codeLanguage, to: &out)
                }
                out.append(contentsOf: #","alignment":""#.utf8)
                out.append(contentsOf: paragraph.alignment.rawValue.utf8)
                out.append(contentsOf: #""}"#.utf8)
            }
            out.append(contentsOf: #"]}}"#.utf8)
        }
        out.append(contentsOf: #"]}"#.utf8)
        return Data(out)
    }

    @inline(__always)
    private static func appendBool(_ value: Bool, to out: inout [UInt8]) {
        if value { out.append(contentsOf: [0x74, 0x72, 0x75, 0x65]) }
        else { out.append(contentsOf: [0x66, 0x61, 0x6C, 0x73, 0x65]) }
    }

    @inline(__always)
    private static func appendInt(_ value: Int, to out: inout [UInt8]) {
        if value >= 0 && value < 10 { out.append(UInt8(0x30 &+ value)); return }
        out.append(contentsOf: String(value).utf8)
    }

    @inline(__always)
    private static func appendHex(_ byte: UInt8, to out: inout [UInt8]) {
        out.append(hexUpper[Int(byte >> 4)])
        out.append(hexUpper[Int(byte & 0x0F)])
    }

    private static func appendUUID(_ uuid: UUID, to out: inout [UInt8]) {
        let u = uuid.uuid
        appendHex(u.0, to: &out); appendHex(u.1, to: &out); appendHex(u.2, to: &out); appendHex(u.3, to: &out)
        out.append(0x2D)
        appendHex(u.4, to: &out); appendHex(u.5, to: &out)
        out.append(0x2D)
        appendHex(u.6, to: &out); appendHex(u.7, to: &out)
        out.append(0x2D)
        appendHex(u.8, to: &out); appendHex(u.9, to: &out)
        out.append(0x2D)
        appendHex(u.10, to: &out); appendHex(u.11, to: &out); appendHex(u.12, to: &out)
        appendHex(u.13, to: &out); appendHex(u.14, to: &out); appendHex(u.15, to: &out)
    }

    private static func appendJSONString(_ string: String, to out: inout [UInt8]) {
        out.append(0x22)
        let bytes = string.utf8
        let needsEscape = bytes.contains { $0 == 0x22 || $0 == 0x5C || $0 < 0x20 }
        if !needsEscape {
            out.append(contentsOf: bytes)
        } else {
            for byte in bytes {
                switch byte {
                case 0x22: out.append(contentsOf: [0x5C, 0x22])
                case 0x5C: out.append(contentsOf: [0x5C, 0x5C])
                case 0x08: out.append(contentsOf: [0x5C, 0x62])
                case 0x0C: out.append(contentsOf: [0x5C, 0x66])
                case 0x0A: out.append(contentsOf: [0x5C, 0x6E])
                case 0x0D: out.append(contentsOf: [0x5C, 0x72])
                case 0x09: out.append(contentsOf: [0x5C, 0x74])
                case 0x00..<0x20:
                    out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, hexUpper[Int(byte >> 4)], hexUpper[Int(byte & 0x0F)]])
                default:
                    out.append(byte)
                }
            }
        }
        out.append(0x22)
    }

    private struct ByteSpan {
        let base: UnsafePointer<UInt8>
        let count: Int

        @inline(__always)
        func equals(_ literal: StaticString) -> Bool {
            guard count == literal.utf8CodeUnitCount else { return false }
            return count == 0 || memcmp(base, literal.utf8Start, count) == 0
        }
    }

    private struct Reader {
        let base: UnsafePointer<UInt8>
        let count: Int
        var pos: Int = 0

        @inline(__always)
        var isAtEnd: Bool { pos == count }

        @inline(__always)
        mutating func skipWhitespace() {
            while pos < count {
                let b = base[pos]
                if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 { pos &+= 1 }
                else { break }
            }
        }

        @inline(__always)
        mutating func consume(_ byte: UInt8) -> Bool {
            guard pos < count && base[pos] == byte else { return false }
            pos &+= 1
            return true
        }

        @inline(__always)
        mutating func consumeNull() -> Bool {
            guard pos &+ 4 <= count,
                  base[pos] == 0x6E, base[pos &+ 1] == 0x75, base[pos &+ 2] == 0x6C, base[pos &+ 3] == 0x6C else { return false }
            pos &+= 4
            return true
        }

        @inline(__always)
        mutating func readRawASCIIKey() -> ByteSpan? {
            guard pos < count && base[pos] == 0x22 else { return nil }
            pos &+= 1
            let start = pos
            while pos < count {
                let b = base[pos]
                if b == 0x22 {
                    let span = ByteSpan(base: base.advanced(by: start), count: pos &- start)
                    pos &+= 1
                    return span
                }
                if b == 0x5C || b < 0x20 { return nil }
                pos &+= 1
            }
            return nil
        }

        mutating func readString() -> String? {
            guard pos < count && base[pos] == 0x22 else { return nil }
            pos &+= 1
            let start = pos
            while pos < count {
                let b = base[pos]
                if b == 0x22 {
                    let len = pos &- start
                    pos &+= 1
                    return len == 0 ? "" : String(decoding: UnsafeBufferPointer(start: base.advanced(by: start), count: len), as: UTF8.self)
                }
                if b == 0x5C {
                    var unescaped: [UInt8] = []
                    unescaped.reserveCapacity((pos &- start) &+ 32)
                    if pos > start {
                        unescaped.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: start), count: pos &- start))
                    }
                    return readEscapedStringTail(into: &unescaped)
                }
                if b < 0x20 { return nil }
                pos &+= 1
            }
            return nil
        }

        private mutating func readEscapedStringTail(into out: inout [UInt8]) -> String? {
            while pos < count {
                let b = base[pos]
                if b == 0x22 {
                    pos &+= 1
                    return String(decoding: out, as: UTF8.self)
                }
                if b == 0x5C {
                    pos &+= 1
                    guard pos < count else { return nil }
                    switch base[pos] {
                    case 0x22: out.append(0x22)
                    case 0x5C: out.append(0x5C)
                    case 0x2F: out.append(0x2F)
                    case 0x62: out.append(0x08)
                    case 0x66: out.append(0x0C)
                    case 0x6E: out.append(0x0A)
                    case 0x72: out.append(0x0D)
                    case 0x74: out.append(0x09)
                    default: return nil
                    }
                    pos &+= 1
                } else if b < 0x20 {
                    return nil
                } else {
                    out.append(b)
                    pos &+= 1
                }
            }
            return nil
        }

        @inline(__always)
        mutating func readOptionalString() -> (ok: Bool, value: String?) {
            if consumeNull() { return (true, nil) }
            guard let s = readString() else { return (false, nil) }
            return (true, s)
        }

        @inline(__always)
        mutating func readUUID() -> UUID? {
            guard pos &+ 38 <= count, base[pos] == 0x22, base[pos &+ 37] == 0x22 else { return nil }
            guard let id = FastNoteDocumentCodec.parseUUID(base: base.advanced(by: pos &+ 1), count: 36) else { return nil }
            pos &+= 38
            return id
        }

        @inline(__always)
        mutating func readBool() -> Bool? {
            if pos &+ 4 <= count, base[pos] == 0x74, base[pos &+ 1] == 0x72, base[pos &+ 2] == 0x75, base[pos &+ 3] == 0x65 {
                pos &+= 4
                return true
            }
            if pos &+ 5 <= count, base[pos] == 0x66, base[pos &+ 1] == 0x61, base[pos &+ 2] == 0x6C, base[pos &+ 3] == 0x73, base[pos &+ 4] == 0x65 {
                pos &+= 5
                return false
            }
            return nil
        }

        @inline(__always)
        mutating func readInt() -> Int? {
            guard pos < count else { return nil }
            var negative = false
            if base[pos] == 0x2D {
                negative = true
                pos &+= 1
                guard pos < count else { return nil }
            }
            let first = base[pos]
            guard first >= 0x30 && first <= 0x39 else { return nil }
            if first == 0x30 {
                pos &+= 1
                if pos < count && base[pos] >= 0x30 && base[pos] <= 0x39 { return nil }
                return 0
            }
            var value = 0
            while pos < count {
                let d = base[pos]
                guard d >= 0x30 && d <= 0x39 else { break }
                let (mul, ov1) = value.multipliedReportingOverflow(by: 10)
                let (add, ov2) = mul.addingReportingOverflow(Int(d &- 0x30))
                if ov1 || ov2 { return nil }
                value = add
                pos &+= 1
            }
            return negative ? -value : value
        }

        mutating func readCGFloat() -> CGFloat? {
            let start = pos
            guard pos < count else { return nil }
            if base[pos] == 0x30 && (pos &+ 1 >= count || (base[pos &+ 1] != 0x2E && base[pos &+ 1] != 0x65 && base[pos &+ 1] != 0x45 && !(base[pos &+ 1] >= 0x30 && base[pos &+ 1] <= 0x39))) {
                pos &+= 1
                return 0
            }
            if base[pos] == 0x2D { pos &+= 1 }
            let intStart = pos
            while pos < count && base[pos] >= 0x30 && base[pos] <= 0x39 { pos &+= 1 }
            guard pos > intStart else { return nil }
            if pos < count && base[pos] == 0x2E {
                pos &+= 1
                let fracStart = pos
                while pos < count && base[pos] >= 0x30 && base[pos] <= 0x39 { pos &+= 1 }
                guard pos > fracStart else { return nil }
            }
            if pos < count && (base[pos] == 0x65 || base[pos] == 0x45) { return nil }
            let token = String(decoding: UnsafeBufferPointer(start: base.advanced(by: start), count: pos &- start), as: UTF8.self)
            guard let parsed = Double(token) else { return nil }
            return CGFloat(parsed)
        }

        mutating func readParagraphStyle() -> ParagraphStyle? {
            guard let span = readRawASCIIKey() else { return nil }
            switch span.count {
            case 4: return span.equals("body") ? .body : nil
            case 5: return span.equals("title") ? .title : nil
            case 7: return span.equals("heading") ? .heading : nil
            case 9: return span.equals("checklist") ? .checklist : nil
            case 10:
                if span.equals("subheading") { return .subheading }
                if span.equals("monostyled") { return .monostyled }
                if span.equals("blockQuote") { return .blockQuote }
                if span.equals("bulletList") { return .bulletList }
                if span.equals("dashedList") { return .dashedList }
                return nil
            case 12: return span.equals("numberedList") ? .numberedList : nil
            default: return nil
            }
        }

        mutating func readParagraphAlignment() -> ParagraphAlignment? {
            guard let span = readRawASCIIKey() else { return nil }
            if span.equals("leading") { return .leading }
            if span.equals("center") { return .center }
            if span.equals("trailing") { return .trailing }
            return nil
        }

        mutating func readHighlightColor() -> (ok: Bool, value: HighlightColor?) {
            if consumeNull() { return (true, nil) }
            guard let span = readRawASCIIKey() else { return (false, nil) }
            if span.equals("purple") { return (true, .purple) }
            if span.equals("pink") { return (true, .pink) }
            if span.equals("orange") { return (true, .orange) }
            if span.equals("mint") { return (true, .mint) }
            if span.equals("blue") { return (true, .blue) }
            return (false, nil)
        }

        mutating func readSegments() -> [DocumentSegment]? {
            guard consume(0x5B) else { return nil }
            skipWhitespace()
            if consume(0x5D) { return [] }
            var segments: [DocumentSegment] = []
            segments.reserveCapacity(2)
            while true {
                skipWhitespace()
                guard let segment = readRichTextSegment() else { return nil }
                segments.append(segment)
                skipWhitespace()
                if consume(0x2C) { continue }
                guard consume(0x5D) else { return nil }
                return segments
            }
        }

        mutating func readRichTextSegment() -> DocumentSegment? {
            guard consume(0x7B) else { return nil }
            skipWhitespace()
            guard let outerKey = readRawASCIIKey(), outerKey.equals("richText") else { return nil }
            skipWhitespace()
            guard consume(0x3A) else { return nil }
            skipWhitespace()
            guard consume(0x7B) else { return nil }
            var id: UUID?
            var paragraphs: [RichParagraph]?
            skipWhitespace()
            if !consume(0x7D) {
                while true {
                    skipWhitespace()
                    guard let key = readRawASCIIKey() else { return nil }
                    skipWhitespace()
                    guard consume(0x3A) else { return nil }
                    skipWhitespace()
                    if key.equals("id") {
                        guard let parsed = readUUID() else { return nil }
                        id = parsed
                    } else if key.equals("paragraphs") {
                        guard let parsed = readParagraphs() else { return nil }
                        paragraphs = parsed
                    } else {
                        return nil
                    }
                    skipWhitespace()
                    if consume(0x2C) { continue }
                    guard consume(0x7D) else { return nil }
                    break
                }
            }
            skipWhitespace()
            guard consume(0x7D), let resolvedId = id, let resolvedParagraphs = paragraphs else { return nil }
            return .richText(id: resolvedId, paragraphs: resolvedParagraphs)
        }

        mutating func readParagraphs() -> [RichParagraph]? {
            guard consume(0x5B) else { return nil }
            skipWhitespace()
            if consume(0x5D) { return [] }
            var paragraphs: [RichParagraph] = []
            paragraphs.reserveCapacity(32)
            while true {
                skipWhitespace()
                guard let p = readParagraph() else { return nil }
                paragraphs.append(p)
                skipWhitespace()
                if consume(0x2C) { continue }
                guard consume(0x5D) else { return nil }
                return paragraphs
            }
        }

        mutating func readParagraph() -> RichParagraph? {
            guard consume(0x7B) else { return nil }
            var id: UUID?
            var style: ParagraphStyle = .body
            var runs: [TextRun]?
            var isChecked = false
            var indentLevel = 0
            var isCollapsed = false
            var codeLanguage: String?
            var alignment: ParagraphAlignment = .leading
            skipWhitespace()
            if !consume(0x7D) {
                while true {
                    skipWhitespace()
                    guard let key = readRawASCIIKey() else { return nil }
                    skipWhitespace()
                    guard consume(0x3A) else { return nil }
                    skipWhitespace()
                    switch key.count {
                    case 2 where key.equals("id"):
                        if !consumeNull() {
                            guard let parsed = readUUID() else { return nil }
                            id = parsed
                        }
                    case 4 where key.equals("runs"):
                        if !consumeNull() {
                            guard let parsed = readRuns() else { return nil }
                            runs = parsed
                        }
                    case 5 where key.equals("style"):
                        if !consumeNull() {
                            guard let parsed = readParagraphStyle() else { return nil }
                            style = parsed
                        }
                    case 8 where key.equals("taskMeta"):
                        guard consumeNull() else { return nil }
                    case 9:
                        if key.equals("isChecked") {
                            if !consumeNull() {
                                guard let v = readBool() else { return nil }
                                isChecked = v
                            }
                        } else if key.equals("alignment") {
                            if !consumeNull() {
                                guard let v = readParagraphAlignment() else { return nil }
                                alignment = v
                            }
                        } else {
                            return nil
                        }
                    case 11:
                        if key.equals("indentLevel") {
                            if !consumeNull() {
                                guard let v = readInt() else { return nil }
                                indentLevel = v
                            }
                        } else if key.equals("isCollapsed") {
                            if !consumeNull() {
                                guard let v = readBool() else { return nil }
                                isCollapsed = v
                            }
                        } else {
                            return nil
                        }
                    case 12 where key.equals("codeLanguage"):
                        let parsed = readOptionalString()
                        guard parsed.ok else { return nil }
                        codeLanguage = parsed.value
                    default:
                        return nil
                    }
                    skipWhitespace()
                    if consume(0x2C) { continue }
                    guard consume(0x7D) else { return nil }
                    break
                }
            }
            return RichParagraph(
                id: id ?? UUID(), style: style, runs: runs ?? [TextRun()],
                isChecked: isChecked, indentLevel: indentLevel, isCollapsed: isCollapsed,
                codeLanguage: codeLanguage, alignment: alignment, taskMeta: nil
            )
        }

        mutating func readRuns() -> [TextRun]? {
            guard consume(0x5B) else { return nil }
            skipWhitespace()
            if consume(0x5D) { return [] }
            var runs: [TextRun] = []
            runs.reserveCapacity(1)
            while true {
                skipWhitespace()
                guard let run = readRun() else { return nil }
                runs.append(run)
                skipWhitespace()
                if consume(0x2C) { continue }
                guard consume(0x5D) else { return nil }
                return runs
            }
        }

        mutating func readRun() -> TextRun? {
            guard consume(0x7B) else { return nil }
            var id: UUID?
            var text = ""
            var isBold = false
            var isItalic = false
            var isUnderline = false
            var isStrikethrough = false
            var isInlineCode = false
            var highlight: HighlightColor?
            var highlightHex: String?
            var textColorHex: String?
            var fontSizeDelta: CGFloat = 0
            var tagName: String?
            var mathResult: String?
            var latexExpression: String?
            skipWhitespace()
            if !consume(0x7D) {
                while true {
                    skipWhitespace()
                    guard let key = readRawASCIIKey() else { return nil }
                    skipWhitespace()
                    guard consume(0x3A) else { return nil }
                    skipWhitespace()
                    switch key.count {
                    case 2 where key.equals("id"):
                        if !consumeNull() {
                            guard let parsed = readUUID() else { return nil }
                            id = parsed
                        }
                    case 4:
                        if key.equals("text") {
                            if !consumeNull() {
                                guard let v = readString() else { return nil }
                                text = v
                            }
                        } else if key.equals("link") {
                            guard consumeNull() else { return nil }
                        } else {
                            return nil
                        }
                    case 6 where key.equals("isBold"):
                        if !consumeNull() {
                            guard let v = readBool() else { return nil }
                            isBold = v
                        }
                    case 7 where key.equals("tagName"):
                        let parsed = readOptionalString()
                        guard parsed.ok else { return nil }
                        tagName = parsed.value
                    case 8 where key.equals("isItalic"):
                        if !consumeNull() {
                            guard let v = readBool() else { return nil }
                            isItalic = v
                        }
                    case 9 where key.equals("highlight"):
                        let parsed = readHighlightColor()
                        guard parsed.ok else { return nil }
                        highlight = parsed.value
                    case 10 where key.equals("mathResult"):
                        let parsed = readOptionalString()
                        guard parsed.ok else { return nil }
                        mathResult = parsed.value
                    case 11 where key.equals("isUnderline"):
                        if !consumeNull() {
                            guard let v = readBool() else { return nil }
                            isUnderline = v
                        }
                    case 12:
                        if key.equals("isInlineCode") {
                            if !consumeNull() {
                                guard let v = readBool() else { return nil }
                                isInlineCode = v
                            }
                        } else if key.equals("highlightHex") {
                            let parsed = readOptionalString()
                            guard parsed.ok else { return nil }
                            highlightHex = parsed.value
                        } else if key.equals("textColorHex") {
                            let parsed = readOptionalString()
                            guard parsed.ok else { return nil }
                            textColorHex = parsed.value
                        } else {
                            return nil
                        }
                    case 13 where key.equals("fontSizeDelta"):
                        if !consumeNull() {
                            guard let v = readCGFloat() else { return nil }
                            fontSizeDelta = v
                        }
                    case 15:
                        if key.equals("isStrikethrough") {
                            if !consumeNull() {
                                guard let v = readBool() else { return nil }
                                isStrikethrough = v
                            }
                        } else if key.equals("latexExpression") {
                            let parsed = readOptionalString()
                            guard parsed.ok else { return nil }
                            latexExpression = parsed.value
                        } else {
                            return nil
                        }
                    default:
                        return nil
                    }
                    skipWhitespace()
                    if consume(0x2C) { continue }
                    guard consume(0x7D) else { return nil }
                    break
                }
            }
            return TextRun(
                id: id ?? UUID(), text: text, isBold: isBold, isItalic: isItalic,
                isUnderline: isUnderline, isStrikethrough: isStrikethrough, isInlineCode: isInlineCode,
                highlight: highlight, highlightHex: highlightHex, textColorHex: textColorHex,
                fontSizeDelta: fontSizeDelta, link: nil, tagName: tagName,
                mathResult: mathResult, latexExpression: latexExpression
            )
        }
    }
}
