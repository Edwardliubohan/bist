import SwiftUI

struct BistFace: View {
    var size: CGFloat = 24
    var isExpanded = false
    var isHovered = false
    var reduceMotion = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private enum Motion { case rest, hover, refold, open, close }
    private struct Pose {
        var progress: CGFloat = 0
        var curl: CGFloat = 0
    }
    @State private var motion = Motion.rest
    private static let sweepDuration = 0.48077
    private static let travelCurve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.3, y: 0.12),
                                                       endControlPoint: UnitPoint(x: 0.7, y: 0.94))

    private var motionDisabled: Bool { reduceMotion || systemReduceMotion }

    private var target: Motion {
        if motionDisabled { return .rest }
        if isExpanded { return .open }
        return isHovered ? .hover : .rest
    }

    var body: some View {
        KeyframeAnimator(initialValue: Pose(), trigger: motion) { pose in
            let current = motionDisabled ? Pose() : pose
            RibbonMark(size: size, phase: Self.travelCurve.value(at: current.progress), curl: current.curl,
                       closeHovered: current.progress == 1 && isExpanded && isHovered && !motionDisabled)
        } keyframes: { start in
            let progress = motion == .close && start.progress == 0 ? 1 : start.progress
            KeyframeTrack(\.progress) {
                if motion == .open {
                    LinearKeyframe(1, duration: Self.sweepDuration * (1 - progress), timingCurve: .linear)
                } else if progress > 0 && !motionDisabled {
                    MoveKeyframe(progress)
                    LinearKeyframe(0, duration: Self.sweepDuration * progress, timingCurve: .linear)
                } else {
                    MoveKeyframe(0)
                }
            }
            KeyframeTrack(\.curl) {
                switch motion {
                case .rest, .close: MoveKeyframe(0)
                case .hover:
                    LinearKeyframe(1.14, duration: 0.16, timingCurve: .easeOut)
                    LinearKeyframe(1, duration: 0.11, timingCurve: .easeInOut)
                case .refold: LinearKeyframe(0, duration: 0.16, timingCurve: .easeOut)
                case .open: LinearKeyframe(0, duration: Self.sweepDuration * 0.12, timingCurve: .easeIn)
                }
            }
        }
        .frame(width: size, height: size)
        .onChange(of: target, initial: true) { previous, next in
            if next == .rest && !motionDisabled && previous != .rest {
                motion = previous == .open ? .close : .refold
            } else {
                motion = next
            }
        }
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct RibbonMark: View {
    let size: CGFloat
    let phase: CGFloat
    let curl: CGFloat
    let closeHovered: Bool
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let pixels = max(1, Int((size * displayScale).rounded()))
        let padding = (pixels + 2) / 3
        KeyframeAnimator(initialValue: CGFloat.zero, trigger: closeHovered) { tuck in
            let image = ribbonImage(pixels: pixels, phase: phase, curl: phase > 0.5 ? tuck : curl, padding: padding)
            Image(decorative: image, scale: displayScale)
                .fixedSize()
        } keyframes: { _ in
            if closeHovered {
                LinearKeyframe(0.95, duration: 0.16, timingCurve: .easeOut)
                LinearKeyframe(0.84, duration: 0.09, timingCurve: .easeInOut)
            } else {
                LinearKeyframe(0, duration: 0.14, timingCurve: .easeOut)
            }
        }
    }
}

private struct RibbonTrack {
    static let ribbonLength: CGFloat = 54
    static let circuitLength = ribbonLength + 70

    private static let opticalOffsets: [(distance: CGFloat, x: CGFloat, y: CGFloat)] = [
        (0, 0, 0), (7.6, 1.5, -3.7), (13, 1.9, -5.4), (19, 1.9, -6.3),
        (26, 1.5, -7.1), (33, 0.3, -8.2), (41, -1.2, -9.1), (49, -2.1, -6.4),
        (57, -3.2, -3.2), (65, -4.9, -1.5), (73, -6.2, 0.2), (81, -5.1, 2),
        (88, -3.9, 3.7), (96, -3.1, 4.1), (102, -2, 4), (109, -0.4, 3.6),
        (114, 0.1, 2.6), (122, 0, 0)
    ]

    static func opticalOffset(at distance: CGFloat) -> CGPoint {
        guard distance > 0, let index = opticalOffsets.firstIndex(where: { $0.distance >= distance }) else { return .zero }
        let start = opticalOffsets[index - 1], end = opticalOffsets[index]
        let progress = (distance - start.distance) / (end.distance - start.distance)
        return CGPoint(x: start.x + (end.x - start.x) * progress,
                       y: start.y + (end.y - start.y) * progress)
    }

