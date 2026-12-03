import AppKit
import CoreGraphics
import Foundation

func renderIconPNG(pixelSize: Int, to url: URL) throws {
    let size = CGFloat(pixelSize)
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
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    cg.clear(CGRect(x: 0, y: 0, width: size, height: size))
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    // Standard macOS Dock icon outer padding (~9.5% inset)
    let pad = size * 0.095
    let cardRect = CGRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
    let cornerRadius = cardRect.width * 0.2237
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -size * 0.025),
        blur: size * 0.055,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.55).cgColor
    )
    NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.11, alpha: 1.0).setFill()
    cg.addPath(cardPath)
    cg.fillPath()
    cg.restoreGState()

    // Clip to rounded square
    cg.saveGState()
    cg.addPath(cardPath)
    cg.clip()

    // Obsidian Dark gradient background
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.11, green: 0.145, blue: 0.215, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.045, green: 0.058, blue: 0.095, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.midX, y: cardRect.minY),
            options: []
        )
    }

    // Subtle radial cyan-indigo telemetry glow behind center waveform
    let glowColors = [
        NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.22).cgColor,
        NSColor(calibratedRed: 0.50, green: 0.55, blue: 0.97, alpha: 0.08).cgColor,
        NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.10, alpha: 0.0).cgColor
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.45, 1.0]) {
        cg.drawRadialGradient(
            glowGrad,
            startCenter: CGPoint(x: cardRect.midX, y: cardRect.midY),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.midX, y: cardRect.midY),
            endRadius: cardRect.width * 0.52,
            options: []
        )
    }

    // Ultra-subtle dark telemetry horizontal baseline grid
    if pixelSize >= 64 {
        cg.setLineWidth(max(1.0, size * 0.0022))
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.045).cgColor)
        for step in stride(from: 0.25, through: 0.75, by: 0.25) {
            let y = cardRect.minY + cardRect.height * CGFloat(step)
            cg.move(to: CGPoint(x: cardRect.minX, y: y))
            cg.addLine(to: CGPoint(x: cardRect.maxX, y: y))
            cg.strokePath()
        }
    }

    // Sleek Pulse / Heartbeat ECG Waveform
    let midY = cardRect.midY - cardRect.height * 0.02
    let w = cardRect.width
    let h = cardRect.height

    func pt(_ rx: CGFloat, _ ry: CGFloat) -> CGPoint {
        CGPoint(x: cardRect.minX + w * rx, y: midY + h * ry)
    }

    let wavePath = CGMutablePath()
    wavePath.move(to: pt(0.11, 0.0))
    wavePath.addLine(to: pt(0.28, 0.0))
    wavePath.addLine(to: pt(0.34, -0.09))
    wavePath.addLine(to: pt(0.42, 0.28))
    wavePath.addLine(to: pt(0.51, -0.24))
    wavePath.addLine(to: pt(0.59, 0.16))
    wavePath.addLine(to: pt(0.66, -0.05))
    wavePath.addLine(to: pt(0.72, 0.0))
    wavePath.addLine(to: pt(0.89, 0.0))

    // Ambient outer glow stroke
    cg.saveGState()
    cg.setShadow(
        offset: .zero,
        blur: size * 0.04,
        color: NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.85).cgColor
    )
    cg.addPath(wavePath)
    cg.setLineWidth(max(1.6, size * 0.056))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.setStrokeColor(NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.45).cgColor)
    cg.strokePath()
    cg.restoreGState()

    // Crisp gradient-stroked primary pulse waveform
    cg.saveGState()
    cg.addPath(wavePath)
    cg.setLineWidth(max(1.4, size * 0.044))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.replacePathWithStrokedPath()
    cg.clip()

    let pulseColors = [
        NSColor(calibratedRed: 0.20, green: 0.83, blue: 0.60, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.56, green: 0.58, blue: 0.99, alpha: 1.0).cgColor
    ] as CFArray
    if let pulseGrad = CGGradient(colorsSpace: colorSpace, colors: pulseColors, locations: [0.0, 0.5, 1.0]) {
        cg.drawLinearGradient(
            pulseGrad,
            start: CGPoint(x: cardRect.minX + w * 0.11, y: midY),
            end: CGPoint(x: cardRect.minX + w * 0.89, y: midY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    cg.restoreGState()

    // Subtle crisp inner glass rim
    cg.addPath(cardPath)
    cg.setLineWidth(max(1.0, size * 0.008))
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    cg.strokePath()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: args[1])
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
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

for (filename, px) in specs {
    try renderIconPNG(pixelSize: px, to: iconsetURL.appendingPathComponent(filename))
}
print("Generated iconset at \(iconsetURL.path)")
