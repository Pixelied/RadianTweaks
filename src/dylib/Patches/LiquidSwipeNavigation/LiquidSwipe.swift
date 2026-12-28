import AppKit
import SwiftUI

/// Follow Radian's selection instead of guessing the threshold from distance or
/// velocity. Only check for the presence of an entry, never read its contents.
private struct Swipe {
    let forward: Bool
    let progress: CGFloat
    let selected: Bool
    let completing: Bool

    init?(_ notices: NSView) {
        guard let state = Mirror(reflecting: notices).descendant("swipeState", 0) else { return nil }
        let fields = Mirror(reflecting: state)
        guard let direction = fields.descendant("direction"), let progress = fields.descendant("progress") as? Double,
              progress.isFinite, let selected = fields.descendant("selected"),
              Mirror(reflecting: selected).displayStyle == .optional,
              let completing = fields.descendant("isCompleting") as? Bool else { return nil }
        switch String(describing: direction) {
        case "back": forward = false
        case "forward": forward = true
        default: return nil
        }
        self.progress = max(0, progress)
        self.selected = !Mirror(reflecting: selected).children.isEmpty
        self.completing = completing
    }
}

/// The sheet extends past the opening. Its closing edge stays outside
/// the pane so the frame and the neck read as one continuous surface.
private final class Bubble: NSView {
    private struct Sheet: View {
        let outline: Path
        let clear: Bool

