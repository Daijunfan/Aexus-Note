#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation

// MARK: - Path & Color Helpers

func rgba(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, alpha])!
}

/// Builds a smooth macOS-style superellipse squircle path inside `rect`.
func makeSquirclePath(in rect: CGRect, exponent: CGFloat = 5.0, steps: Int = 512) -> CGPath {
    let path = CGMutablePath()
    let cx = rect.midX
    let cy = rect.midY
    let rx = rect.width * 0.5
    let ry = rect.height * 0.5
    let power = 2.0 / exponent

    for i in 0..<steps {
        let theta = (CGFloat(i) / CGFloat(steps)) * (.pi * 2.0)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let x = cx + rx * copysign(pow(abs(cosT), power), cosT)
        let y = cy + ry * copysign(pow(abs(sinT), power), sinT)
        if i == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

func drawLinearGradient(
    in ctx: CGContext,
    colors: [CGColor],
    locations: [CGFloat],
    start: CGPoint,
    end: CGPoint
) {
    let space = CGColorSpaceCreateDeviceRGB()
    guard let gradient = CGGradient(
        colorsSpace: space,
        colors: colors as CFArray,
        locations: locations
    ) else {
        return
    }
    ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

// MARK: - Icon Renderer (1024x1024 Design Space, Bottom-Up CoreGraphics Coordinates)

func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return nil
    }
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        return nil
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    defer { NSGraphicsContext.restoreGraphicsState() }

    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let designSize: CGFloat = 1024.0
    let scale = CGFloat(pixelSize) / designSize
    ctx.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    ctx.scaleBy(x: scale, y: scale)

    // Outer macOS icon grid bounds (824x824 centered inside 1024x1024)
    let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squirclePath = makeSquirclePath(in: iconRect)

    // 1. Soft Ambient + Contact Drop Shadow behind squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14 * scale),
        blur: max(1.5, 28.0 * scale),
        color: rgba(0x1E1605, alpha: 0.28)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(rgba(0xFFFDF7))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -4 * scale),
        blur: max(0.8, 8.0 * scale),
        color: rgba(0x1E1605, alpha: 0.14)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(rgba(0xFFFDF7))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clip to Squircle Body
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Warm ivory paper background (#FFFDF7 -> #F8F3E6)
    drawLinearGradient(
        in: ctx,
        colors: [rgba(0xFFFDF7), rgba(0xFBF7EC), rgba(0xF6F0DF)],
        locations: [0.0, 0.55, 1.0],
        start: CGPoint(x: 512, y: iconRect.maxY),
        end: CGPoint(x: 512, y: iconRect.minY)
    )

    // 3. Soft Ruled Lines across paper body
    let ruleYPositions: [CGFloat] = [612, 522, 432, 342, 252]
    let ruleWidth: CGFloat = pixelSize <= 32 ? 8.0 : 3.2
    ctx.saveGState()
    ctx.setStrokeColor(rgba(0xC9BFA8, alpha: 0.45))
    ctx.setLineWidth(ruleWidth)
    for y in ruleYPositions {
        ctx.move(to: CGPoint(x: iconRect.minX, y: y))
        ctx.addLine(to: CGPoint(x: iconRect.maxX, y: y))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle folded corner sheen at bottom-right
    ctx.saveGState()
    let sheenPath = CGMutablePath()
    sheenPath.move(to: CGPoint(x: iconRect.maxX - 185, y: iconRect.minY))
    sheenPath.addLine(to: CGPoint(x: iconRect.maxX, y: iconRect.minY + 185))
    sheenPath.addLine(to: CGPoint(x: iconRect.maxX, y: iconRect.minY))
    sheenPath.closeSubpath()
    ctx.addPath(sheenPath)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [rgba(0xFFFFFF, alpha: 0.0), rgba(0xE8DEC2, alpha: 0.48)],
        locations: [0.0, 1.0],
        start: CGPoint(x: iconRect.maxX - 165, y: iconRect.minY + 165),
        end: CGPoint(x: iconRect.maxX, y: iconRect.minY)
    )
    ctx.restoreGState()

    // 4. Golden-Yellow Top Header Cap (#F5C211 -> #E5A900)
    let headerBottomY: CGFloat = 716.0
    let headerRect = CGRect(
        x: iconRect.minX,
        y: headerBottomY,
        width: iconRect.width,
        height: iconRect.maxY - headerBottomY
    )
    ctx.saveGState()
    ctx.clip(to: headerRect)
    drawLinearGradient(
        in: ctx,
        colors: [rgba(0xF9CE26), rgba(0xF5C211), rgba(0xE5A900)],
        locations: [0.0, 0.45, 1.0],
        start: CGPoint(x: 512, y: iconRect.maxY),
        end: CGPoint(x: 512, y: headerBottomY)
    )

    // Subtle top specular highlight inside yellow cap
    drawLinearGradient(
        in: ctx,
        colors: [rgba(0xFFFFFF, alpha: 0.34), rgba(0xFFFFFF, alpha: 0.0)],
        locations: [0.0, 1.0],
        start: CGPoint(x: 512, y: iconRect.maxY),
        end: CGPoint(x: 512, y: iconRect.maxY - 26)
    )
    ctx.restoreGState()

    // Crisp bottom seam under header cap
    ctx.saveGState()
    ctx.setFillColor(rgba(0xB88200, alpha: 0.25))
    ctx.fill(CGRect(x: iconRect.minX, y: headerBottomY - 4, width: iconRect.width, height: 4))
    ctx.restoreGState()

    // 5. Subtle Stitched / Dashed Divider Line beneath yellow cap
    let stitchY = headerBottomY - 22.0
    ctx.saveGState()
    ctx.setStrokeColor(rgba(0xC2B496, alpha: 0.72))
    ctx.setLineWidth(pixelSize <= 32 ? 7.0 : 3.5)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: pixelSize <= 32 ? [24, 20] : [14, 12])
    ctx.move(to: CGPoint(x: iconRect.minX + 36, y: stitchY))
    ctx.addLine(to: CGPoint(x: iconRect.maxX - 36, y: stitchY))
    ctx.strokePath()
    ctx.restoreGState()

    // 6. Subtle Note Preview Accent Lines + Golden Knowledge Badge / Monogram
    if pixelSize >= 32 {
        // Subtle abstract note content bars on left side for crisp Apple Notes personality
        let barAlpha: CGFloat = 0.22
        ctx.saveGState()
        ctx.setFillColor(rgba(0x7A705C, alpha: barAlpha))
        let titleBar = CGPath(roundedRect: CGRect(x: 196, y: 634, width: 340, height: 18), cornerWidth: 9, cornerHeight: 9, transform: nil)
        ctx.addPath(titleBar)
        ctx.fillPath()

        ctx.setFillColor(rgba(0x9A907C, alpha: barAlpha * 0.85))
        for (idx, w) in [(0, 440.0), (1, 370.0), (2, 290.0)] {
            let y = 544.0 - CGFloat(idx) * 90.0
            let bar = CGPath(roundedRect: CGRect(x: 196, y: y, width: w, height: 13), cornerWidth: 6.5, cornerHeight: 6.5, transform: nil)
            ctx.addPath(bar)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    // Golden Accent Badge with Aexus Linked-"A" Monogram in lower-right
    let badgeCenter = CGPoint(x: 742, y: 276)
    let badgeRadius: CGFloat = 78.0
    let badgeRect = CGRect(
        x: badgeCenter.x - badgeRadius,
        y: badgeCenter.y - badgeRadius,
        width: badgeRadius * 2,
        height: badgeRadius * 2
    )

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -5 * scale),
        blur: max(1.0, 12.0 * scale),
        color: rgba(0x8A6300, alpha: 0.26)
    )
    ctx.setFillColor(rgba(0xE8AD00))
    ctx.fillEllipse(in: badgeRect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: badgeRect)
    ctx.clip()
    drawLinearGradient(
        in: ctx,
        colors: [rgba(0xF7CA18), rgba(0xE3A400)],
        locations: [0.0, 1.0],
        start: CGPoint(x: badgeCenter.x, y: badgeRect.maxY),
        end: CGPoint(x: badgeCenter.x, y: badgeRect.minY)
    )
    ctx.restoreGState()

    // Crisp white stylized "A" monogram inside badge (two diagonal strokes + crossbar)
    ctx.saveGState()
    ctx.setStrokeColor(rgba(0xFFFDF7, alpha: 0.96))
    ctx.setLineWidth(pixelSize <= 32 ? 20.0 : 14.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let apex = CGPoint(x: badgeCenter.x, y: badgeCenter.y + 38)
    let leftFoot = CGPoint(x: badgeCenter.x - 32, y: badgeCenter.y - 34)
    let rightFoot = CGPoint(x: badgeCenter.x + 32, y: badgeCenter.y - 34)
    ctx.move(to: leftFoot)
    ctx.addLine(to: apex)
    ctx.addLine(to: rightFoot)
    ctx.strokePath()

    ctx.move(to: CGPoint(x: badgeCenter.x - 19, y: badgeCenter.y - 9))
    ctx.addLine(to: CGPoint(x: badgeCenter.x + 19, y: badgeCenter.y - 9))
    ctx.strokePath()

    // Node dot at apex to hint at Aexus Knowledge Graph
    ctx.setFillColor(rgba(0xFFFDF7, alpha: 1.0))
    ctx.fillEllipse(in: CGRect(x: apex.x - 9, y: apex.y - 9, width: 18, height: 18))
    ctx.restoreGState()

    // 7. Subtle Inner Squircle Edge Rim for Light/Dark Finder contrast
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(rgba(0x6E5D38, alpha: 0.14))
    ctx.setLineWidth(pixelSize <= 32 ? 12.0 : 3.0)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // End squircle clip

    return rep.representation(using: .png, properties: [:])
}

// MARK: - Main Entrypoint

func resolveOutputPath() -> URL {
    let args = CommandLine.arguments
    if let outIdx = args.firstIndex(of: "--output"), outIdx + 1 < args.count {
        let raw = args[outIdx + 1]
        if raw.hasPrefix("/") {
            return URL(fileURLWithPath: raw).standardizedFileURL
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(raw)
            .standardizedFileURL
    }

    let scriptPath = #filePath
    let scriptURL: URL
    if scriptPath.hasPrefix("/") {
        scriptURL = URL(fileURLWithPath: scriptPath).standardizedFileURL
    } else {
        scriptURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(scriptPath)
            .standardizedFileURL
    }
    let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
    return repoRoot.appendingPathComponent("Resources/AppIcon.icns")
}

let outputURL = resolveOutputPath()
let fm = FileManager.default
try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let tempDir = fm.temporaryDirectory.appendingPathComponent("AexusIcon-\(UUID().uuidString)")
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset")
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer {
    try? fm.removeItem(at: tempDir)
}

let specs: [(filename: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    guard let pngData = renderIcon(pixelSize: spec.pixels) else {
        fputs("error: failed to render \(spec.filename)\n", stderr)
        exit(1)
    }
    let fileURL = iconsetURL.appendingPathComponent(spec.filename)
    try pngData.write(to: fileURL)
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]

let errPipe = Pipe()
process.standardError = errPipe

try process.run()
process.waitUntilExit()

if process.terminationStatus != 0 {
    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
    let errMsg = String(data: errData, encoding: .utf8) ?? "unknown iconutil error"
    fputs("error: iconutil exited with status \(process.terminationStatus): \(errMsg)\n", stderr)
    exit(process.terminationStatus)
}

let attrs = try fm.attributesOfItem(atPath: outputURL.path)
let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
guard size > 0 else {
    fputs("error: generated icon at \(outputURL.path) is empty\n", stderr)
    exit(1)
}

print("Generated \(outputURL.path) (\(size) bytes)")
