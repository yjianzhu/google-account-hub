import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output_1024.png>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size: CGFloat = 1024

guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
guard let ctx = NSGraphicsContext.current?.cgContext else { exit(1) }

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// macOS icon padding (~100pt inset on 1024 canvas for authentic Apple Dock optical size)
let inset: CGFloat = 96
let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let cornerRadius: CGFloat = 190
let squircle = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Subtle drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: NSColor.black.withAlphaComponent(0.28).cgColor)
ctx.addPath(squircle)
ctx.setFillColor(NSColor(red: 0.14, green: 0.34, blue: 0.88, alpha: 1).cgColor)
ctx.fillPath()
ctx.restoreGState()

// Clip to squircle and paint rich blue-indigo gradient
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()

let colorSpace = CGColorSpaceCreateDeviceRGB()
let bgColors = [
    NSColor(red: 0.13, green: 0.44, blue: 0.96, alpha: 1).cgColor,
    NSColor(red: 0.25, green: 0.29, blue: 0.86, alpha: 1).cgColor,
    NSColor(red: 0.36, green: 0.20, blue: 0.78, alpha: 1).cgColor,
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )
}

// Soft top radial glow
let glowColors = [
    NSColor.white.withAlphaComponent(0.26).cgColor,
    NSColor.white.withAlphaComponent(0.0).cgColor,
] as CFArray
if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(
        radial,
        startCenter: CGPoint(x: size * 0.36, y: size * 0.78),
        startRadius: 10,
        endCenter: CGPoint(x: size * 0.36, y: size * 0.78),
        endRadius: 460,
        options: []
    )
}

// Subtle inner rim
ctx.addPath(squircle)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

let center = CGPoint(x: size / 2, y: size / 2)

// Outer frosted orbital ring
ctx.saveGState()
let ringRadius: CGFloat = 232
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.26).cgColor)
ctx.setLineWidth(14)
ctx.addArc(center: center, radius: ringRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()
ctx.restoreGState()

// Four orbital multi-account nodes (subtle Google palette accents)
let nodes: [(CGFloat, NSColor)] = [
    (.pi * 0.25, NSColor(red: 0.38, green: 0.72, blue: 1.0, alpha: 1)),
    (.pi * 0.75, NSColor(red: 0.98, green: 0.42, blue: 0.36, alpha: 1)),
    (.pi * 1.25, NSColor(red: 1.0, green: 0.80, blue: 0.24, alpha: 1)),
    (.pi * 1.75, NSColor(red: 0.28, green: 0.84, blue: 0.52, alpha: 1)),
]
for (angle, color) in nodes {
    let pt = CGPoint(x: center.x + cos(angle) * ringRadius, y: center.y + sin(angle) * ringRadius)
    let r: CGFloat = 46
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: NSColor.black.withAlphaComponent(0.25).cgColor)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
    ctx.restoreGState()

    let innerR: CGFloat = 31
    ctx.setFillColor(color.cgColor)
    ctx.fillEllipse(in: CGRect(x: pt.x - innerR, y: pt.y - innerR, width: innerR * 2, height: innerR * 2))
}

// Central hub badge (frosted white disc + crisp stylized "G" arc / shield)
ctx.saveGState()
let coreR: CGFloat = 132
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.24).cgColor)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillEllipse(in: CGRect(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2))
ctx.restoreGState()

// Draw bold geometric "G" in brand blue inside center hub
ctx.saveGState()
ctx.setStrokeColor(NSColor(red: 0.16, green: 0.39, blue: 0.92, alpha: 1).cgColor)
ctx.setLineWidth(30)
ctx.setLineCap(.round)
let gRadius: CGFloat = 68
ctx.addArc(center: center, radius: gRadius, startAngle: .pi * 0.22, endAngle: .pi * 1.94, clockwise: false)
ctx.strokePath()
ctx.move(to: CGPoint(x: center.x + 8, y: center.y))
ctx.addLine(to: CGPoint(x: center.x + gRadius + 2, y: center.y))
ctx.strokePath()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()

guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outputPath))
