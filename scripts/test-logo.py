#!/usr/bin/env python3
import pathlib
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET


root = pathlib.Path(__file__).resolve().parents[1]
output = pathlib.Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else root / "build/BrandAssets"
cache = output.parent / "module-cache"
native = (root / "Sources/BistFace.swift").read_text()
namespace = {"svg": "http://www.w3.org/2000/svg"}
facets = [
    ("stem", "M 3 15.5 L 6 4 L 12.5 1 L 8.1 17.87 L 3.3 18 C 2.85 17.55 2.65 16.85 3 15.5 Z",
     "7 2 10 14", [("0", "FF8037"), ("0.55", "F74A16"), ("1", "B8240B")]),
    ("turn", "M 4.9 21.5 C 5.6 21.85 6.5 22 7.5 22 L 11.5 22 C 16.4 22 20 19.2 21.2 14.4 "
     "C 21.9 11.6 21.3 9.3 19.8 7.9 L 17.2 8.8 L 16 14 C 15.6 15.8 14.1 17 12 17 L 9.4 17 L 6.4 17 Z",
     "11 22 16 10", [("0", "FF5220"), ("0.6", "F43B15"), ("1", "BC200C")]),
    ("fold", "M 3 15.5 C 2.45 17.6 3.9 16.9 5.5 15.3 L 12.4 8.4 C 14.8 6 17.9 6.13 19.8 7.9 "
     "C 21.35 9.35 19.25 12.1 16 14 C 16.4 12.2 15.1 11.3 13.7 12.7 L 4.9 21.5 C 3 20.55 2.24 18.41 3 15.5 Z",
     "5 20 17 7", [("0", "FF6525"), ("1", "FF913E")]),
]

def native_outline(source, receiver):
    tokens = []
    commands = {"move": "M", "addLine": "L", "addCurve": "C"}
    source = re.sub(r",\s+control", ", control", source)
    for command, arguments in re.findall(rf"{receiver}\.(move|addLine|addCurve)\((.*)\)", source):
        points = re.findall(r"CGPoint\(x: ([-\d.]+), y: ([-\d.]+)\)", arguments)
        tokens.append(commands[command])
        for point in points[1:] + points[:1]:
            tokens.extend(point)
    return " ".join(tokens)


for filename in ["bist-mark.svg", "bist-mark-animated.svg"]:
    svg = ET.parse(root / "Assets" / filename).getroot()
    assert svg.attrib["viewBox"] == "0 0 24 24"
    assert svg.find("svg:title", namespace).text == "bist"
    assert svg.attrib["role"] == "img"
    tags = {"svg", "title", "desc", "defs", "linearGradient", "stop", "g", "path", "style", "mask"}
    assert all(element.tag.split("}")[-1] in tags for element in svg.iter())
    assert all(not key.endswith("href") for element in svg.iter() for key in element.attrib)
    paths = svg.findall(".//svg:g[@id='bist-ribbon']/svg:path", namespace)
    gradients = svg.findall("svg:defs/svg:linearGradient", namespace)
    animated = filename == "bist-mark-animated.svg"
    assert len(paths) == len(facets) and len(gradients) == (4 if animated else 3)
    assert len(svg.findall(".//svg:path", namespace)) == (7 if animated else 3)
    for path, gradient, (name, outline, endpoints, stops) in zip(paths, gradients, facets):
        attributes = {"d": outline, "fill": f"url(#{name})"}
        if animated:
            attributes["mask"] = f"url(#reveal-{name})"
        assert path.attrib == attributes, name
        section = native.split(f"if let mask = RibbonTrack.{name}.visiblePath")[1].split("context.restoreGState()")[0]
        assert native_outline(section, "context") + " Z" == outline, name
        colors, offsets, axis = section.split("shade([")[1].splitlines()[0].split("], ")
        assert re.findall(r"0x([0-9A-F]+)", colors) == [color for _, color in stops]
        assert re.findall(r"[\d.]+", offsets) == [offset for offset, _ in stops]
        assert re.findall(r"[\d.]+", axis) == endpoints.split()
        assert gradient.attrib["id"] == name
        assert gradient.attrib["gradientUnits"] == "userSpaceOnUse"
        assert [gradient.attrib[key] for key in ["x1", "y1", "x2", "y2"]] == endpoints.split()
        assert [(stop.attrib["offset"], stop.attrib["stop-color"]) for stop in gradient] == [
            (offset, "#" + color) for offset, color in stops]
    style = svg.find("svg:style", namespace)
    if filename == "bist-mark.svg":
        assert style is None
    else:
        assert "rotate" not in style.text and "infinite" not in style.text
        assert "context.rotate" not in native
        assert "prefers-reduced-motion: reduce" in style.text and "animation: none" in style.text
        assert "stroke-dashoffset" in style.text and "54 70" in style.text
        assert "opacity" not in style.text and "d: path(" not in style.text
        tracks = svg.findall(".//svg:path[@pathLength]", namespace)
        assert [int(track.attrib["pathLength"]) for track in tracks] == [15, 18, 21, 70]
        start = 0
        for name, track in zip(["stem", "fold", "turn", "sweep"], tracks):
            length, width = track.attrib["pathLength"], track.attrib["stroke-width"]
            assert track.attrib["style"] == f"--start: {start}"
            declaration = f"static let {name} = RibbonTrack(start: {start}, length: {length}, width: {width},"
            guide = native.split(declaration)[1].split("    })")[0]
            assert native_outline(guide, "path") == track.attrib["d"], name
            start += int(length)
        assert start == 124

