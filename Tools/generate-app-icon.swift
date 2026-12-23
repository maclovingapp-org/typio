#!/usr/bin/env swift
// Draws Typio's app icon: a yellow keycap with a pixel lightning bolt.
//
//   swift Tools/generate-app-icon.swift [output.png]
//
// Writes the 1024 px artwork inside AppIcon.icon. macOS cuts the rounded outline and
// makes every smaller size from it, so the key's sides run to the edge of the canvas.
// Each pixel is shaded from its distance to the key's top face, lit from the upper right.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Typio/Resources/AppIcon.icon/Assets/typio.png"

let size = 1024
typealias Vec = SIMD2<Double>
typealias RGB = SIMD3<Double>

// MARK: - Shape

let center = Vec(512, 512)
/// The raised top face.
let faceHalf = 384.0, faceRadius = 136.0
/// The outline macOS cuts, for the rim light only.
let capHalf = 512.0, capRadius = 232.0

/// Distance to a rounded square and the direction pointing away from it.
func roundedSquare(_ point: Vec, half: Double, radius: Double) -> (distance: Double, normal: Vec) {
    let p = point - center
    let sign = Vec(p.x < 0 ? -1 : 1, p.y < 0 ? -1 : 1)
    let q = Vec(abs(p.x), abs(p.y)) - Vec(repeating: half - radius)
    if q.x > 0, q.y > 0 {
        let length = (q.x * q.x + q.y * q.y).squareRoot()
        return (length - radius, q / max(length, 0.001) * sign)
    }
    return q.x > q.y ? (q.x - radius, Vec(sign.x, 0)) : (q.y - radius, Vec(0, sign.y))
}

// MARK: - Glyph

let bolt = [
    "....####",
    "...####.",
    "..####..",
    "..###...",
    ".#######",
    "#######.",
    "...###..",
    "..###...",
    "..##....",
    ".##.....",
    ".#......",
].map(Array.init)
let cell = 46.0
let boltOrigin = Vec(512 - cell * 4, 512 - cell * 5.5)

/// How much of the pixel at `point` the bolt covers.
func boltCoverage(_ point: Vec) -> Double {
    var hits = 0.0
    for dx in [-0.25, 0.25] {
        for dy in [-0.25, 0.25] {
            let g = (point + Vec(dx, dy) - boltOrigin) / cell
            let column = Int(g.x.rounded(.down)), row = Int(g.y.rounded(.down))
            if bolt.indices.contains(row), bolt[row].indices.contains(column), bolt[row][column] == "#" { hits += 0.25 }
        }
    }
    return hits
}

// MARK: - Color

func rgb(_ hex: Int) -> RGB { RGB(Double(hex >> 16 & 255), Double(hex >> 8 & 255), Double(hex & 255)) / 255 }
/// From deep shade to full light. Shadows turn amber, never gray, so the key stays yellow.
let ramp: [(Double, RGB)] = [
    (0.00, rgb(0x8A4F00)), (0.20, rgb(0xC47C02)), (0.40, rgb(0xF0AE12)),
    (0.60, rgb(0xFFD046)), (0.80, rgb(0xFFE07A)), (1.00, rgb(0xFFF7D6)),
]
func shade(_ value: Double) -> RGB {
    let v = min(max(value, 0), 1)
    let i = min(ramp.lastIndex { $0.0 <= v } ?? 0, ramp.count - 2)
    let t = (v - ramp[i].0) / (ramp[i + 1].0 - ramp[i].0)
    return ramp[i].1 + (ramp[i + 1].1 - ramp[i].1) * t
}
let ink = rgb(0x2A1B04)

func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}
func bump(_ x: Double, at c: Double, width: Double) -> Double { exp(-((x - c) / width) * ((x - c) / width)) }
func dot(_ a: Vec, _ b: Vec) -> Double { a.x * b.x + a.y * b.y }

// MARK: - Shading

let light = Vec(0.5, -0.866)

func color(at point: Vec) -> RGB {
    let face = roundedSquare(point, half: faceHalf, radius: faceRadius)
    let cap = roundedSquare(point, half: capHalf, radius: capRadius)
    let uv = (point - center) / 512

    // Sides: each one takes light by the way it faces, with a soft gloss on the lower right corner.
    var side = 0.44 + 0.25 * dot(face.normal, light)
    side += 0.22 * max(0, dot(face.normal, Vec(0.8, 0.6))) * smooth(-0.1, 0.9, uv.y) * smooth(0.2, 1, uv.x)
    side -= 0.16 * pow(max(0, dot(face.normal, Vec(-0.707, -0.707))), 6)
    side += 0.05 * smooth(0, 120, face.distance)
    side += 0.16 * bump(cap.distance, at: -6, width: 9) * max(0, dot(cap.normal, light))
    side -= 0.10 * smooth(-34, 0, cap.distance) * max(0, -dot(cap.normal, light))
    // The face shades the sides right next to it.
    side -= 0.30 * exp(-max(face.distance, 0) / 13)

    // Top face: nearly flat and slightly dished.
    var top = 0.60 + 0.035 * dot(uv, light) - 0.05 * uv.y
    top += 0.28 * bump(face.distance, at: -9, width: 7) * max(0, dot(face.normal, light))
    top -= 0.14 * smooth(-30, 0, face.distance) * max(0, -dot(face.normal, light))

    let onFace = 1 - smooth(-1, 1, face.distance)
    var result = shade(side + (top - side) * onFace)
    result += (ink - result) * boltCoverage(point)
    return result
}

// MARK: - Output

var pixels = [UInt8](repeating: 255, count: size * size * 4)
var noise = FixedNoise()
for y in 0..<size {
    for x in 0..<size {
        let c = color(at: Vec(Double(x) + 0.5, Double(y) + 0.5))
        for channel in 0..<3 {
            // Under one level of fixed noise keeps the soft gradients from banding.
            let value = c[channel] * 255 + noise.next()
            pixels[(y * size + x) * 4 + channel] = UInt8(min(max(value, 0), 255))
        }
    }
}

/// Repeatable noise, so running the script twice gives the same file.
struct FixedNoise {
    var state: UInt64 = 0x5459_5049_4F
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return Double(state >> 40) / Double(1 << 24)
    }
}

let image = CGImage(
    width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
    provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent
)!
let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: output) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Couldn't write \(output)") }
print("Wrote \(output)")
