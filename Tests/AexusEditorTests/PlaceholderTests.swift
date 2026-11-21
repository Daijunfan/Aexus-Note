import XCTest
@testable import AexusEditor

final class PlaceholderTests: XCTestCase {
    func testEditorStubControllerInitialization() {
        let controller = EditorCommandController()
        XCTAssertEqual(controller.activeFormatting.paragraphStyle, .body)
    }
}
