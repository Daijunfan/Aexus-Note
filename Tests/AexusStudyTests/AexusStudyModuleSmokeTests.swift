import XCTest
@testable import AexusStudy
import AexusCore

final class AexusStudyModuleSmokeTests: XCTestCase {
    func testModuleVersion() {
        XCTAssertEqual(AexusStudyModule.version, "1.0.0")
    }
}
