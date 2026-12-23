#!/usr/bin/env swift
// Renders Typio's menu bar icons into the asset catalog.
//
//   swift Tools/generate-menu-bar-icon.swift
//
// The glyph is the app icon reduced to one color: a key with a pixel bolt. It's a
// template image, so macOS tints it for light, dark and highlighted menu bars. The
// paused variant draws the whole key faintly: still recognizable, visibly idle.
// Everything sits on whole pixels of the 2x image, so the bolt stays crisp on Retina.

import AppKit

let catalog = URL(fileURLWithPath: "Typio/Resources/Assets.xcassets")

/// The canvas, in 2x pixels: 18 pt square.
let canvas: CGFloat = 36
let key = CGRect(x: 2, y: 2, width: 32, height: 32)
let keyRadius: CGFloat = 8
let outline: CGFloat = 3
/// One square of the bolt.
let cell: CGFloat = 2

/// Top row first.
let bolt = [
    "....###",
    "...###.",
    "..###..",
    ".######",
    "######.",
    "..###..",
    ".###...",
    ".##....",
    ".#.....",
].map(Array.init)

func render(scale: CGFloat, alpha: CGFloat) -> Data {
    let pixels = Int(canvas * scale / 2)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    let graphics = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = graphics
    let context = graphics.cgContext
    context.scaleBy(x: scale / 2, y: scale / 2)

    let color = NSColor.black.withAlphaComponent(alpha).cgColor
    let inset = outline / 2
    context.setStrokeColor(color)
    context.setLineWidth(outline)
    context.addPath(CGPath(
        roundedRect: key.insetBy(dx: inset, dy: inset),
        cornerWidth: keyRadius - inset, cornerHeight: keyRadius - inset, transform: nil
    ))
    context.strokePath()

    let origin = CGPoint(
        x: key.midX - cell * CGFloat(bolt[0].count) / 2,
        y: key.midY - cell * CGFloat(bolt.count) / 2
    )
    context.setFillColor(color)
    for (row, line) in bolt.enumerated() {
        for (column, mark) in line.enumerated() where mark == "#" {
            context.fill(CGRect(x: origin.x + CGFloat(column) * cell, y: origin.y + CGFloat(bolt.count - 1 - row) * cell, width: cell, height: cell))
        }
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func writeImageSet(named name: String, alpha: CGFloat) throws {
    let folder = catalog.appending(path: "\(name).imageset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for scale in [1, 2] {
        try render(scale: CGFloat(scale), alpha: alpha)
            .write(to: folder.appending(path: "\(name)@\(scale)x.png"))
    }
    let contents = """
    {
      "images" : [
        { "filename" : "\(name)@1x.png", "idiom" : "mac", "scale" : "1x" },
        { "filename" : "\(name)@2x.png", "idiom" : "mac", "scale" : "2x" }
      ],
      "info" : { "author" : "xcode", "version" : 1 },
      "properties" : { "template-rendering-intent" : "template" }
    }
    """
    try contents.write(to: folder.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
}

try writeImageSet(named: "MenuBarIcon", alpha: 1)
try writeImageSet(named: "MenuBarIconPaused", alpha: 0.4)
print("Wrote menu bar icons")
