import AppKit
import QuartzCore

/// SwiftUI always lays out at the final reading size. Only compositor paths and
/// layer positions move; the native window changes size at transition boundaries.
@MainActor
final class PanelTransitionSurface: NSView {
    let host: NSView
    private let material = NSVisualEffectView()
    private let tint = NSView()
    private(set) var tintOpacity: Double = 1
    private(set) var isGlassEnabled = false
    private let content = NSView()
    private let clip = CALayer()
    private let backdropClip = CALayer()
    private let border = CAShapeLayer()
    private var modelRect = CGRect.zero
    private var flight: (from: CGRect, to: CGRect, start: CFTimeInterval, duration: TimeInterval)?
    private(set) var contentSize = CornerLayout.expandedSize

    init(host: NSView) {
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // Keep desktop sampling outside the content's compositing mask.
        // Content and backdrop use separate, synchronized reveal paths.
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.clear.cgColor
        content.layer?.cornerRadius = CornerLayout.cornerRadius
        content.layer?.masksToBounds = true
        content.autoresizingMask = [.width, .height]
        for mask in [clip, backdropClip] {
            mask.anchorPoint = CGPoint(x: 1, y: 1)
            mask.backgroundColor = NSColor.black.cgColor
            mask.cornerRadius = CornerLayout.cornerRadius
        }
        border.fillColor = NSColor.clear.cgColor
        border.lineWidth = 1
        // Keep the backdrop outside NSHostingView's compositing hierarchy so it
        // samples the desktop rather than an opaque SwiftUI backing surface.
        material.wantsLayer = true
        material.layer?.cornerRadius = CornerLayout.cornerRadius
        material.layer?.masksToBounds = true
        material.blendingMode = .behindWindow
        material.material = .underWindowBackground
        material.state = .active
        // Native materials carry their own tint. Leave a genuine transparent
        // component too, rather than relying on the system's material opacity.
        material.alphaValue = 0.8
        material.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.autoresizingMask = [.width, .height]
        addSubview(material)
        addSubview(content)
        content.addSubview(tint)
        updateAppearance(transparency: 0, opaque: false)
        host.wantsLayer = true
        host.autoresizingMask = []
        content.addSubview(host)
        layer?.addSublayer(border)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func updateAppearance(transparency: Double, opaque: Bool) {
        let amount = min(1, max(0, transparency))
        isGlassEnabled = !opaque && amount > 0
        tintOpacity = opaque ? 1 : 1 - 0.94 * amount
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        material.isHidden = !isGlassEnabled
        refreshColors()
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tint.layer?.backgroundColor = BistPalette.surface.withAlphaComponent(tintOpacity).cgColor
            border.strokeColor = BistPalette.border.withAlphaComponent(0.72).cgColor
            CATransaction.commit()
        }
    }

    var presentationRect: CGRect {
        guard let flight else { return modelRect }
        if let frame = clip.presentation()?.frame { return frame }
        // Hidden panels and same-run-loop reversals may not yet have a
        // presentation layer. The identical curve supplies a safe fallback.
        return PanelMotion.frame(from: flight.from, to: flight.to,
                                 progress: (CACurrentMediaTime() - flight.start) / flight.duration)
    }

    #if BIST_TESTING
    var nativeBackdrop: NSVisualEffectView { material }
    var nativeTint: CGColor? { tint.layer?.backgroundColor }
    var hasAnimatedPresentation: Bool { clip.presentation() != nil && clip.animation(forKey: "panel.bounds") != nil }
    #endif

    private func contentFrame(for rect: CGRect) -> CGRect {
        CGRect(x: rect.maxX - contentSize.width, y: rect.maxY - contentSize.height,
               width: contentSize.width, height: contentSize.height)
    }
    private func path(_ rect: CGRect) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: CornerLayout.cornerRadius,
               cornerHeight: CornerLayout.cornerRadius, transform: nil)
    }
    private func borderPath(_ rect: CGRect) -> CGPath {
        CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: CornerLayout.cornerRadius - 0.5,
               cornerHeight: CornerLayout.cornerRadius - 0.5, transform: nil)
    }

    func settle(rect: CGRect, contentSize: CGSize) {
        flight = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.removeAllAnimations(); backdropClip.removeAllAnimations(); border.removeAllAnimations(); host.layer?.removeAnimation(forKey: "panel.position")
        self.contentSize = contentSize
        modelRect = rect
        content.frame = bounds
        material.frame = bounds
        backdropClip.frame = rect
        let atRest = rect == bounds
        content.layer?.cornerRadius = atRest ? CornerLayout.cornerRadius : 0
        content.layer?.masksToBounds = atRest
        content.layer?.mask = atRest ? nil : clip
        material.layer?.cornerRadius = atRest ? CornerLayout.cornerRadius : 0
        material.layer?.mask = atRest ? nil : backdropClip
        tint.frame = bounds
        clip.frame = rect
        border.frame = bounds
        host.frame = contentFrame(for: rect)
        border.path = borderPath(rect)
        CATransaction.commit()
        host.layoutSubtreeIfNeeded()
    }

    func animate(from start: CGRect, to target: CGRect, contentSize: CGSize,
                 duration: TimeInterval, completion: @escaping @MainActor () -> Void) {
        settle(rect: start, contentSize: contentSize)
        let oldPosition = host.layer!.position
        flight = (start, target, CACurrentMediaTime(), duration)
        modelRect = target
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            Task { @MainActor in completion() }
        }
        content.layer?.cornerRadius = 0
        content.layer?.masksToBounds = false
        content.layer?.mask = clip
        material.layer?.cornerRadius = 0
        material.layer?.mask = backdropClip
        host.frame = contentFrame(for: target)
        border.path = borderPath(target)
        let curve = PanelMotion.curve
        let timing = CAMediaTimingFunction(controlPoints: Float(curve.x1), Float(curve.y1), Float(curve.x2), Float(curve.y2))
        func animate(_ layer: CALayer, keyPath: String, from: Any, to: Any, key: String) {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from; animation.toValue = to
            animation.duration = duration; animation.timingFunction = timing
            layer.add(animation, forKey: key)
        }
        for mask in [clip, backdropClip] {
            let startPosition = mask.position
            let startBounds = mask.bounds
            mask.frame = target
            animate(mask, keyPath: "bounds", from: NSValue(rect: startBounds), to: NSValue(rect: mask.bounds), key: "panel.bounds")
            if startPosition != mask.position {
                animate(mask, keyPath: "position", from: NSValue(point: startPosition), to: NSValue(point: mask.position), key: "panel.position")
            }
        }
        animate(border, keyPath: "path", from: borderPath(start), to: borderPath(target), key: "panel.border")
        if oldPosition != host.layer!.position {
            animate(host.layer!, keyPath: "position", from: NSValue(point: oldPosition),
                    to: NSValue(point: host.layer!.position), key: "panel.position")
        }
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard path(presentationRect).contains(point) else { return nil }
        return super.hitTest(point)
    }
}
