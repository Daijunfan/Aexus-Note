import XCTest
import Foundation
import AexusCore

final class V2Lane07DrawioEdgeTests: XCTestCase {
    func testDirectedEdgesPreserveFirstEncounterAcrossPagesAndDistinctLabels() {
        let source = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let target = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        let xml = """
        <mxfile>
          <diagram id="first"><mxGraphModel><root>
            <object id="a" aexusNoteId="\(source.uuidString)"><mxCell vertex="1" /></object>
            <object id="b" aexusNoteId="\(target.uuidString)"><mxCell vertex="1" /></object>
            <mxCell id="e1" edge="1" source="a" target="b" value="First" />
            <mxCell id="e2" edge="1" source="a" target="b" value="First" />
            <mxCell id="e3" edge="1" source="a" target="b" value="Second" />
          </root></mxGraphModel></diagram>
          <diagram id="second"><mxGraphModel><root>
            <object id="x" aexusNoteId="\(source.uuidString)"><mxCell vertex="1" /></object>
            <object id="y" aexusNoteId="\(target.uuidString)"><mxCell vertex="1" /></object>
            <mxCell id="e4" edge="1" source="x" target="y" value="First" />
            <mxCell id="e5" edge="1" source="y" target="x" value="Return" />
            <mxCell id="e6" edge="1" source="x" target="x" value="Self" />
            <mxCell id="e7" edge="1" source="x" target="missing" value="Missing" />
            <mxCell id="e8" edge="1" source="x" target="y" value="Second" />
          </root></mxGraphModel></diagram>
        </mxfile>
        """

        XCTAssertEqual(DrawioCompilerEngine.extractDirectedEdges(fromXML: xml), [
            DrawioDirectedNoteEdge(sourceNoteId: source, targetNoteId: target, label: "First"),
            DrawioDirectedNoteEdge(sourceNoteId: source, targetNoteId: target, label: "Second"),
            DrawioDirectedNoteEdge(sourceNoteId: target, targetNoteId: source, label: "Return")
        ])
    }

    func testDirectedEdgesRetainCompletedPagesWhenTrailingXMLIsMalformed() {
        let source = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let target = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        let xml = """
        <mxfile>
          <diagram id="complete"><mxGraphModel><root>
            <object id="a" aexusNoteId="\(source.uuidString)"><mxCell vertex="1" /></object>
            <object id="b" aexusNoteId="\(target.uuidString)"><mxCell vertex="1" /></object>
            <mxCell id="e1" edge="1" source="a" target="b" value="Complete" />
          </root></mxGraphModel></diagram>
          <diagram id="partial"><mxGraphModel><root>
        """

        XCTAssertEqual(DrawioCompilerEngine.extractDirectedEdges(fromXML: xml), [
            DrawioDirectedNoteEdge(sourceNoteId: source, targetNoteId: target, label: "Complete")
        ])
    }
}
