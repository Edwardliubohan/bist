#!/usr/bin/env swift
import AppKit
import ImageIO

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fatalError("Usage: swift iOS/make-icon.swift Assets/bist-mark.svg AppIcon.png") }
let source = URL(fileURLWithPath: arguments[1])
let destination = URL(fileURLWithPath: arguments[2])
guard source.pathExtension == "svg", let mark = NSImage(contentsOf: source),
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
                              bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
    fatalError("Could not open the existing bist mark")
}
let graphite = CGGradient(colorsSpace: space, colors: [
    CGColor(srgbRed: 48 / 255, green: 49 / 255, blue: 53 / 255, alpha: 1),
    CGColor(srgbRed: 16 / 255, green: 17 / 255, blue: 20 / 255, alpha: 1)
] as CFArray, locations: [0, 1])!
context.drawLinearGradient(graphite, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
mark.draw(in: CGRect(x: 112, y: 112, width: 800, height: 800))
NSGraphicsContext.restoreGraphicsState()
guard let result = context.makeImage(),
      let output = CGImageDestinationCreateWithURL(destination as CFURL, "public.png" as CFString, 1, nil) else {
    fatalError("Could not encode the phone icon")
}
CGImageDestinationAddImage(output, result, nil)
precondition(CGImageDestinationFinalize(output), "Could not save the phone icon")