        var body: some View {
            Color.clear
                .glassEffect(clear ? .clear : .regular, in: outline)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    let clear = RTPatchOn("swipeClear") && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    private let host = NSHostingView(rootView: Sheet(outline: Path(), clear: false))
    private let forward: Bool
    private let scale: CGFloat

    init(forward: Bool, scale: CGFloat) {
        self.forward = forward
        self.scale = scale
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        host.sizingOptions = []
        addSubview(host)
    }

    required init?(coder: NSCoder) { nil }

    func update(frame rect: CGRect, drop: Drop, brightness: CGFloat) {
        if frame != rect {
            frame = rect
            host.frame = bounds.insetBy(dx: -36, dy: -24)
        }
        let transform = CGAffineTransform(translationX: forward ? bounds.maxX + 36 : 36, y: host.bounds.midY)
            .scaledBy(x: forward ? -scale : scale, y: scale)
        let outline = Path(drop.glass).applying(transform)
        host.rootView = Sheet(outline: outline, clear: clear)
        alphaValue = brightness
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@objc(RTLiquidSwipe) final class LiquidSwipe: NSObject {
    private static var key: UInt8 = 0
    private weak var pane: NSView?
    private weak var border: NSView?
    private weak var indicator: NSView?
    private let cover = CALayer(), backing = CALayer()
    private weak var material: NSView?
    private var tints: [CALayer] = []
    private let edge = CAShapeLayer()
    private let transition = CAGradientLayer()
    private let backdrop = CAGradientLayer()
    private let pageMask = CAShapeLayer(), borderMask = CAShapeLayer()
    private let surface = CALayer(), rim = CAShapeLayer(), arrow = CAShapeLayer()
    private let sheen = CAGradientLayer(), lens = CAShapeLayer()
    private let bubble: Bubble?
    private let scale: CGFloat = 29.0 / 22
    private var link: CADisplayLink?
    private var swipe: Swipe
    private var last: CFTimeInterval = 0
    private var speed: CGFloat = 0
    private var start: CFTimeInterval = 0
    private var split: CGFloat = 0
    private var fromSplit: CGFloat = 0

    private static func current(_ view: NSView) -> LiquidSwipe? {
        objc_getAssociatedObject(view, &key) as? LiquidSwipe
    }

    @objc static func update(_ view: NSView) {
        guard !view.isHidden, view.window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let notices = view.superview, let sample = Swipe(notices) else { return restore(view) }
        if let old = current(view), old.swipe.forward != sample.forward || (old.swipe.completing && !sample.completing) {
            restore(view)
        }
        guard let drop = current(view) ?? LiquidSwipe(view, sample) else { return }
        drop.track(sample)
    }

    @objc static func restore(_ view: NSView) {
        guard let drop = current(view) else { return }
        drop.link?.invalidate()
        drop.link = nil
        if view.layer?.mask === drop.cover { view.layer?.mask = nil }
        if drop.pane?.layer?.mask === drop.pageMask { drop.pane?.layer?.mask = nil }
        if drop.border?.layer?.mask === drop.borderMask { drop.border?.layer?.mask = nil }
        drop.backing.removeFromSuperlayer()
        for tint in drop.tints { tint.removeFromSuperlayer() }
        drop.surface.removeFromSuperlayer()
        drop.bubble?.removeFromSuperview()
        objc_setAssociatedObject(view, &key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private init?(_ view: NSView, _ sample: Swipe) {
        guard !sample.completing, let paneClass = RTClass(RTRadianPane), let borderClass = RTClass(RTRadianPaneBorder),
              let pane = sequence(first: view, next: { $0.superview }).first(where: { $0.isKind(of: paneClass) }),
              let root = pane.superview, let host = root.layer, let page = pane.layer, page.mask == nil,
              let native = view.layer, native.mask == nil, let notices = view.superview,
              abs(notices.bounds.width - pane.bounds.width) < 1 else { return nil }
        let border = root.subviews.first { $0.isKind(of: borderClass) && $0.frame == pane.frame && !$0.isHidden }
        guard border?.layer?.mask == nil else { return nil }
        self.pane = pane
        self.border = border
        indicator = view
        swipe = sample
        let dark = root.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        bubble = RTPatchOn("swipeGlass") ? Bubble(forward: sample.forward, scale: scale) : nil
        super.init()

        // Radian cuts the page out of its backdrop too. Extend just this patch of
        // material under the opening without replacing the browser's own mask.
        if let frameClass = RTClass(RTRadianFrame), let materialClass = RTClass(RTRadianMaterial),
           let frame = root.subviews.first(where: { $0.isKind(of: frameClass) }),
           let material = frame.subviews.flatMap(\.subviews).first(where: { $0.isKind(of: materialClass) && !$0.isHidden }),
           let mask = material.layer?.mask as? CAShapeLayer, mask.fillRule == .evenOdd, mask.frame == material.bounds {
            self.material = material
            backing.backgroundColor = NSColor.black.cgColor
            mask.addSublayer(backing)

            // Radian cuts the pane out of the space's colour layers too.
            // Extend each fill under the opening within its own blending group.
            for section in frame.subviews {
                for case let wash as CAShapeLayer in section.layer?.sublayers ?? [] {
                    guard wash.fillRule == .evenOdd, wash.frame == section.bounds,
                          let color = wash.fillColor, let path = wash.path else { continue }
                    let x = sample.forward ? pane.bounds.maxX : pane.bounds.minX
                    func painted(_ offset: CGFloat) -> Bool {
                        let point = CGPoint(x: x + (sample.forward ? -offset : offset), y: pane.bounds.midY)
                        return path.contains(wash.convert(point, from: page), using: .evenOdd)
                    }
                    guard painted(-2), !painted(2) else { continue }
                    let tint = CALayer()
                    tint.backgroundColor = color
                    wash.addSublayer(tint)
                    tints.append(tint)
                }
            }
        }

        // Keep the page opening and the border independent. The native hairline
        // sits just outside the pane, so cutting both to its bounds would erase it.
        for mask in [pageMask, borderMask] {
            mask.fillRule = .evenOdd
            mask.contentsScale = view.window?.backingScaleFactor ?? 2
        }
        page.mask = pageMask
        border?.layer?.mask = borderMask
        native.mask = cover
        surface.anchorPoint = .zero
        surface.bounds = CGRect(x: 0, y: -60, width: 108, height: 120)
        surface.masksToBounds = true
        for shape in [rim, arrow, lens] {
            shape.contentsScale = view.window?.backingScaleFactor ?? 2
            shape.fillColor = nil
            shape.lineJoin = .round
            shape.lineCap = .round
        }
        arrow.lineWidth = 2.55
        arrow.strokeColor = dark ? NSColor.white.cgColor : NSColor.black.cgColor
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 3.5, y: -7))
        path.addLine(to: CGPoint(x: -3.5, y: 0))
        path.addLine(to: CGPoint(x: 3.5, y: 7))
        arrow.path = path
        // AppKit can reorder the backing layers when the sidebar changes.
        if let bubble {
            arrow.shadowColor = dark ? NSColor.black.cgColor : NSColor.white.cgColor
            arrow.shadowOpacity = 0.36
            arrow.shadowOffset = CGSize(width: 0, height: 1)
            arrow.shadowRadius = 1.6
            // Crossfade at the join only. Keep some of the actual space behind
            // the page all the way through separation, even under the far rim.
            // Regular glass diffuses more of the background than clear glass.
            for fade in [transition, backdrop] {
                fade.colors = [0, 0.035, 0.5, 0.965, 1].map { NSColor.black.withAlphaComponent($0).cgColor }
                fade.locations = [0, 0.15, 0.5, 0.85, 1]
                let start: CGFloat = fade === transition ? 0.055 : 0
                fade.startPoint = CGPoint(x: sample.forward ? 1 - start : start, y: 0.5)
                let span: CGFloat = fade === transition ? 0.24 : 0.47
                fade.endPoint = CGPoint(x: sample.forward ? 1 - span : span, y: 0.5)
            }
            bubble.layer?.mask = transition
            backdrop.opacity = bubble.clear ? 0.48 : 0.38
            pageMask.addSublayer(backdrop)
            bubble.alphaValue = 0
            root.addSubview(bubble, positioned: .above, relativeTo: pane)
            bubble.layer?.zPosition = 1
        } else {
            // A hard cut at x = 0 would leave a straight seam in the translucent frame.
            let blend = CAGradientLayer()
            blend.frame = surface.bounds
            blend.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
            blend.startPoint = CGPoint(x: 0, y: 0.5)
            blend.endPoint = CGPoint(x: 0.14, y: 0.5)
            surface.mask = blend

            surface.addSublayer(rim)
            surface.addSublayer(sheen)
            sheen.frame = surface.bounds
            sheen.mask = lens
            lens.frame = sheen.bounds
            lens.bounds = surface.bounds
            lens.fillColor = NSColor.black.cgColor
            sheen.colors = [0.27, 0.035, 0, 0.10].map { NSColor.white.withAlphaComponent($0).cgColor }
            sheen.locations = [0, 0.37, 0.76, 1]
            sheen.startPoint = CGPoint(x: 0.55, y: 0.31)
            sheen.endPoint = CGPoint(x: 0.44, y: 0.69)
            rim.lineWidth = 0.8
            rim.strokeColor = NSColor.white.withAlphaComponent(0.35).cgColor
            rim.fillColor = NSColor.white.withAlphaComponent(0.035).cgColor
            rim.shadowColor = NSColor.black.cgColor
            rim.shadowRadius = 5
            rim.shadowOffset = CGSize(width: 1, height: 2)
            rim.shadowOpacity = 0.14
        }
        surface.addSublayer(arrow)

        // Continue the pane's own stroke around the moving contour.
        let paint = border?.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first
        edge.strokeColor = (paint?.colors as? [CGColor])?.first ?? (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.1).cgColor
        edge.lineWidth = ((paint?.mask as? CAShapeLayer)?.lineWidth ?? 0.5) / scale
        edge.fillColor = nil
        edge.contentsScale = (view.window?.backingScaleFactor ?? 2) * scale
        edge.lineCap = .round
        surface.addSublayer(edge)
        surface.zPosition = 2
        host.addSublayer(surface)
        objc_setAssociatedObject(view, &Self.key, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private func track(_ next: Swipe) {
        let now = CACurrentMediaTime()
        if now - last > 0.09 {
            speed = 0
        } else if !next.completing, now > last {
            let velocity = abs(next.progress - swipe.progress) / (now - last)
            speed = 0.65 * speed + 0.35 * min(1, velocity / 9)
        }
        last = now
        if next.selected != swipe.selected || next.completing != swipe.completing || (next.selected && start == 0) {
            start = now
            fromSplit = split
        }
        swipe = next
        draw(now)
    }

    @objc private func tick(_ sender: CADisplayLink) { draw(CACurrentMediaTime()) }

    private func draw(_ now: CFTimeInterval) {
        guard let view = indicator, let pane, let page = pane.layer, let root = pane.superview,
              page.mask === pageMask, view.layer?.mask === cover, view.window != nil,
              surface.superlayer === root.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            link?.invalidate()
            if let indicator { Self.restore(indicator) }
            return
        }
        let elapsed = now - start
        var progress = swipe.progress
        var exit: CGFloat = 0
        var moving = false
        if swipe.completing {
            let t = min(1, elapsed / (0.22 - speed * 0.055))
            moving = t < 1
            if swipe.selected {
                split = 1 - (1 - fromSplit) * pow(max(0, 1 - 4 * t), 2)
                exit = t * t * (3 - 2 * t)
            } else {
                split = fromSplit * max(0, 1 - 5 * t)
                progress = min(1.25, progress) * pow(1 - t, 2)
            }
        } else if swipe.selected {
            let t = min(1, elapsed / 0.25)
            split = 1 - (1 - fromSplit) * exp(-6 * t) * cos(9 * t)
            moving = t < 1
            if !moving { split = 1 }
        } else {
            split = fromSplit * max(0, 1 - elapsed / 0.06)
            moving = split > 0
        }

        // Don't leave an island behind on a fast reversal across the threshold.
        if split > 0 && progress < 1 {
            split *= max(0, 1 - (1 - progress) * 6)
        }
        render(Drop(progress: progress, separation: split, exit: exit), in: pane, view: view, root: root,
               brightness: min(1, progress * 5) * (1 - exit))
        if moving && link == nil {
            link = view.displayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        } else if !moving {
            link?.invalidate()
            link = nil
        }
    }

    private func render(_ drop: Drop, in pane: NSView, view: NSView, root: NSView, brightness: CGFloat) {
        let y = pane.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), from: view).y
        let x = swipe.forward ? pane.bounds.width : 0
        let sign: CGFloat = swipe.forward ? -1 : 1
        let transform = CGAffineTransform(translationX: x, y: y).scaledBy(x: sign * scale, y: scale)
        let mask = CGMutablePath()
        mask.addRect(pane.bounds)
        mask.addPath(drop.contour, transform: transform)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let strip = surface.bounds.applying(transform)
        if let material {
            backing.frame = material.convert(strip, from: pane)
        }
        for tint in tints {
            if let wash = tint.superlayer { tint.frame = wash.convert(strip, from: pane.layer) }
        }
        pageMask.frame = pane.bounds
        pageMask.path = mask
        // The border is half a point outside the pane. Hide just the segment
        // between the two tangents, then route the stroke through the drop.
        let cutout = CGMutablePath()
        borderMask.frame = pane.bounds.insetBy(dx: -1, dy: -1)
        cutout.addRect(borderMask.bounds)
        if drop.shoulder > 0 {
            let h = scale * drop.shoulder
            cutout.addRect(CGRect(x: x, y: y + 1 - h, width: 2, height: 2 * h))
        }
        borderMask.path = cutout
        edge.path = drop.contour
        surface.position = root.convert(CGPoint(x: x, y: y + surface.bounds.minY * scale), from: pane)
        surface.setAffineTransform(CGAffineTransform(scaleX: sign * scale, y: scale))
        if let bubble {
            backdrop.frame = strip
            transition.frame = CGRect(origin: .zero, size: strip.size)
            bubble.update(frame: root.convert(strip, from: pane), drop: drop, brightness: brightness)
        } else {
            lens.path = drop.contour
            sheen.opacity = Float(brightness)
            rim.path = drop.contour
            rim.shadowPath = drop.contour
            rim.opacity = Float(brightness)
        }
        arrow.position = CGPoint(x: drop.center - 1, y: 0)
        arrow.opacity = Float(drop.ink * (0.7 + 0.3 * min(1, split)))
        arrow.setAffineTransform(CGAffineTransform(scaleX: drop.radius / 22, y: drop.radius / 22))
        CATransaction.commit()
    }

    @objc static func verify(_ view: NSView, enabled: Bool) -> Bool {
        guard let notices = view.superview,
              Mirror(reflecting: notices).children.contains(where: { $0.label == "swipeState" }) else { return false }
        guard let drop = current(view) else { return true }
        return enabled && !view.isHidden && view.layer?.mask === drop.cover && drop.pane?.layer?.mask === drop.pageMask
    }
}
