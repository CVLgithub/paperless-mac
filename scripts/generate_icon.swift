#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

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
    let s = CGFloat(spec.px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: spec.px,
        pixelsHigh: spec.px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        continue
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = s * 0.08
    let tile = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: s * 0.22, yRadius: s * 0.22)

    let grad = NSGradient(
        starting: NSColor(srgbRed: 0.06, green: 0.49, blue: 0.94, alpha: 1.0),
        ending: NSColor(srgbRed: 0.02, green: 0.36, blue: 0.80, alpha: 1.0)
    )
    grad?.draw(in: tilePath, angle: -90)

    // Crisp white paper document glyph
    NSColor.white.setStroke()
    let lw = max(1.5, s * 0.055)
    let docPath = NSBezierPath()
    let x0 = s * 0.31, x1 = s * 0.69, y0 = s * 0.23, y1 = s * 0.77, fold = s * 0.14
    docPath.move(to: NSPoint(x: x0, y: y0))
    docPath.line(to: NSPoint(x: x1, y: y0))
    docPath.line(to: NSPoint(x: x1, y: y1 - fold))
    docPath.line(to: NSPoint(x: x1 - fold, y: y1))
    docPath.line(to: NSPoint(x: x0, y: y1))
    docPath.close()
    docPath.lineWidth = lw
    docPath.lineJoinStyle = .round
    docPath.stroke()

    let lines = NSBezierPath()
    lines.move(to: NSPoint(x: s * 0.40, y: s * 0.54))
    lines.line(to: NSPoint(x: s * 0.60, y: s * 0.54))
    lines.move(to: NSPoint(x: s * 0.40, y: s * 0.40))
    lines.line(to: NSPoint(x: s * 0.56, y: s * 0.40))
    lines.lineWidth = max(1.2, s * 0.045)
    lines.lineCapStyle = .round
    lines.stroke()

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: iconsetURL.appendingPathComponent(spec.name), options: .atomic)
    }
}
