import AppKit
import Foundation

guard CommandLine.arguments.count >= 4 else {
    fputs("Usage: swift make_icns.swift <source.png> <output.icns> <preview_512.png>\n", stderr)
    exit(1)
}

let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
let outputICNS = URL(fileURLWithPath: CommandLine.arguments[2])
let previewPNG = URL(fileURLWithPath: CommandLine.arguments[3])

guard let sourceImage = NSImage(contentsOf: sourceURL),
      let sourceCG = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Error: could not load source image at \(sourceURL.path)\n", stderr)
    exit(1)
}

// Center-crop source to a square
let srcW = sourceCG.width
let srcH = sourceCG.height
let side = min(srcW, srcH)
let cropRect = CGRect(
    x: (srcW - side) / 2,
    y: (srcH - side) / 2,
    width: side,
    height: side
)
guard let croppedCG = sourceCG.cropping(to: cropRect) else {
    fputs("Error: failed to center-crop source image\n", stderr)
    exit(1)
}

func renderMasterIcon(size: Int) -> NSBitmapImageRep? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Apple macOS icon grid: 824x824 body inside 1024x1024 canvas (~100px padding)
    let scale = s / 1024.0
    let bodyRect = CGRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
    let cornerRadius = 186 * scale
    let bodyPath = CGPath(
        roundedRect: bodyRect,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // Subtle macOS Dock drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14 * scale),
        blur: 28 * scale,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34)
    )
    ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1.0))
    ctx.addPath(bodyPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle and draw full-bleed artwork
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    ctx.draw(croppedCG, in: bodyRect)

    // Subtle top sheen highlight for Apple tactile depth
    let sheenColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.10),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 0.35]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: bodyRect.midX, y: bodyRect.maxY),
            end: CGPoint(x: bodyRect.midX, y: bodyRect.midY),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle 1.5px inner rim highlight
    ctx.saveGState()
    let rimInset = 0.75 * scale
    let rimRect = bodyRect.insetBy(dx: rimInset, dy: rimInset)
    let rimPath = CGPath(
        roundedRect: rimRect,
        cornerWidth: max(0, cornerRadius - rimInset),
        cornerHeight: max(0, cornerRadius - rimInset),
        transform: nil
    )
    ctx.addPath(rimPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(1.5 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    guard let outCG = ctx.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: outCG)
}

func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make_icns", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url, options: .atomic)
}

let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("KeyBoxIcon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let specs: [(name: String, px: Int)] = [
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
    guard let rep = renderMasterIcon(size: spec.px) else {
        fputs("Error: failed rendering \(spec.name)\n", stderr)
        exit(1)
    }
    try savePNG(rep, to: iconsetDir.appendingPathComponent(spec.name))
    if spec.px == 512 && spec.name == "icon_512x512.png" {
        try FileManager.default.createDirectory(
            at: previewPNG.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try savePNG(rep, to: previewPNG)
    }
}

try FileManager.default.createDirectory(
    at: outputICNS.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
if FileManager.default.fileExists(atPath: outputICNS.path) {
    try FileManager.default.removeItem(at: outputICNS)
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
    fputs("Error: iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}

print("Generated \(outputICNS.path) and \(previewPNG.path)")