    let start: CGFloat
    let length: CGFloat
    let width: CGFloat
    let guide: Path

    func visiblePath(at distance: CGFloat) -> CGPath? {
        let offset = distance > start + length ? distance - Self.circuitLength : distance
        let lower = max(0, (offset - start) / length)
        let upper = min(1, (offset + Self.ribbonLength - start) / length)
        guard lower < upper else { return nil }
        if lower == 0 && upper == 1 {
            return CGPath(rect: CGRect(x: 0, y: 0, width: 24, height: 24), transform: nil)
        }
        return guide.trimmedPath(from: lower, to: upper)
            .strokedPath(StrokeStyle(lineWidth: width, lineJoin: .round)).cgPath
    }

    static let stem = RibbonTrack(start: 0, length: 15, width: 10, guide: Path { path in
        path.move(to: CGPoint(x: 9.15, y: 2.25))
        path.addCurve(to: CGPoint(x: 5, y: 18),
                      control1: CGPoint(x: 11.2, y: 6.69), control2: CGPoint(x: 6, y: 12))
    })

    static let fold = RibbonTrack(start: 15, length: 18, width: 10, guide: Path { path in
        path.move(to: CGPoint(x: 2.25, y: 18))
        path.addCurve(to: CGPoint(x: 8, y: 15),
                      control1: CGPoint(x: 5, y: 18), control2: CGPoint(x: 6, y: 17))
        path.addLine(to: CGPoint(x: 11, y: 12))
        path.addCurve(to: CGPoint(x: 21, y: 10),
                      control1: CGPoint(x: 13, y: 10), control2: CGPoint(x: 16, y: 10))
    })

    static let turn = RibbonTrack(start: 33, length: 21, width: 10, guide: Path { path in
        path.move(to: CGPoint(x: 17, y: 7))
        path.addCurve(to: CGPoint(x: 12, y: 19.5),
                      control1: CGPoint(x: 22, y: 14), control2: CGPoint(x: 16, y: 19.5))
        path.addLine(to: CGPoint(x: 4.5, y: 19.5))
    })

    static let sweep = RibbonTrack(start: 54, length: 70, width: 5.4, guide: Path { path in
        path.move(to: CGPoint(x: 6.5, y: 19.5))
        path.addCurve(to: CGPoint(x: 8, y: 27),
                      control1: CGPoint(x: -1, y: 19.5), control2: CGPoint(x: -1, y: 27))
        path.addCurve(to: CGPoint(x: 26, y: 10),
                      control1: CGPoint(x: 18, y: 27), control2: CGPoint(x: 27, y: 20))
        path.addCurve(to: CGPoint(x: 8.7, y: 4.4),
                      control1: CGPoint(x: 25, y: -2), control2: CGPoint(x: 12, y: -5))
    })
}

private func curlStem(in context: CGContext, amount: CGFloat) {
    func point(_ startX: CGFloat, _ startY: CGFloat, _ endX: CGFloat, _ endY: CGFloat) -> CGPoint {
        CGPoint(x: startX + (endX - startX) * amount, y: startY + (endY - startY) * amount)
    }
    let lift = 4 * amount * max(0, 1 - amount)
    context.addCurve(to: point(6, 4 - 3 * amount, 16.8, 1.5),
                     control1: point(4, 11.67, 4.5, 9.75), control2: point(5, 7.83, 4.8, -1))
    let tip = point(12.5, 1, 13.3, 5.8)
    context.addLine(to: CGPoint(x: tip.x + 1.4 * lift, y: tip.y + 1.6 * lift))
    context.addCurve(to: CGPoint(x: 8.1, y: 17.87),
                     control1: point(11.03, 6.62, 9.7, 4.3), control2: point(9.57, 12.25, 9.7, 11.7))
}

