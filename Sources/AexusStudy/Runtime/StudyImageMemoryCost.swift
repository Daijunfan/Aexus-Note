import AppKit

/// Estimates representation storage without raster conversion or changing image resolution.
/// Active views and AppKit's internal rendering copies are outside the retained-cache budget.
enum StudyImageMemoryCost {
    static func estimate(image: NSImage) -> Int {
        let representations = image.representations
        let fallbackWidth = dimension(image.size.width)
        let fallbackHeight = dimension(image.size.height)
        guard !representations.isEmpty else {
            return pixelCost(width: fallbackWidth, height: fallbackHeight)
        }

        var total = 0
        var visited = Set<ObjectIdentifier>()
        for representation in representations {
            guard visited.insert(ObjectIdentifier(representation)).inserted else { continue }
            let cost: Int
            if let bitmap = representation as? NSBitmapImageRep, bitmap.bytesPerRow > 0 {
                let planes = bitmap.isPlanar ? max(1, bitmap.samplesPerPixel) : 1
                cost = product(product(bitmap.bytesPerRow, max(1, bitmap.pixelsHigh)), planes)
            } else {
                let width = representation.pixelsWide > 0 ? representation.pixelsWide : fallbackWidth
                let height = representation.pixelsHigh > 0 ? representation.pixelsHigh : fallbackHeight
                cost = pixelCost(width: width, height: height)
            }
            let (sum, overflow) = total.addingReportingOverflow(cost)
            guard !overflow else { return Int.max }
            total = sum
            if total == Int.max { return Int.max }
        }
        return max(1, total)
    }

    private static func pixelCost(width: Int, height: Int) -> Int {
        product(product(max(1, width), max(1, height)), 4)
    }

    private static func product(_ lhs: Int, _ rhs: Int) -> Int {
        let (value, overflow) = max(1, lhs).multipliedReportingOverflow(by: max(1, rhs))
        return overflow ? Int.max : value
    }

    private static func dimension(_ value: CGFloat) -> Int {
        guard value.isFinite else { return Int.max }
        guard value > 1 else { return 1 }
        let rounded = value.rounded(.up)
        guard rounded < CGFloat(Int.max) else { return Int.max }
        return max(1, Int(rounded))
    }
}
