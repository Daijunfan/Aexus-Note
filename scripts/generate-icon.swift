#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation

// MARK: - Color Helpers

func rgba(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, alpha])!
}

// Exact linear-time 1D squared Euclidean distance transform (Felzenszwalb & Huttenlocher).
func edt1d(_ f: [Float], n: Int, d: inout [Float], v: inout [Int], z: inout [Float]) {
    var k = 0
    v[0] = 0
    z[0] = -.infinity
    z[1] = .infinity
    for q in 1..<n {
        let fq = f[q]
        var s: Float = 0
        while true {
            let vk = v[k]
            let num = (fq + Float(q * q)) - (f[vk] + Float(vk * vk))
            s = num / Float(2 * (q - vk))
            if s <= z[k] {
                k -= 1
            } else {
                break
            }
        }
        k += 1
        v[k] = q
        z[k] = s
        z[k + 1] = .infinity
    }
    k = 0
    for q in 0..<n {
        while z[k + 1] < Float(q) {
            k += 1
        }
        let dx = Float(q - v[k])
        d[q] = dx * dx + f[v[k]]
    }
}

func edt2d(mask: [Bool], w: Int, h: Int) -> [Float] {
    let inf: Float = 1e12
    var grid = [Float](repeating: inf, count: w * h)
    for i in 0..<(w * h) where mask[i] {
        grid[i] = 0
    }
    let maxDim = max(w, h)
    var f = [Float](repeating: 0, count: maxDim)
    var d = [Float](repeating: 0, count: maxDim)
    var v = [Int](repeating: 0, count: maxDim)
    var z = [Float](repeating: 0, count: maxDim + 1)

    for x in 0..<w {
        for y in 0..<h { f[y] = grid[y * w + x] }
        edt1d(f, n: h, d: &d, v: &v, z: &z)
        for y in 0..<h { grid[y * w + x] = d[y] }
    }
    for y in 0..<h {
        let row = y * w
        for x in 0..<w { f[x] = grid[row + x] }
        edt1d(f, n: w, d: &d, v: &v, z: &z)
        for x in 0..<w { grid[row + x] = sqrtf(d[x]) }
    }
    return grid
}

@inline(__always)
func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)
}

