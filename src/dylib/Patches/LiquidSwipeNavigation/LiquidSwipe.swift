import AppKit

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

/// Decoration only. Do not intercept page input or swipe events.
private final class Bubble: NSView {
    private let glass = NSGlassEffectView()
    private let shape = CAShapeLayer()
    private let fade = CAGradientLayer()
    private let forward: Bool

    // Keep AppKit's rectangular boundary outside the entire moving contour.
    // The neck, tip and detached drop all sample the same sheet of glass.
    init(forward: Bool, dark: Bool, scale: CGFloat) {
        self.forward = forward
        super.init(frame: .zero)
        wantsLayer = true
        let clear = RTPatchOn("swipeClear") && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        glass.style = clear ? .clear : .regular
        if clear {
            glass.tintColor = (dark ? NSColor.black : NSColor.white).withAlphaComponent(0.13)
        }
        glass.contentView = NSView()
        addSubview(glass)
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        fade.startPoint = CGPoint(x: forward ? 1 : 0, y: 0.5)
        fade.endPoint = CGPoint(x: forward ? 0.78 : 0.22, y: 0.5)
        shape.anchorPoint = .zero
        shape.setAffineTransform(CGAffineTransform(scaleX: forward ? -scale : scale, y: scale))
        fade.mask = shape
        layer?.mask = fade
    }

    required init?(coder: NSCoder) { nil }

    func update(frame rect: CGRect, path: CGPath, brightness: CGFloat) {
        if frame != rect { frame = rect }
        if fade.bounds.size != bounds.size {
            fade.frame = bounds
            shape.position = CGPoint(x: forward ? bounds.maxX : 0, y: bounds.midY)
            glass.frame = bounds.insetBy(dx: -20, dy: -20)
        }
        shape.contentsScale = window?.backingScaleFactor ?? 2
        shape.path = path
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
    private let reveal = CAGradientLayer()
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
        bubble = RTPatchOn("swipeGlass") ? Bubble(forward: sample.forward, dark: dark, scale: scale) : nil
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
        }

        // Reveal the actual space behind the page. Both masks use the same contour,
        // so the hairline around the pane breaks exactly where the glass joins it.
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
        // A hard cut at x = 0 would leave a straight seam in the translucent frame.
        let blend = CAGradientLayer()
        blend.frame = surface.bounds
        blend.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        blend.startPoint = CGPoint(x: 0, y: 0.5)
        blend.endPoint = CGPoint(x: 0.14, y: 0.5)
        surface.mask = blend

        for shape in [rim, arrow, lens] {
            shape.contentsScale = view.window?.backingScaleFactor ?? 2
            shape.fillColor = nil
            shape.lineJoin = .round
            shape.lineCap = .round
        }
        surface.addSublayer(rim)
        surface.addSublayer(sheen)
        surface.addSublayer(arrow)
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
            // Let the space colour flow into the neck; ease in the webpage
            // beneath the tip as it moves out over the page.
            reveal.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
            reveal.startPoint = CGPoint(x: sample.forward ? 1 : 0, y: 0.5)
            reveal.endPoint = CGPoint(x: sample.forward ? 0.47 : 0.53, y: 0.5)
            pageMask.addSublayer(reveal)
            bubble.alphaValue = 0
            rim.lineWidth = 0.55
            rim.strokeColor = NSColor.white.withAlphaComponent(0.48).cgColor
            rim.shadowRadius = 3.5
            rim.shadowOpacity = 0.105
            root.addSubview(bubble, positioned: .above, relativeTo: pane)
            bubble.layer?.zPosition = 1
        }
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
        for layer in [pageMask, borderMask] {
            layer.frame = pane.bounds
            layer.path = mask
        }
        surface.position = root.convert(CGPoint(x: x, y: y + surface.bounds.minY * scale), from: pane)
        surface.setAffineTransform(CGAffineTransform(scaleX: sign * scale, y: scale))
        if let bubble {
            reveal.frame = strip
            reveal.opacity = Float(0.24 + 0.48 * min(1, max(0, split)))
            bubble.update(frame: root.convert(strip, from: pane), path: drop.contour, brightness: brightness)
        }
        lens.path = drop.contour
        sheen.opacity = Float(brightness) * (bubble == nil ? 1 : 0.65)
        rim.path = drop.contour
        rim.shadowPath = drop.contour
        rim.opacity = Float(brightness)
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
