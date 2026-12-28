#!/usr/bin/env swift
import AppKit
import Foundation
import ImageIO

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/BrandAssets", isDirectory: true)
let fileManager = FileManager.default
let iconset = output.appendingPathComponent("bist.iconset", isDirectory: true)
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)

let asset = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Assets/bist-mark.svg")
let ribbon = NSImage(contentsOf: asset)!
ribbon.cacheMode = .never

func markImage(pixels: Int, background: CGColor? = nil, tile: Bool = false) throws -> CGImage {
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw NSError(domain: "bist.icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not allocate icon renderer."])
    }
    let side = CGFloat(pixels)
    var bounds = CGRect(x: 0, y: 0, width: side, height: side)
    if let background {
        context.setFillColor(background)
        context.fill(bounds)
    }
    if tile {
        let inset = (side * 100 / 1024).rounded()
        let frame = bounds.insetBy(dx: inset, dy: inset)
        let radius = frame.width * 0.225
        let outline = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -side * 0.012), blur: side * 0.024,
                          color: CGColor(gray: 0, alpha: 0.27))
        context.addPath(outline)
        context.fillPath()
        context.restoreGState()
        context.addPath(outline)
        context.clip()
        let graphite = CGGradient(colorsSpace: colorSpace, colors: [
            CGColor(srgbRed: 48 / 255, green: 49 / 255, blue: 53 / 255, alpha: 1),
            CGColor(srgbRed: 16 / 255, green: 17 / 255, blue: 20 / 255, alpha: 1)
        ] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(graphite, start: CGPoint(x: frame.midX, y: frame.maxY),
                                   end: CGPoint(x: frame.midX, y: frame.minY), options: [])
        context.addPath(outline)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.11))
        context.setLineWidth(side / 220)
        context.strokePath()
        let margin = frame.width * (pixels <= 32 ? 0.065 : 0.11)
        bounds = frame.insetBy(dx: margin, dy: margin)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    ribbon.draw(in: bounds)
    NSGraphicsContext.restoreGraphicsState()
    guard let image = context.makeImage() else {
        throw NSError(domain: "bist.icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not finish icon renderer."])
    }
    return image
}

func save(_ image: CGImage, to url: URL) throws {
    guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw NSError(domain: "bist.icon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not encode icon PNG."])
    }
    try data.write(to: url, options: .atomic)
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        try save(markImage(pixels: points * scale, tile: true), to: iconset.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}

for pixels in [16, 24, 25, 48, 50] {
    for state in ["rest", "hover", "expanded"] {
        try save(markImage(pixels: pixels),
                 to: output.appendingPathComponent("mark-\(pixels)-\(state).png"))
    }
    for (name, gray): (String, CGFloat) in [("light", 0.96), ("dark", 0.10)] {
        for state in ["rest", "hover", "expanded"] {
            try save(markImage(pixels: pixels, background: CGColor(gray: gray, alpha: 1)),
                     to: output.appendingPathComponent("mark-\(pixels)-\(name)-\(state).png"))
        }
    }
}

let sheetWidth = 648
let sheetHeight = 360
let sheetSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let sheet = CGContext(data: nil, width: sheetWidth, height: sheetHeight, bitsPerComponent: 8,
                      bytesPerRow: 0, space: sheetSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.setFillColor(CGColor(gray: 0.96, alpha: 1))
sheet.fill(CGRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight))
sheet.interpolationQuality = .none
for (row, gray): (Int, CGFloat) in [(0, 0.96), (1, 0.10)] {
    let rowY = CGFloat((1 - row) * 180)
    sheet.setFillColor(CGColor(gray: gray, alpha: 1))
    sheet.fill(CGRect(x: 0, y: rowY, width: CGFloat(sheetWidth), height: 180))
    for (column, pixels) in [16, 24, 48].enumerated() {
        let x = CGFloat(column * 216)
        for stateIndex in 0..<3 {
            let image = try markImage(pixels: pixels)
            let center = x + CGFloat(stateIndex * 68) + 40
            sheet.draw(image, in: CGRect(x: center - CGFloat(pixels) / 2, y: rowY + 120,
                                        width: CGFloat(pixels), height: CGFloat(pixels)))
            sheet.draw(image, in: CGRect(x: center - 28, y: rowY + 34, width: 56, height: 56))
        }
    }
}
try save(sheet.makeImage()!, to: output.appendingPathComponent("mark-size-qa.png"))

let iconURL = output.appendingPathComponent("bist.icns")
guard let destination = CGImageDestinationCreateWithURL(iconURL as CFURL, "com.apple.icns" as CFString, 10, nil) else {
    throw NSError(domain: "bist.icon", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not create native ICNS destination."])
}
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        CGImageDestinationAddImage(destination, try markImage(pixels: points * scale, tile: true),
                                  [kCGImagePropertyDPIWidth: 72 * scale,
                                   kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
    }
}
guard CGImageDestinationFinalize(destination),
      let verified = CGImageSourceCreateWithURL(iconURL as CFURL, nil),
      CGImageSourceGetCount(verified) == 10 else {
    throw NSError(domain: "bist.icon", code: 5, userInfo: [NSLocalizedDescriptionKey: "Native ICNS export did not verify."])
}
print("Created \(iconURL.path) with 10 verified representations")
print("Small-size light/dark previews: \(output.appendingPathComponent("mark-size-qa.png").path)")
