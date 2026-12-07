import XCTest
import CoreGraphics
@testable import AexusCore
@testable import AexusGraph

final class CommercialPolishM11GraphTests: XCTestCase {

    // MARK: - Freeform Draw.io Clean-Canvas Tool Modes, Stencils & Semantic Palette Contrast

    func testFreeformDrawioToolModesQuickShapesAndSemanticPaletteContrast() {
        XCTAssertEqual(DrawioCanvasToolMode.allCases.count, 3)
        XCTAssertEqual(DrawioQuickShapeKind.allCases.count, 16)
        XCTAssertEqual(DrawioAlignAction.allCases.count, 8)
        XCTAssertEqual(DrawioEdgeRoutingKind.allCases.count, 3)
        XCTAssertEqual(DrawioSemanticStylePreset.curated.count, 8)

        func luminance(_ hex: String) -> Double {
            var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.hasPrefix("#") { clean.removeFirst() }
            guard clean.count == 6, let val = UInt32(clean, radix: 16) else { return 0 }
            func lin(_ byte: UInt32) -> Double {
                let c = Double(byte) / 255.0
                return c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * lin((val >> 16) & 0xFF) + 0.7152 * lin((val >> 8) & 0xFF) + 0.0722 * lin(val & 0xFF)
        }

        for preset in DrawioSemanticStylePreset.curated {
            let lFill = luminance(preset.fillHex)
            let lFont = luminance(preset.fontHex)
            let ratio = (max(lFill, lFont) + 0.05) / (min(lFill, lFont) + 0.05)
            XCTAssertGreaterThan(
                ratio,
                4.5,
                "DrawioSemanticStylePreset '\(preset.id)' must satisfy WCAG AA 4.5:1 text contrast on its fill (got \(ratio))"
            )
        }
    }
}