func ribbonImage(pixels: Int, phase: CGFloat, curl: CGFloat = 0, padding: Int = 0) -> CGImage {
    let side = pixels + padding * 2
    let distance = min(1, max(0, phase)) * RibbonTrack.circuitLength
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: CGFloat(padding), y: CGFloat(pixels + padding))
    context.scaleBy(x: CGFloat(pixels) / 24, y: -CGFloat(pixels) / 24)
    let offset = RibbonTrack.opticalOffset(at: distance)
    context.translateBy(x: offset.x, y: offset.y)
    func shade(_ colors: [Int], _ locations: [CGFloat], from start: CGPoint, to end: CGPoint) {
        let palette = colors.map { color in
            CGColor(srgbRed: CGFloat(color >> 16) / 255,
                    green: CGFloat((color >> 8) & 255) / 255,
                    blue: CGFloat(color & 255) / 255, alpha: 1)
        }
        let gradient = CGGradient(colorsSpace: space, colors: palette as CFArray, locations: locations)!
        context.closePath()
        context.saveGState()
        context.clip()
        context.drawLinearGradient(gradient, start: start, end: end,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    if let path = RibbonTrack.sweep.visiblePath(at: distance) {
        context.addPath(path)
        shade([0xC12B10, 0xFF5520, 0xFF903E], [0, 0.5, 1], from: CGPoint(x: 5, y: 23), to: CGPoint(x: 22, y: 2))
    }
    if let mask = RibbonTrack.stem.visiblePath(at: max(0, distance - 6 * curl)) {
        context.saveGState()
        context.addPath(mask)
        context.clip()
        context.move(to: CGPoint(x: 3, y: 15.5))
        if curl > 0 {
            curlStem(in: context, amount: curl)
        } else {
            context.addLine(to: CGPoint(x: 6, y: 4))
            context.addLine(to: CGPoint(x: 12.5, y: 1))
            context.addLine(to: CGPoint(x: 8.1, y: 17.87))
        }
        context.addLine(to: CGPoint(x: 3.3, y: 18))
        context.addCurve(to: CGPoint(x: 3, y: 15.5),
                         control1: CGPoint(x: 2.85, y: 17.55), control2: CGPoint(x: 2.65, y: 16.85))
        shade([0xFF8037, 0xF74A16, 0xB8240B], [0, 0.55, 1], from: CGPoint(x: 7, y: 2), to: CGPoint(x: 10, y: 14))
        context.restoreGState()
    }
    if let mask = RibbonTrack.turn.visiblePath(at: distance) {
        context.saveGState()
        context.addPath(mask)
        context.clip()
        context.move(to: CGPoint(x: 4.9, y: 21.5))
        context.addCurve(to: CGPoint(x: 7.5, y: 22),
                         control1: CGPoint(x: 5.6, y: 21.85), control2: CGPoint(x: 6.5, y: 22))
        context.addLine(to: CGPoint(x: 11.5, y: 22))
        context.addCurve(to: CGPoint(x: 21.2, y: 14.4),
                         control1: CGPoint(x: 16.4, y: 22), control2: CGPoint(x: 20, y: 19.2))
        context.addCurve(to: CGPoint(x: 19.8, y: 7.9),
                         control1: CGPoint(x: 21.9, y: 11.6), control2: CGPoint(x: 21.3, y: 9.3))
        context.addLine(to: CGPoint(x: 17.2, y: 8.8))
        context.addLine(to: CGPoint(x: 16, y: 14))
        context.addCurve(to: CGPoint(x: 12, y: 17),
                         control1: CGPoint(x: 15.6, y: 15.8), control2: CGPoint(x: 14.1, y: 17))
        context.addLine(to: CGPoint(x: 9.4, y: 17))
        context.addLine(to: CGPoint(x: 6.4, y: 17))
        shade([0xFF5220, 0xF43B15, 0xBC200C], [0, 0.6, 1], from: CGPoint(x: 11, y: 22), to: CGPoint(x: 16, y: 10))
        context.restoreGState()
    }
    if let mask = RibbonTrack.fold.visiblePath(at: distance) {
        context.saveGState()
        context.addPath(mask)
        context.clip()
        context.move(to: CGPoint(x: 3, y: 15.5))
        context.addCurve(to: CGPoint(x: 5.5, y: 15.3),
                         control1: CGPoint(x: 2.45, y: 17.6), control2: CGPoint(x: 3.9, y: 16.9))
        context.addLine(to: CGPoint(x: 12.4, y: 8.4))
        context.addCurve(to: CGPoint(x: 19.8, y: 7.9),
                         control1: CGPoint(x: 14.8, y: 6), control2: CGPoint(x: 17.9, y: 6.13))
        context.addCurve(to: CGPoint(x: 16, y: 14),
                         control1: CGPoint(x: 21.35, y: 9.35), control2: CGPoint(x: 19.25, y: 12.1))
        context.addCurve(to: CGPoint(x: 13.7, y: 12.7),
                         control1: CGPoint(x: 16.4, y: 12.2), control2: CGPoint(x: 15.1, y: 11.3))
        context.addLine(to: CGPoint(x: 4.9, y: 21.5))
        context.addCurve(to: CGPoint(x: 3, y: 15.5),
                         control1: CGPoint(x: 3, y: 20.55), control2: CGPoint(x: 2.24, y: 18.41))
        shade([0xFF6525, 0xFF913E], [0, 1], from: CGPoint(x: 5, y: 20), to: CGPoint(x: 17, y: 7))
        context.restoreGState()
    }
    return context.makeImage()!
}
