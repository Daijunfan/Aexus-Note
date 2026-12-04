import XCTest
import Foundation
import AppKit
import AexusCore
@testable import AexusEditor

@MainActor
final class V2Lane05EditorHotPathTests: XCTestCase {
    func testSmartTriggerSyntaxPrecedenceAndBoundaries() {
        let cases: [(prefix: String, style: ParagraphStyle, kind: SmartTriggerKind?, offset: Int?)] = [
            ("", .body, nil, nil),
            ("ordinary text", .body, nil, nil),
            ("/", .body, .slashCommand(query: ""), 0),
            (" \t/head", .body, .slashCommand(query: "head"), 2),
            ("/he ad", .body, nil, nil),
            ("/he\t", .body, .slashCommand(query: "he\t"), 0),
            ("/[[x", .body, .slashCommand(query: "[[x"), 0),
            ("prefix[[two words", .body, .noteLink(prefix: "[[", query: "two words"), 6),
            ("[[done]]", .body, nil, nil),
            ("[[old]] [[new", .body, .noteLink(prefix: "[[", query: "new"), 8),
            ("[[x\n", .body, nil, nil),
            (">>two words", .body, .noteLink(prefix: ">>", query: "two words"), 0),
            ("a>>x", .body, nil, nil),
            (">>a x>>b", .body, nil, nil),
            ("x\u{00A0}>>a", .body, .noteLink(prefix: ">>", query: "a"), 2),
            ("#", .body, nil, nil),
            (" #", .body, .tag(query: ""), 1),
            ("##", .body, nil, nil),
            ("# heading", .body, nil, nil),
            ("a #t\t", .body, .tag(query: "t\t"), 2),
            ("#a x#b", .body, nil, nil),
            ("::", .checklist, .taskCategory(query: ""), 0),
            ("::", .body, nil, nil),
            ("x::a", .checklist, nil, nil),
            ("x ::a b", .checklist, nil, nil),
            ("x ::a\t", .checklist, .taskCategory(query: "a\t"), 2),
            ("[[x #tag", .checklist, .noteLink(prefix: "[[", query: "x #tag"), 0),
            (">>x #tag", .checklist, .noteLink(prefix: ">>", query: "x #tag"), 0),
            ("[[done]] #tag", .body, .tag(query: "tag"), 9)
        ]

        for item in cases {
            let match = SmartTriggerMatcher.match(in: item.prefix, paragraphStyle: item.style)
            XCTAssertEqual(match?.kind, item.kind, item.prefix.debugDescription)
            XCTAssertEqual(match?.utf16Offset, item.offset, item.prefix.debugDescription)
        }
    }

    func testSmartTriggerOffsetsUseUTF16AcrossUnicodePrefixes() throws {
        let cases: [(prefix: String, kind: SmartTriggerKind, offset: Int)] = [
            ("😀 [[Road", .noteLink(prefix: "[[", query: "Road"), 3),
            ("e\u{301} #t", .tag(query: "t"), 3),
            ("甲😀 ::分类", .taskCategory(query: "分类"), 4)
        ]
        for item in cases {
            let match = try XCTUnwrap(SmartTriggerMatcher.match(in: item.prefix, paragraphStyle: .checklist))
            XCTAssertEqual(match.kind, item.kind)
            XCTAssertEqual(match.utf16Offset, item.offset)
            let matchedText = (item.prefix as NSString).substring(from: match.utf16Offset)
            switch match.kind {
            case .noteLink(let prefix, let query):
                XCTAssertEqual(matchedText, prefix + query)
            case .tag(let query):
                XCTAssertEqual(matchedText, "#" + query)
            case .taskCategory(let query):
                XCTAssertEqual(matchedText, "::" + query)
            case .slashCommand:
                XCTFail("Unexpected slash trigger")
            }
        }
    }

    func testLocalParagraphLookupMatchesFullInspectionAtEveryUTF16Position() throws {
        let ids = [
            UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
            UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
        ]
        let task = TaskMetadata(
            categoryId: ids[3],
            dueDate: Date(timeIntervalSince1970: 1_700_000_000),
            hasTime: true,
            priority: .high,
            isFlagged: true
        )
        let storage = NSMutableAttributedString(
            string: "甲😀e\u{301}\r\n",
            attributes: RichNoteConverter.baseAttributes(
                for: .heading, paragraphId: ids[0], isCollapsed: true, alignment: .center
            )
        )
        storage.append(NSAttributedString(
            string: "\n",
            attributes: RichNoteConverter.baseAttributes(
                for: .checklist, paragraphId: ids[1], isChecked: true, indentLevel: 2, taskMeta: task
            )
        ))
        storage.append(NSAttributedString(
            string: "乙\u{2028}丙\r丁\u{2029}戊\n",
            attributes: RichNoteConverter.baseAttributes(
                for: .monostyled, paragraphId: ids[2], codeLanguage: "swift", alignment: .trailing
            )
        ))
        let trailing = RichNoteConverter.baseAttributes(for: .body, paragraphId: ids[3])
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: trailing)