assert "reduceMotion || systemReduceMotion" in native
assert "isHovered" in native
assert "MoveKeyframe(0)" in native
assert "openingAngle" not in native and "KeyframeAnimator" in native
sweep_ms = round(625 / 1.3, 2)
assert f"sweepDuration = {sweep_ms / 1000}" in native
assert "Self.travelCurve.value(at: current.progress)" in native
assert all(f"{name} {sweep_ms}ms" in style.text for name in ("follow", "center"))
print("SVG and native geometry, gradients, accessibility and motion contracts pass", flush=True)

swift = ["xcrun", "swift", "-module-cache-path", str(cache)]
subprocess.run([*swift, str(root / "scripts/make-icon.swift"), str(output)], check=True)
subprocess.run([*swift, str(root / "iOS/make-icon.swift"), str(root / "Assets/bist-mark.svg"),
                str(output / "AppIcon.png")], check=True)

renderer = r'''
import AppKit
import SwiftUI
import ImageIO

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func bytes(_ image: CGImage) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
    pixels.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return pixels
}

// ImageRenderer can round gradient RGB channels differently on identical
// renders (observed at 16px). Alpha must remain exact: it captures geometry.
func sameMark(_ first: CGImage, _ second: CGImage) -> Bool {
    guard first.width == second.width, first.height == second.height else { return false }
    let firstBytes = bytes(first)
    let secondBytes = bytes(second)
    return firstBytes.indices.allSatisfy { index in
        abs(Int(firstBytes[index]) - Int(secondBytes[index])) <= (index % 4 == 3 ? 0 : 1)
    }
}

@MainActor func render(_ pixels: Int, expanded: Bool = false,
                       localReduce: Bool = false) -> CGImage {
    let renderer = ImageRenderer(content: BistFace(size: CGFloat(pixels),
                                                  isExpanded: expanded, reduceMotion: localReduce))
    renderer.scale = 1
    return renderer.cgImage!
}

func save(_ image: CGImage, _ name: String) throws {
    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
    try data.write(to: output.appendingPathComponent(name), options: .atomic)
}

@MainActor func verify() throws {
let frames = (0...124).map { ribbonImage(pixels: 96, phase: CGFloat($0) / 124, padding: 32) }
precondition(sameMark(frames.first!, frames.last!), "Travel must finish on the exact starting mark")
var previousCenter: CGPoint?
for (step, frame) in frames.enumerated() {
    let rgba = bytes(frame)
    var occupied = Set<Int>()
    let width = frame.width
    var mass = CGPoint.zero
    for pixel in 0..<(width * frame.height) where rgba[4 * pixel + 3] > 100 {
        let column = pixel % width, row = pixel / width
        precondition(column > 0 && column < width - 1 && row > 0 && row < width - 1, "Ribbon clips the frame")
        occupied.insert(pixel)
        mass.x += CGFloat(column) + 0.5
        mass.y += CGFloat(row) + 0.5
    }
    precondition(occupied.count > 2750, "Ribbon shortened at frame \(step)")
    let center = CGPoint(x: mass.x / CGFloat(occupied.count), y: mass.y / CGFloat(occupied.count))
    precondition(hypot(center.x - 80, center.y - 80) < 13, "Off-center at frame \(step)")
    if let previousCenter {
        precondition(hypot(center.x - previousCenter.x, center.y - previousCenter.y) < 2, "Center jumped at frame \(step)")
    }
    previousCenter = center
    func covers(_ column: CGFloat, _ row: CGFloat) -> Bool {
        occupied.contains(Int((row + 8) * 4) * width + Int((column + 8) * 4))
    }
    if step == 22 { precondition(!covers(9.7, 0.4) && covers(11.7, 19.4), "The tail must leave the stem for the lower arc") }
    if step == 56 { precondition(!covers(8, 9.4) && covers(23, 8.4), "The entire letter must travel around the outside") }
    if step == 83 { precondition(covers(3.2, 9.5) && !covers(6.2, 15.5), "The leading end must enter the stem first") }
    if step == 102 { precondition(covers(9.1, 17) && !covers(10.1, 23), "The diagonal must arrive before the bowl") }
    var queue = [occupied.removeFirst()]
    while let pixel = queue.popLast() {
        for offset in [-width, -1, 1, width] where occupied.remove(pixel + offset) != nil {
            queue.append(pixel + offset)
        }
    }
    precondition(occupied.isEmpty, "Ribbon split apart in frame \(step)")
    if step % 4 == 0 { try save(frame, "trace-\(step).png") }
}
let curled = bytes(ribbonImage(pixels: 96, phase: 0, curl: 1))
let still = bytes(ribbonImage(pixels: 96, phase: 0))
let tip = (12 * 96 + 56) * 4 + 3
precondition(curled[tip] > 200 && still[tip] == 0, "Hover must curl the tip past the stem")
precondition(curled.suffix(96 * 4 * 6) == still.suffix(96 * 4 * 6), "Hover shifted the base")
for pixels in [16, 24, 25, 48, 50] {
    let rest = render(pixels)
    precondition(sameMark(rest, render(pixels)), "Repeated rest render differs")
    precondition(sameMark(rest, render(pixels, localReduce: true)), "Local reduced motion moves")
    precondition(sameMark(rest, render(pixels, expanded: true)), "Expanded resting orientation differs")
    precondition(sameMark(rest, render(pixels, expanded: true, localReduce: true)), "Expanded reduced motion moves")
    precondition(sameMark(rest, ribbonImage(pixels: pixels, phase: 0)), "Resting b changed")
    var previous = bytes(rest)
    for step in 1...20 {
        let current = bytes(ribbonImage(pixels: pixels, phase: CGFloat(step) / 20))
        precondition(current != previous, "Ribbon froze between frames")
        previous = current
    }
    try save(rest, "native-mark-\(pixels)-rest.png")
    let referenceURL = output.appendingPathComponent("mark-\(pixels)-rest.png")
    let reference = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(referenceURL as CFURL, nil)!, 0, nil)!
    let nativeBytes = bytes(rest)
    let referenceBytes = bytes(reference)
    let error = zip(nativeBytes, referenceBytes).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    let meanError = Double(error) / Double(nativeBytes.count)
    var alphaError = 0
    var interiorError = 0
    for index in stride(from: 0, to: nativeBytes.count, by: 4) {
        alphaError += abs(Int(nativeBytes[index + 3]) - Int(referenceBytes[index + 3]))
        if nativeBytes[index + 3] == 255 && referenceBytes[index + 3] == 255 {
            for channel in 0..<3 {
                interiorError = max(interiorError, abs(Int(nativeBytes[index + channel]) - Int(referenceBytes[index + channel])))
            }
        }
    }
    let meanAlphaError = Double(alphaError) / Double(pixels * pixels)
    print("Native/export \(pixels)px mean RGBA: \(meanError), mean alpha: \(meanAlphaError), max interior color: \(interiorError) / 255")
    precondition(meanError < 6 && meanAlphaError < 8 && interiorError <= 6, "Native/export rendering diverged beyond antialias tolerance")
}

let icon = CGImageSourceCreateWithURL(output.appendingPathComponent("bist.icns") as CFURL, nil)!
precondition(CGImageSourceGetCount(icon) == 10)
var dimensions: [Int] = []
var representations = [String: [UInt8]]()
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let url = output.appendingPathComponent("bist.iconset/icon_\(points)x\(points)\(suffix).png")
        let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
        representations["\(points * scale)-\(72 * scale)"] = bytes(image)
    }
}
for index in 0..<10 {
    let image = CGImageSourceCreateImageAtIndex(icon, index, nil)!
    precondition(image.width == image.height)
    dimensions.append(image.width)
    let properties = CGImageSourceCopyPropertiesAtIndex(icon, index, nil)! as NSDictionary
    let dpi = (properties[kCGImagePropertyDPIWidth] as! NSNumber).intValue
    precondition(bytes(image) == representations["\(image.width)-\(dpi)"], "ICNS representation differs from PNG")
}
precondition(dimensions.sorted() == [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024])

func phonePixels(_ url: URL) -> [UInt8] {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    precondition(image.width == 1024 && image.height == 1024)
    precondition([CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo), "Phone art must be opaque")
    return bytes(image)
}
let phone = phonePixels(output.appendingPathComponent("AppIcon.png"))
let shipped = phonePixels(URL(fileURLWithPath: CommandLine.arguments[2]))
let phoneError = zip(phone, shipped).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
precondition(Double(phoneError) / Double(phone.count) < 0.5, "Regenerate the checked-in phone icon")
let desktop = representations["1024-144"]!
precondition(desktop[3] == 0 && phone[3] == 255)
for tile in [phone, desktop] {
    let top = (160 * 1024 + 180) * 4
    let bottom = (864 * 1024 + 180) * 4
    let fold = (512 * 1024 + 512) * 4
    let counter = (610 * 1024 + 565) * 4
    precondition(tile[top] > tile[bottom] && tile[top] < 55 && tile[top + 3] == 255)
    precondition(tile[fold] > 240 && tile[fold + 1] > 85 && tile[fold + 2] < 80)
    precondition(tile[counter] < 55 && tile[counter + 3] == 255, "Ribbon counter filled in")
}

let sheet = CGContext(data: nil, width: 648, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.interpolationQuality = .none
for (row, gray): (Int, CGFloat) in [(0, 0.96), (1, 0.10)] {
    let rowY = CGFloat((1 - row) * 180)
    sheet.setFillColor(CGColor(gray: gray, alpha: 1))
    sheet.fill(CGRect(x: 0, y: rowY, width: 648, height: 180))
    for (column, pixels) in [16, 25, 50].enumerated() {
        for state in 0..<3 {
            let image = render(pixels, expanded: state != 0, localReduce: state == 1)
            let center = CGFloat(column * 216 + state * 68 + 40)
            sheet.draw(image, in: CGRect(x: center - CGFloat(pixels / 2), y: rowY + 120,
                                        width: CGFloat(pixels), height: CGFloat(pixels)))
            sheet.draw(image, in: CGRect(x: center - 28, y: rowY + 34, width: 56, height: 56))
        }
    }
}
try save(sheet.makeImage()!, "native-mark-size-qa.png")
print("Native trace/rest/expanded/local reduced-motion renders and all 10 ICNS dimensions + PNG pixel parity pass")
}
try MainActor.assumeIsolated { try verify() }
'''

with tempfile.TemporaryDirectory(prefix="bist-logo-") as temporary:
    directory = pathlib.Path(temporary)
    source = directory / "main.swift"
    source.write_text(renderer)
    binary = directory / "logo-check"
    subprocess.run(["xcrun", "swiftc", "-module-cache-path", str(cache),
                    str(source), str(root / "Sources/BistFace.swift"), "-o", str(binary)], check=True)
    subprocess.run([str(binary), str(output), str(root / "iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png")], check=True)
print(f"Native contact sheet: {output / 'native-mark-size-qa.png'}")
