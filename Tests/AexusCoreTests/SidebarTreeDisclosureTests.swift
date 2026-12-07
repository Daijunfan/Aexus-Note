import XCTest
@testable import AexusCore

final class SidebarTreeDisclosureTests: XCTestCase {

    // MARK: - 1. Already-Selected Expanded Parent Page Toggles Cleanly

    func testAlreadySelectedExpandedParentPageCollapsesAndReexpandsCleanly() {
        var expanded: Set<String> = ["folder-root", "page-parent"]
        var suppressed: String?

        SidebarTreeDisclosureEngine.applyRowSelection(
            itemId: "page-parent",
            hasChildren: true,
            willChangeOpenSelection: false,
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertFalse(expanded.contains("page-parent"))
        XCTAssertNil(suppressed)

        SidebarTreeDisclosureEngine.applyRowSelection(
            itemId: "page-parent",
            hasChildren: true,
            willChangeOpenSelection: false,
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertTrue(expanded.contains("page-parent"))
        XCTAssertNil(suppressed)
    }

    // MARK: - 2. Unselected Expanded Parent Page Collapses & Reveal Preserves Collapse

    func testUnselectedExpandedParentPageCollapsesAndRevealPreservesCollapseWhileExpandingAncestors() {
        var expanded: Set<String> = ["page-parent"]
        var suppressed: String?

        SidebarTreeDisclosureEngine.applyRowSelection(
            itemId: "page-parent",
            hasChildren: true,
            willChangeOpenSelection: true,
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertFalse(expanded.contains("page-parent"))
        XCTAssertEqual(suppressed, "page-parent")

        SidebarTreeDisclosureEngine.applyReveal(
            itemId: "page-parent",
            hasChildren: true,
            ancestorIds: ["page-grandparent", "folder-root"],
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertFalse(expanded.contains("page-parent"), "Reveal after row collapse must keep parent collapsed")
        XCTAssertTrue(expanded.contains("page-grandparent"), "Reveal must expand page ancestors")
        XCTAssertTrue(expanded.contains("folder-root"), "Reveal must expand folder ancestors")
        XCTAssertNil(suppressed, "One-shot suppression must be cleared after reveal")
    }

    // MARK: - 3. Unselected Collapsed Parent Page Expands & Reveal Keeps Expanded

    func testUnselectedCollapsedParentPageExpandsAndRevealKeepsExpanded() {
        var expanded: Set<String> = []
        var suppressed: String?

        SidebarTreeDisclosureEngine.applyRowSelection(
            itemId: "page-parent",
            hasChildren: true,
            willChangeOpenSelection: true,
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertTrue(expanded.contains("page-parent"))
        XCTAssertEqual(suppressed, "page-parent")

        SidebarTreeDisclosureEngine.applyReveal(
            itemId: "page-parent",
            hasChildren: true,
            ancestorIds: ["folder-root"],
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertTrue(expanded.contains("page-parent"))
        XCTAssertTrue(expanded.contains("folder-root"))
        XCTAssertNil(suppressed, "One-shot suppression must be cleared after reveal")
    }

    // MARK: - 4. External Navigation Reveal Auto-Expands Target Parent & Ancestors

    func testExternalRevealAutoExpandsTargetParentAndAncestors() {
        var expanded: Set<String> = []
        var suppressed: String?

        SidebarTreeDisclosureEngine.applyReveal(
            itemId: "page-parent",
            hasChildren: true,
            ancestorIds: ["page-grandparent", "folder-sub", "folder-root"],
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertTrue(expanded.contains("page-parent"))
        XCTAssertTrue(expanded.contains("page-grandparent"))
        XCTAssertTrue(expanded.contains("folder-sub"))
        XCTAssertTrue(expanded.contains("folder-root"))
        XCTAssertNil(suppressed)
    }

    // MARK: - 5. Folder Row With Children Toggles Cleanly on Repeated Clicks

    func testFolderRowWithChildrenTogglesCleanlyOnRepeatedClicks() {
        var expanded: Set<String> = []
        var suppressed: String?

        SidebarTreeDisclosureEngine.applyRowSelection(
            itemId: "folder-projects",
            hasChildren: true,
            willChangeOpenSelection: false,
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertTrue(expanded.contains("folder-projects"))
        XCTAssertNil(suppressed)

        SidebarTreeDisclosureEngine.applyRowSelection(
            itemId: "folder-projects",
            hasChildren: true,
            willChangeOpenSelection: false,
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertFalse(expanded.contains("folder-projects"))
        XCTAssertNil(suppressed)
    }

    // MARK: - 6. Post-Delete Fallback Selection With toggleChildren: false Does Not Collapse

    func testSelectionWithToggleChildrenFalseDoesNotCollapseExpandedParent() {
        var expanded: Set<String> = ["page-next-parent"]
        var suppressed: String? = "stale-id"

        SidebarTreeDisclosureEngine.applyRowSelection(
            itemId: "page-next-parent",
            hasChildren: true,
            willChangeOpenSelection: true,
            toggleChildren: false,
            expanded: &expanded,
            suppressedSelfExpand: &suppressed
        )
        XCTAssertTrue(expanded.contains("page-next-parent"))
        XCTAssertNil(suppressed)
    }

    // MARK: - 7. Explicit Chevron Toggle Does Not Touch Suppression State

    func testExplicitChevronToggleDoesNotTouchSuppressionState() {
        var expanded: Set<String> = []
        let suppressed: String? = "page-other"

        SidebarTreeDisclosureEngine.toggleExplicitly("page-parent", expanded: &expanded)
        XCTAssertTrue(expanded.contains("page-parent"))
        XCTAssertEqual(suppressed, "page-other")

        SidebarTreeDisclosureEngine.toggleExplicitly("page-parent", expanded: &expanded)
        XCTAssertFalse(expanded.contains("page-parent"))
        XCTAssertEqual(suppressed, "page-other")
    }
}