        XCTAssertEqual(storage.length, 16)
        XCTAssertEqual(infos.map(\.id), ids)
        XCTAssertEqual(infos.map(\.contentRange), [
            NSRange(location: 0, length: 6),
            NSRange(location: 7, length: 0),
            NSRange(location: 8, length: 7),
            NSRange(location: 16, length: 0)
        ])
        XCTAssertEqual(infos.map(\.fullRange), [
            NSRange(location: 0, length: 7),
            NSRange(location: 7, length: 1),
            NSRange(location: 8, length: 8),
            NSRange(location: 16, length: 0)
        ])
        XCTAssertEqual(infos[1].taskMeta, task)

        for location in 0...storage.length {
            let expected = try XCTUnwrap(infos.first {
                location >= $0.contentRange.location && location <= NSMaxRange($0.contentRange)
            })
            let actual = RichNoteConverter.paragraphInfo(
                in: storage, at: location, trailingParagraphAttributes: trailing
            )
            XCTAssertEqual(actual, expected, "UTF-16 location \(location)")
        }
    }

    func testLocalParagraphLookupUsesCurrentAttributesWithoutTextChanges() {
        let headingID = UUID(uuidString: "00000000-0000-0000-0000-000000000011")!
        let checklistID = UUID(uuidString: "00000000-0000-0000-0000-000000000012")!
        let storage = NSMutableAttributedString(
            string: "same text\n",
            attributes: RichNoteConverter.baseAttributes(
                for: .heading, paragraphId: headingID, isCollapsed: true
            )
        )
        XCTAssertEqual(RichNoteConverter.paragraphInfo(in: storage, at: 2).style, .heading)

        let task = TaskMetadata(categoryId: headingID, priority: .medium, isFlagged: true)
        storage.setAttributes(
            RichNoteConverter.baseAttributes(
                for: .checklist,
                paragraphId: checklistID,
                isChecked: true,
                indentLevel: 3,
                alignment: .trailing,
                taskMeta: task
            ),
            range: NSRange(location: 0, length: storage.length)
        )

        let actual = RichNoteConverter.paragraphInfo(in: storage, at: 2)
        XCTAssertEqual(storage.string, "same text\n")
        XCTAssertEqual(actual, RichNoteConverter.paragraphInfos(in: storage)[0])
        XCTAssertEqual(actual.id, checklistID)
        XCTAssertEqual(actual.style, .checklist)
        XCTAssertTrue(actual.isChecked)
        XCTAssertEqual(actual.indentLevel, 3)
        XCTAssertEqual(actual.alignment, .trailing)
        XCTAssertFalse(actual.isCollapsed)
        XCTAssertEqual(actual.taskMeta, task)
    }

    func testTrailingAndEmptyParagraphMetadataRemainExplicit() {
        let headingID = UUID(uuidString: "00000000-0000-0000-0000-000000000021")!
        let trailingID = UUID(uuidString: "00000000-0000-0000-0000-000000000022")!
        let heading = RichNoteConverter.baseAttributes(for: .heading, paragraphId: headingID)
        let trailing = RichNoteConverter.baseAttributes(
            for: .checklist, paragraphId: trailingID, isChecked: true, indentLevel: 2
        )
        let storage = NSAttributedString(string: "Heading\n", attributes: heading)
        let explicit = RichNoteConverter.paragraphInfo(
            in: storage, at: storage.length, trailingParagraphAttributes: trailing
        )
        XCTAssertEqual(explicit.id, trailingID)
        XCTAssertEqual(explicit.style, .checklist)
        XCTAssertTrue(explicit.isChecked)
        XCTAssertEqual(explicit.contentRange, NSRange(location: storage.length, length: 0))
        XCTAssertEqual(explicit, RichNoteConverter.paragraphInfos(
            in: storage, trailingParagraphAttributes: trailing
        ).last)

        let inherited = RichNoteConverter.paragraphInfo(in: storage, at: storage.length)
        XCTAssertEqual(inherited.id, headingID)
        XCTAssertEqual(inherited.style, .heading)

        let empty = NSAttributedString(string: "")
        let emptyInfo = RichNoteConverter.paragraphInfo(
            in: empty, at: 0, trailingParagraphAttributes: trailing
        )
        XCTAssertEqual(emptyInfo.id, trailingID)
        XCTAssertEqual(emptyInfo.index, 0)
        XCTAssertEqual(emptyInfo.fullRange, NSRange(location: 0, length: 0))
        XCTAssertEqual(emptyInfo, RichNoteConverter.paragraphInfos(
            in: empty, trailingParagraphAttributes: trailing
        ).first)
    }
}
