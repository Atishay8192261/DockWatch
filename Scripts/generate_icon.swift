#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

func renderPNG(size: Int) -> Data? {
    let fSize = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let cg = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let inset = fSize * 0.06
    let rect = CGRect(x: inset, y: inset, width: fSize - inset * 2, height: fSize - inset * 2)
    let radius = fSize * 0.22
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    cg.saveGState()
    cg.addPath(path)
    cg.clip()

    let colors = [
        CGColor(red: 0.07, green: 0.11, blue: 0.16, alpha: 1.0),
        CGColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) {
        cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: fSize), end: CGPoint(x: fSize, y: 0), options: [])
    }
    cg.restoreGState()

    // Crisp rim
    cg.addPath(path)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    cg.setLineWidth(max(1.2, fSize * 0.015))
    cg.strokePath()

    // Teal pulse waveform
    cg.setStrokeColor(CGColor(red: 0.18, green: 0.83, blue: 0.75, alpha: 1.0))
    cg.setLineWidth(max(2.0, fSize * 0.065))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)

    let wave = CGMutablePath()
    wave.move(to: CGPoint(x: fSize * 0.20, y: fSize * 0.50))
    wave.addLine(to: CGPoint(x: fSize * 0.34, y: fSize * 0.50))
    wave.addLine(to: CGPoint(x: fSize * 0.43, y: fSize * 0.70))
    wave.addLine(to: CGPoint(x: fSize * 0.54, y: fSize * 0.30))
    wave.addLine(to: CGPoint(x: fSize * 0.64, y: fSize * 0.56))
    wave.addLine(to: CGPoint(x: fSize * 0.71, y: fSize * 0.50))
    wave.addLine(to: CGPoint(x: fSize * 0.80, y: fSize * 0.50))
    cg.addPath(wave)
    cg.strokePath()

    // Amber status dot
    let dotSize = fSize * 0.11
    let dotRect = CGRect(x: fSize * 0.72, y: fSize * 0.72, width: dotSize, height: dotSize)
    cg.setFillColor(CGColor(red: 0.98, green: 0.58, blue: 0.20, alpha: 1.0))
    cg.fillEllipse(in: dotRect)

    guard let img = cg.makeImage() else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return data as Data
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

// Apple ICNS PNG icon chunks: 16, 32, 64, 128, 256, 512, 1024
let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
]

var body = Data()
for (tag, px) in chunks {
    guard let png = renderPNG(size: px) else {
        fputs("Failed to render \(tag)\n", stderr)
        exit(1)
    }
    body.append(tag.data(using: .ascii)!)
    appendUInt32BE(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data()
icns.append("icns".data(using: .ascii)!)
appendUInt32BE(&icns, UInt32(8 + body.count))
icns.append(body)

try icns.write(to: outputURL)
