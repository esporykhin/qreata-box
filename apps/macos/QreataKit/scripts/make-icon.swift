#!/usr/bin/env swift
// Generates Qreata.iconset/ (Apple iconset naming) from a CoreGraphics-drawn glyph:
// a full-bleed rounded rect filled with the brand gradient (#F43F5E -> #FB923C,
// top-left to bottom-right), a white ring, and a solid white circle (the record glyph).
//
// Usage: swift scripts/make-icon.swift OUT_DIR
// Produces OUT_DIR/Qreata.iconset/icon_*.png at every size `iconutil -c icns` expects.
// The caller (make-app.sh, or a one-off shell command) runs `iconutil -c icns` on the
// resulting iconset to produce Qreata.icns.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write("Usage: swift make-icon.swift OUT_DIR\n".data(using: .utf8)!)
    exit(1)
}

let outDir = URL(fileURLWithPath: arguments[1], isDirectory: true)
let iconsetDir = outDir.appendingPathComponent("Qreata.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

// Base canvas is 1024x1024; all other sizes are scaled renders of the same design so
// stroke widths and radii stay proportionally correct at every resolution.
let baseSize: CGFloat = 1024
let cornerRadius: CGFloat = 232
let ringRadius: CGFloat = 240
let ringStrokeWidth: CGFloat = 56
let glyphRadius: CGFloat = 120

func makeImage(size: Int) -> CGImage {
    let scale = CGFloat(size) / baseSize
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(data: nil, width: size, height: size,
                                   bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("Failed to create CGContext for size \(size)")
    }

    let bounds = CGRect(x: 0, y: 0, width: CGFloat(size), height: CGFloat(size))
    let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)

    // Full-bleed rounded rect, clipped, filled with the brand gradient. CoreGraphics'
    // origin is bottom-left, so "top-left -> bottom-right" in screen terms is
    // (minX, maxY) -> (maxX, minY) here.
    context.saveGState()
    let roundedRectPath = CGPath(roundedRect: bounds, cornerWidth: cornerRadius * scale,
                                  cornerHeight: cornerRadius * scale, transform: nil)
    context.addPath(roundedRectPath)
    context.clip()

    let colors = [
        CGColor(red: CGFloat(0xF4) / 255, green: CGFloat(0x3F) / 255, blue: CGFloat(0x5E) / 255, alpha: 1),
        CGColor(red: CGFloat(0xFB) / 255, green: CGFloat(0x92) / 255, blue: CGFloat(0x3F) / 255, alpha: 1)
    ] as CFArray
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) else {
        fatalError("Failed to create gradient")
    }
    context.drawLinearGradient(gradient,
                                start: CGPoint(x: bounds.minX, y: bounds.maxY),
                                end: CGPoint(x: bounds.maxX, y: bounds.minY),
                                options: [])
    context.restoreGState()

    // White ring: stroked circle, radius 240 at base scale, centered.
    context.saveGState()
    let ringRect = CGRect(x: center.x - ringRadius * scale, y: center.y - ringRadius * scale,
                           width: ringRadius * scale * 2, height: ringRadius * scale * 2)
    context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.setLineWidth(ringStrokeWidth * scale)
    context.strokeEllipse(in: ringRect)
    context.restoreGState()

    // Solid white filled circle — the record glyph.
    context.saveGState()
    let glyphRect = CGRect(x: center.x - glyphRadius * scale, y: center.y - glyphRadius * scale,
                            width: glyphRadius * scale * 2, height: glyphRadius * scale * 2)
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fillEllipse(in: glyphRect)
    context.restoreGState()

    guard let image = context.makeImage() else {
        fatalError("Failed to render image for size \(size)")
    }
    return image
}

func writePNG(_ image: CGImage, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Failed to create PNG destination at \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        fatalError("Failed to write PNG at \(url.path)")
    }
}

// Apple's iconset naming: each base size has a 1x and 2x file; the 2x pixel size of one
// entry equals the 1x pixel size of the next, so every render below is reused by name.
let entries: [(name: String, pixelSize: Int)] = [
    ("icon_16x16", 16),
    ("icon_16x16@2x", 32),
    ("icon_32x32", 32),
    ("icon_32x32@2x", 64),
    ("icon_128x128", 128),
    ("icon_128x128@2x", 256),
    ("icon_256x256", 256),
    ("icon_256x256@2x", 512),
    ("icon_512x512", 512),
    ("icon_512x512@2x", 1024)
]

var cache: [Int: CGImage] = [:]
for entry in entries {
    let image = cache[entry.pixelSize] ?? makeImage(size: entry.pixelSize)
    cache[entry.pixelSize] = image
    let fileURL = iconsetDir.appendingPathComponent("\(entry.name).png")
    writePNG(image, to: fileURL)
    print("wrote \(fileURL.path)")
}

print("Iconset ready at \(iconsetDir.path). Run: iconutil -c icns \(iconsetDir.path)")
