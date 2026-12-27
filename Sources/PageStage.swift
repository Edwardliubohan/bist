import SwiftUI

/// Where the panel is going, and from where. A page grows out of the thing
/// that was clicked and shrinks back into it, so a project always has a place.
/// Transitions read this live, because SwiftUI freezes a leaving view's own
/// parameters before anyone knows which way it is leaving.
final class PageStage {
    /// The frame a project occupies on the page, and how large its symbol is there.
    struct Spot: Equatable {
        var rect: CGRect
        var glyph: CGFloat
        var inset: CGFloat
    }
    enum Move: Equatable {
        case open(UUID, Spot)
        case close(UUID)
        case slide(CGFloat)
    }
    private(set) var move: Move = .slide(1)
    private(set) var tabStep: CGFloat = 1
    private(set) var lastProject: UUID?
    /// Rail order, so moving down the rail moves the page the same way.
    var order: [UUID] = []
    /// Live frames of the overview's cards, in the page's coordinate space.
    var spots: [UUID: Spot] = [:]

    /// The next project's card at the foot of a page. Plain storage, so scrolling redraws nothing.
    var footer: Spot?

    static let space = "bistPage"
    static let tabOrder = [PanelTab.overview, 0, 1, 2]

    func willSelect(_ next: UUID?, from current: UUID?, tab: Int, spot: Spot?) {
        lastProject = current
        if let next, let spot { move = .open(next, spot) }
        else if next == nil, let current, tab == PanelTab.overview { move = .close(current) }
        else {
            let index = { (id: UUID?) in id.flatMap { self.order.firstIndex(of: $0) } ?? -1 }
            move = .slide(index(next) >= index(current) ? 1 : -1)
        }
    }
    func willSelectTab(_ next: Int, from current: Int) {
        let index = { (tab: Int) in Self.tabOrder.firstIndex(of: tab) ?? 0 }
        tabStep = index(next) >= index(current) ? 1 : -1
    }
    /// Decisive start and a long, soft landing. Leaving is quicker than arriving.
    var motion: Animation {
        #if BIST_TESTING
        return curve.speed(Self.testSpeed)
        #else
        return curve
        #endif
    }
    #if BIST_TESTING
    static var testSpeed = 1.0
    #endif
    private var curve: Animation {
        switch move {
        case .open: return .timingCurve(0.22, 1, 0.30, 1, duration: 0.46)
        case .close: return .timingCurve(0.30, 0.9, 0.30, 1, duration: 0.34)
        case .slide: return .timingCurve(0.23, 1, 0.32, 1, duration: 0.26)
        }
    }
    static let quick = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.24)
}

extension TaskLabelColor {
    /// The same hue with its color turned up, for covering a surface. The quiet
    /// tint is right for a symbol and goes gray when it is spread thin.
    var wash: Color {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0xAD7A38
        let base = NSColor(srgbRed: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255, alpha: 1)
        func tone(_ saturation: CGFloat, _ brightness: CGFloat) -> NSColor {
            NSColor(hue: base.hueComponent, saturation: min(0.88, base.saturationComponent * saturation),
                    brightness: max(brightness, base.brightnessComponent), alpha: 1)
        }
        return Color(nsColor: BistPalette.adaptive(tone(1.6, 0.80), tone(1.45, 0.86)))
    }
}

/// Arriving text waits until leaving text is out of the way, so two pages are never read at once.
private func presence(_ progress: CGFloat, leaving: Bool) -> CGFloat {
    min(1, max(0, leaving ? (progress - 0.55) / 0.45 : (progress - 0.25) / 0.6))
}

private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

/// The card's outline, on its way to being the whole page.
private struct SheetShape: Shape {
    var from: CGRect?
    var progress: CGFloat
    func path(in rect: CGRect) -> Path {
        guard let from, progress < 1 else { return Path(rect) }
        let frame = CGRect(x: mix(from.minX, rect.minX, progress), y: mix(from.minY, rect.minY, progress),
                           width: max(1, mix(from.width, rect.width, progress)), height: max(1, mix(from.height, rect.height, progress)))
        return Path(roundedRect: frame, cornerRadius: 14 * (1 - progress), style: .continuous)
    }
}

/// One project's whole page arriving or leaving.
private struct PageFlight: ViewModifier, Animatable {
    var progress: CGFloat
    let leaving: Bool
    let page: UUID?
    let tint: Color
    let stage: PageStage
    var animatableData: CGFloat { get { progress } set { progress = newValue } }

    private var spot: PageStage.Spot? {
        guard progress < 1, let page else { return nil }
        switch stage.move {
        case .open(let id, let spot): return !leaving && id == page ? spot : nil
        case .close(let id): return leaving && id == page ? stage.spots[page] : nil
        case .slide: return nil
        }
    }
    private var shift: CGFloat {
        guard progress < 1, case .slide(let step) = stage.move else { return 0 }
        return (1 - progress) * step * (leaving ? -26 : 44)
    }
    /// The overview sinks a little while a project is open in front of it.
    private var depth: CGFloat {
        if case .slide = stage.move { return 1 }
        return spot == nil ? mix(0.965, 1, progress) : 1
    }
    func body(content: Content) -> some View {
        let spot = self.spot
        let away = 1 - progress
        let scale = spot.map { mix($0.glyph / ProjectPage.glyph, 1, progress) } ?? 1
        let x = spot.map { ($0.rect.minX + $0.inset - ProjectPage.inset * scale) * away } ?? 0
        let y = spot.map { ($0.rect.minY + $0.inset - ProjectPage.top * scale) * away } ?? shift
        content
            .scaleEffect(scale, anchor: .topLeading).scaleEffect(depth)
            .offset(x: x, y: y)
            .background {
                if spot != nil {
                    ZStack { ivory; tint.opacity(0.14) }.opacity(min(1, away * 5))
                }
            }
            .clipShape(SheetShape(from: spot?.rect, progress: progress))
            .opacity(spot == nil ? presence(progress, leaving: leaving) : min(1, progress * 7))
    }
}

