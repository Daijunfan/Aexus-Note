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

/// Detects the dark squircle bounding box inside the source artwork so outer white padding is cleanly stripped.
func detectArtworkCropRect(in cgImage: CGImage) -> CGRect {
    let w = cgImage.width
    let h = cgImage.height
    let bytesPerRow = w * 4
    var pixels = [UInt8](repeating: 255, count: h * bytesPerRow)
    guard let ctx = CGContext(
        data: &pixels,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return CGRect(x: 0, y: 0, width: w, height: h)
    }
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

    var minX = w
    var maxX = 0
    var minY = h
    var maxY = 0
    for y in 0..<h {
        let rowOffset = y * bytesPerRow
        for x in 0..<w {
            let idx = rowOffset + x * 4
            if pixels[idx] < 200 || pixels[idx + 1] < 200 || pixels[idx + 2] < 200 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
    }

    guard maxX > minX, maxY > minY else {
        return CGRect(x: 0, y: 0, width: w, height: h)
    }

    // Inset slightly (0.4% of bbox) to ensure anti-aliased white border pixels from JPEG never leak into the squircle edge.
    let rawW = CGFloat(maxX - minX + 1)
    let rawH = CGFloat(maxY - minY + 1)
    let inset = max(2.0, min(rawW, rawH) * 0.004)
    return CGRect(
        x: CGFloat(minX) + inset,
        y: CGFloat(minY) + inset,
        width: rawW - inset * 2.0,
        height: rawH - inset * 2.0
    ).integral
}

// MARK: - Icon Renderer (1024x1024 Design Space)

func renderIcon(pixelSize: Int, croppedArtwork: CGImage) -> Data? {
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

    // Full-bleed opaque 1024x1024 black canvas so macOS 26 Tahoe applies its native
    // Liquid Glass squircle mask, bevel, and shadow without wrapping the icon in a legacy gray plate.
    ctx.setFillColor(rgba(0x000000))
    ctx.fill(CGRect(x: 0, y: 0, width: designSize, height: designSize))

    // Clip the cropped source artwork to a slightly inset squircle so the white outer corners
    // of the source JPEG are completely discarded while the centered winged "N" stays full-res.
    let artRect = CGRect(x: 44, y: 44, width: 936, height: 936)
    let clipRect = artRect.insetBy(dx: 16, dy: 16)
    let squirclePath = makeSquirclePath(in: clipRect)

    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()
    ctx.draw(croppedArtwork, in: artRect)
    ctx.restoreGState()

    return rep.representation(using: .png, properties: [:])
}

// MARK: - Main Entrypoint

func resolveRepoRoot() -> URL {
    let scriptPath = #filePath
    let scriptURL: URL
    if scriptPath.hasPrefix("/") {
        scriptURL = URL(fileURLWithPath: scriptPath).standardizedFileURL
    } else {
        scriptURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(scriptPath)
            .standardizedFileURL
    }
    return scriptURL.deletingLastPathComponent().deletingLastPathComponent()
}

func resolvePath(flag: String, defaultRelative: String) -> URL {
    let args = CommandLine.arguments
    if let idx = args.firstIndex(of: flag), idx + 1 < args.count {
        let raw = args[idx + 1]
        if raw.hasPrefix("/") {
            return URL(fileURLWithPath: raw).standardizedFileURL
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(raw)
            .standardizedFileURL
    }
    return resolveRepoRoot().appendingPathComponent(defaultRelative)
}

let sourceURL = resolvePath(flag: "--source", defaultRelative: "Resources/AppIconSource.jpeg")
let outputURL = resolvePath(flag: "--output", defaultRelative: "Resources/AppIcon.icns")

guard let sourceImage = NSImage(contentsOf: sourceURL),
      let sourceCG = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("error: failed to load source icon artwork at \(sourceURL.path)\n", stderr)
    exit(1)
}

let cropRect = detectArtworkCropRect(in: sourceCG)
guard let croppedCG = sourceCG.cropping(to: cropRect) else {
    fputs("error: failed to crop source icon artwork with rect \(cropRect)\n", stderr)
    exit(1)
}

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
    guard let pngData = renderIcon(pixelSize: spec.pixels, croppedArtwork: croppedCG) else {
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

print("Generated \(outputURL.path) (\(size) bytes) from \(sourceURL.path)")
