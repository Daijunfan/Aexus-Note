import Foundation
import AexusCore

/// Conservative logical payload cost, not allocator usage or process resident memory.
enum NotePayloadCost {
    static func note(_ note: Note) -> Int {
        var cost = Counter()
        cost.add(MemoryLayout<Note>.stride)
        cost.stringPayload(note.title)
        cost.stringPayload(note.snippet)
        cost.stringPayload(note.plainText)
        cost.stringArrayPayload(note.tags)
        cost.documentPayload(note.document)
        return cost.value
    }

    /// Counts the real document and its supplied derived projections without encoding them.
    static func write(
        document: NoteDocument,
        plainText: String,
        snippet: String,
        tags: [String]
    ) -> Int {
        var cost = Counter()
        cost.add(MemoryLayout<NoteDocument>.stride)
        cost.addProduct(2, MemoryLayout<String>.stride)
        cost.add(MemoryLayout<[String]>.stride)
        cost.documentPayload(document)
        cost.stringPayload(plainText)
        cost.stringPayload(snippet)
        cost.stringArrayPayload(tags)
        return cost.value
    }

    private struct Counter {
        private(set) var value = 0

        mutating func add(_ amount: Int) {
            guard value != Int.max else { return }
            let (sum, overflow) = value.addingReportingOverflow(max(0, amount))
            value = overflow ? Int.max : sum
        }

        mutating func addProduct(_ count: Int, _ stride: Int) {
            let (product, overflow) = max(0, count).multipliedReportingOverflow(by: max(0, stride))
            add(overflow ? Int.max : product)
        }

        // Charge a backing-storage allowance even for inline/shared strings.
        // Two bytes per UTF-8 byte conservatively covers a UTF-16 representation too.
        mutating func stringPayload(_ text: String) {
            add(32)
            let (bytes, overflow) = text.utf8.count.multipliedReportingOverflow(by: 2)
            add(overflow ? Int.max : max(16, bytes))
        }

        mutating func stringPayload(_ text: String?) {
            if let text { stringPayload(text) }
        }

        mutating func arrayPayload<Element>(_ values: [Element]) {
            add(32)
            addProduct(values.count, MemoryLayout<Element>.stride)
        }

        mutating func stringArrayPayload(_ values: [String]) {
            arrayPayload(values)
            for value in values { stringPayload(value) }
        }

        mutating func documentPayload(_ document: NoteDocument) {
            arrayPayload(document.segments)
            for segment in document.segments {
                switch segment {
                case .richText(_, let paragraphs):
                    arrayPayload(paragraphs)
                    for paragraph in paragraphs {
                        stringPayload(paragraph.codeLanguage)
                        arrayPayload(paragraph.runs)
                        for run in paragraph.runs {
                            stringPayload(run.text)
                            stringPayload(run.textColorHex)
                            stringPayload(run.tagName)
                            stringPayload(run.mathResult)
                            stringPayload(run.latexExpression)
                            if let link = run.link {
                                switch link {
                                case .url(let url):
                                    stringPayload(url)
                                case .note(_, let title):
                                    stringPayload(title)
                                }
                            }
                        }
                    }
                case .table(_, let table):
                    arrayPayload(table.rows)
                    for row in table.rows { stringArrayPayload(row) }
                    if let widths = table.columnWidths { arrayPayload(widths) }
                case .sketch(_, let sketch):
                    arrayPayload(sketch.strokes)
                    for stroke in sketch.strokes {
                        stringPayload(stroke.colorHex)
                        arrayPayload(stroke.points)
                    }
                case .audio(_, _, _, let transcript):
                    stringPayload(transcript)
                case .bookmark(_, let url, let title, let description):
                    stringPayload(url)
                    stringPayload(title)
                    stringPayload(description)
                case .drawioDiagram(_, _, let caption):
                    stringPayload(caption)
                case .latex(_, let expression):
                    stringPayload(expression)
                case .attachment, .divider, .database:
                    break
                }
            }
        }
    }
}