/// Removes any outer frame/border strokes connected to the image perimeter via 8-connected BFS,
/// strips interior note-line marks while keeping the folded "N" ribbon and tucked paperclip,
/// thickens the silhouette via exact 2D Euclidean distance transform (with smooth taper around
/// the tight inner paperclip slots), and returns the tightly cropped emblem preserving aspect ratio.
func extractCleanEmblem(from cgImage: CGImage) -> CGImage {
    let w = cgImage.width
    let h = cgImage.height
    let count = w * h
    let bytesPerRow = w * 4
    var pixels = [UInt8](repeating: 255, count: h * bytesPerRow)

    guard let space = CGColorSpace(name: CGColorSpace.sRGB) ?? Optional(CGColorSpaceCreateDeviceRGB()),
          let ctx = CGContext(
              data: &pixels,
              width: w,
              height: h,
              bitsPerComponent: 8,
              bytesPerRow: bytesPerRow,
              space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        return cgImage
    }
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

    var luma = [UInt8](repeating: 255, count: count)
    for i in 0..<count {
        let o = i * 4
        let r = Int(pixels[o]) * 299
        let g = Int(pixels[o + 1]) * 587
        let b = Int(pixels[o + 2]) * 114
        luma[i] = UInt8((r + g + b) / 1000)
    }

    // 1. Identify and erase every dark pixel component touching the outer image boundary
    //    (strips the external rounded black border ring completely without touching the isolated glyph).
    let darkThreshold: UInt8 = 238
    var isBorderMask = [Bool](repeating: false, count: count)
    var queue = [Int]()
    queue.reserveCapacity((w + h) * 4)

    func seedIfDark(_ x: Int, _ y: Int) {
        let idx = y * w + x
        if !isBorderMask[idx] && luma[idx] < darkThreshold {
            isBorderMask[idx] = true
            queue.append(idx)
        }
    }

    for x in 0..<w {
        seedIfDark(x, 0)
        seedIfDark(x, h - 1)
    }
    for y in 0..<h {
        seedIfDark(0, y)
        seedIfDark(w - 1, y)
    }

    var head = 0
    while head < queue.count {
        let cur = queue[head]
        head += 1
        let cx = cur % w
        let cy = cur / w
        let yMin = max(0, cy - 1)
        let yMax = min(h - 1, cy + 1)
        let xMin = max(0, cx - 1)
        let xMax = min(w - 1, cx + 1)
        for ny in yMin...yMax {
            let row = ny * w
            for nx in xMin...xMax {
                let nIdx = row + nx
                if !isBorderMask[nIdx] && luma[nIdx] < darkThreshold {
                    isBorderMask[nIdx] = true
                    queue.append(nIdx)
                }
            }
        }
    }

    // Dilate removed border mask slightly (4 px) to eliminate faint anti-aliased JPEG fringes.
    let dilateRadius = 4
    for idx in queue {
        let cx = idx % w
        let cy = idx / w
        let yMin = max(0, cy - dilateRadius)
        let yMax = min(h - 1, cy + dilateRadius)
        let xMin = max(0, cx - dilateRadius)
        let xMax = min(w - 1, cx + dilateRadius)
        for ny in yMin...yMax {
            let row = ny * w
            for nx in xMin...xMax {
                luma[row + nx] = 255
            }
        }
    }

    // 2. Partition remaining dark ink into connected components (main ribbon+paperclip, heading bars, body lines).
    let inkThreshold: UInt8 = 145
    var compId = [Int](repeating: -1, count: count)
    var compSizes = [Int]()
    for i in 0..<count where compId[i] == -1 && luma[i] < inkThreshold {
        let cid = compSizes.count
        var bfs = [i]
        compId[i] = cid
        var bh = 0
        while bh < bfs.count {
            let cur = bfs[bh]
            bh += 1
            let cx = cur % w
            let cy = cur / w
            let yMin = max(0, cy - 1)
            let yMax = min(h - 1, cy + 1)
            let xMin = max(0, cx - 1)
            let xMax = min(w - 1, cx + 1)
            for ny in yMin...yMax {
                let row = ny * w
                for nx in xMin...xMax {
                    let ni = row + nx
                    if compId[ni] == -1 && luma[ni] < inkThreshold {
                        compId[ni] = cid
                        bfs.append(ni)
                    }
                }
            }
        }
        compSizes.append(bfs.count)
    }

    guard let mainCid = compSizes.enumerated().max(by: { $0.element < $1.element })?.offset else {
        return cgImage
    }

    // Keep only the main folded-ribbon + paperclip component (dropping all isolated inner note bars),
    // and trim the single right-ribbon bottom bar flush along the straight diagonal shadow edge.
    let sx = Double(w) / 1759.0
    let sy = Double(h) / 2314.0
    var rawMinX = w
    var rawMaxX = 0
    var rawMinY = h
    var rawMaxY = 0
    var mainMask = [Bool](repeating: false, count: count)

    for y in 0..<h {
        let ny = Double(y) / sy
        let checkStub = ny >= 1154.0 && ny <= 1196.0
        let diagRightX = 1196.0 + (ny - 1120.0) * (68.0 / 120.0)
        let row = y * w
        for x in 0..<w {
            let i = row + x
            guard compId[i] == mainCid else { continue }
            if checkStub {
                let nx = Double(x) / sx
                if nx > diagRightX && nx < 1450.0 { continue }
            }
            mainMask[i] = true
            if x < rawMinX { rawMinX = x }
            if x > rawMaxX { rawMaxX = x }
            if y < rawMinY { rawMinY = y }
            if y > rawMaxY { rawMaxY = y }
        }
    }

    let rawW = max(1, Float(rawMaxX - rawMinX + 1))
    let rawH = max(1, Float(rawMaxY - rawMinY + 1))
    let unit = rawH / 1537.0 // scales smoothly if AppIconSource resolution changes

    // 3. Apply exact Euclidean SDF bolding (noline-v3 weight) matched to macOS monochrome Dock icons.
    let distMain = edt2d(mask: mainMask, w: w, h: h)

    let frameRadius: Float = 26.0 * unit
    let clipRadius: Float = 7.5 * unit
    let feather: Float = 68.0 * unit
    let aaWidth: Float = 1.6 * unit

    // Normalized box covering the tucked paperclip prongs so their narrow inner slots stay cleanly open
    // while tapering smoothly (|grad r| < 0.4) into the full-weight vertical walls and top V-flaps.
    let clipMinX = Float(rawMinX) + rawW * 0.766
    let clipMaxX = Float(rawMinX) + rawW * 0.910
    let clipMinY = Float(rawMinY) - rawH * 0.020
    let clipMaxY = Float(rawMinY) + rawH * 0.345

    var minX = w
    var maxX = 0
    var minY = h
    var maxY = 0
    for y in 0..<h {
        let fy = Float(y)
        let dyClip = max(clipMinY - fy, max(0, fy - clipMaxY))
        let row = y * w
        for x in 0..<w {
            let fx = Float(x)
            let dxClip = max(clipMinX - fx, max(0, fx - clipMaxX))
            let dClipBox = hypotf(dxClip, dyClip)
            let rMain = clipRadius + (frameRadius - clipRadius) * smoothstep(0, feather, dClipBox)

            let i = row + x
            let sd: Float = mainMask[i] ? -aaWidth : (distMain[i] - rMain)
            let t = max(0, min(1, (sd + aaWidth * 0.5) / aaWidth))
            let cleaned = UInt8((t * 255.0).rounded())
            let o = i * 4
            pixels[o] = cleaned
            pixels[o + 1] = cleaned
            pixels[o + 2] = cleaned
            pixels[o + 3] = 255

            if cleaned < 225 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
    }

    guard let cleanedFull = ctx.makeImage(), maxX > minX, maxY > minY else {
        return cgImage
    }

    let pad = 6
    let cropX = max(0, minX - pad)
    let cropY = max(0, minY - pad)
    let cropW = min(w - cropX, (maxX - minX + 1) + pad * 2)
    let cropH = min(h - cropY, (maxY - minY + 1) + pad * 2)
    let rect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
    fputs("Extracted bold inner emblem rect: \(Int(rect.origin.x)),\(Int(rect.origin.y)) \(Int(rect.width))x\(Int(rect.height)) (erased \(queue.count) outer-border pixels)\n", stderr)
    return cleanedFull.cropping(to: rect) ?? cleanedFull
}

// MARK: - Icon Renderer (1024x1024 Design Space)

func renderIcon(pixelSize: Int, emblem: CGImage) -> Data? {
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
    ctx.scaleBy(x: scale, y: scale)

    // Full-bleed opaque 1024x1024 pure white paper canvas so macOS applies its native
    // squircle mask, bevel, and shadow cleanly with zero dark outer frame or legacy wrapper plate.
    ctx.setFillColor(rgba(0xFFFFFF))
    ctx.fill(CGRect(x: 0, y: 0, width: designSize, height: designSize))

    // Aspect-fit the borderless folded-paper "N" emblem with balanced optical margins.
    let ew = CGFloat(emblem.width)
    let eh = CGFloat(emblem.height)
    let maxExtent: CGFloat = 764.0
    let fitScale = maxExtent / max(ew, eh)
    let drawW = ew * fitScale
    let drawH = eh * fitScale
    let drawRect = CGRect(
        x: (designSize - drawW) * 0.5,
        y: (designSize - drawH) * 0.5,
        width: drawW,
        height: drawH
    )
    ctx.draw(emblem, in: drawRect)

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

let emblemCG = extractCleanEmblem(from: sourceCG)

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
    guard let pngData = renderIcon(pixelSize: spec.pixels, emblem: emblemCG) else {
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