/// Neighbouring tabs, side by side.
private struct TabSlide: ViewModifier, Animatable {
    var progress: CGFloat
    let leaving: Bool
    let stage: PageStage
    var animatableData: CGFloat { get { progress } set { progress = newValue } }
    func body(content: Content) -> some View {
        content.offset(x: (1 - progress) * stage.tabStep * (leaving ? -28 : 44)).opacity(presence(progress, leaving: leaving))
    }
}

extension AnyTransition {
    static func page(_ id: UUID?, tint: Color, stage: PageStage, reduced: Bool) -> AnyTransition {
        if reduced { return .opacity }
        func flight(_ progress: CGFloat, _ leaving: Bool) -> PageFlight {
            PageFlight(progress: progress, leaving: leaving, page: id, tint: tint, stage: stage)
        }
        return .asymmetric(insertion: .modifier(active: flight(0, false), identity: flight(1, false)),
                           removal: .modifier(active: flight(0, true), identity: flight(1, true)))
    }
    static func tab(_ stage: PageStage, reduced: Bool) -> AnyTransition {
        if reduced { return .opacity }
        return .asymmetric(insertion: .modifier(active: TabSlide(progress: 0, leaving: false, stage: stage), identity: TabSlide(progress: 1, leaving: false, stage: stage)),
                           removal: .modifier(active: TabSlide(progress: 0, leaving: true, stage: stage), identity: TabSlide(progress: 1, leaving: true, stage: stage)))
    }
}

// MARK: Surfaces that notice the pointer

/// A project's own surface. Light follows the pointer, and the large symbol
/// leans away from it.
struct ProjectSurface: ViewModifier {
    let tint: Color
    let symbol: String
    var strong = false
    var mark: CGFloat = 92
    @State private var pointer: CGPoint?
    @Environment(\.bistReduced) private var reduced

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { proxy in
                    let size = proxy.size
                    let at = pointer.map { UnitPoint(x: $0.x / max(1, size.width), y: $0.y / max(1, size.height)) }
                    let lean = reduced ? .zero : at.map { CGSize(width: (0.5 - $0.x) * 14, height: (0.5 - $0.y) * 10) } ?? .zero
                    ZStack(alignment: .bottomTrailing) {
                        surfaceHighlight.opacity(0.5)
                        LinearGradient(colors: [tint.opacity(strong ? 0.26 : 0.13), tint.opacity(strong ? 0.10 : 0.05)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        RadialGradient(colors: [tint.opacity(0.26), tint.opacity(0)], center: at ?? .center, startRadius: 0, endRadius: 170)
                            .opacity(pointer == nil ? 0 : 1)
                        ProjectSymbol(symbol: symbol, size: mark).foregroundColor(tint)
                            .opacity(pointer == nil ? 0.10 : 0.17)
                            .rotationEffect(.degrees(-10)).fixedSize()
                            .offset(x: mark * 0.20 + lean.width, y: mark * 0.24 + lean.height)
                    }.frame(width: size.width, height: size.height, alignment: .bottomTrailing)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            }
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(pointer == nil ? 0.16 : 0.42), lineWidth: 0.75).allowsHitTesting(false))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): withAnimation(BistMotion.quick(reduced)) { pointer = point }
                case .ended: withAnimation(BistMotion.slide(reduced)) { pointer = nil }
                }
            }
    }
}

/// Uneven pairs that swap sides from row to row. One column when it is narrow.
struct Mosaic: Layout {
    var spacing: CGFloat = 10
    private func frames(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        var result: [CGRect] = [], y: CGFloat = 0, index = 0, row = 0
        while index < views.count {
            let pair = width >= 430 && index + 1 < views.count
            let usable = width - (pair ? spacing : 0)
            let widths = pair ? (row.isMultiple(of: 2) ? [usable * 0.57, usable * 0.43] : [usable * 0.43, usable * 0.57]) : [usable]
            let height = widths.enumerated().map { views[index + $0.offset].sizeThatFits(.init(width: $0.element, height: nil)).height }.max() ?? 0
            var x: CGFloat = 0
            for w in widths { result.append(CGRect(x: x, y: y, width: w, height: height)); x += w + spacing }
            index += widths.count; row += 1; y += height + spacing
        }
        return result
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 460
        return CGSize(width: width, height: frames(width, subviews).last?.maxY ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

extension View {
    func projectSurface(_ tint: Color, symbol: String, strong: Bool = false, mark: CGFloat = 92) -> some View {
        modifier(ProjectSurface(tint: tint, symbol: symbol, strong: strong, mark: mark))
    }
    /// Reports this view as the place a project's page opens from.
    func projectSpot(glyph: CGFloat, inset: CGFloat, _ report: @escaping (PageStage.Spot) -> Void) -> some View {
        background(GeometryReader { proxy in
            let rect = proxy.frame(in: .named(PageStage.space))
            Color.clear.onAppear { report(PageStage.Spot(rect: rect, glyph: glyph, inset: inset)) }
                .onChange(of: rect) { report(PageStage.Spot(rect: rect, glyph: glyph, inset: inset)) }
        })
    }
}
