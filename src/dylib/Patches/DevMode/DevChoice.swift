import AppKit

/// Visible buttons share a 26 pt row. The outer curve is the inner
/// curve plus its inset, so both arcs turn around the same centre.
enum DevStrip {
    static let side:CGFloat = 26
    static let inset:CGFloat = 4
    static let height = side + 2*inset
    static let radius:CGFloat = 9
    static let outerRadius = radius + inset
}

/// A text-first choice strip with the same inset selection as Radian's sidebar.
/// Each option remains an AppKit button for focus, VoiceOver and keyboard use.
final class DevChoice: NSView {
    // Keep real buttons for key focus, accessibility presses and actions.
    // Only pointer tracking is shared, so a drag can cross button boundaries.
    private final class Option: NSButton {
        override func mouseDown(with event:NSEvent) { (superview as? DevChoice)?.begin(self,event) }
        override func mouseDragged(with event:NSEvent) { (superview as? DevChoice)?.move(event) }
        override func mouseUp(with event:NSEvent) { (superview as? DevChoice)?.end(event) }
    }
    private var radius: CGFloat { equalWidths ? 8 : DevStrip.radius }
    private let resting = NSView()
    private let glass = NSGlassEffectView()
    private var origin: CGFloat = 0
    private var dragging = false
    private let equalWidths:Bool
    private var grab:CGFloat?
    private var preview:Int?
    private var icons:[NSImage?] = []
    private var buttons: [NSButton] = []
    var changed: (Int) -> Void
    private var current = -1
    private var widths: [CGFloat] = []
    init(_ names:[String], symbols:[String] = [], equalWidths:Bool = false, changed:@escaping (Int) -> Void) {
        precondition(!names.isEmpty)
        self.equalWidths = equalWidths
        self.changed = changed
        super.init(frame:.zero)
        wantsLayer = true
        resting.wantsLayer = true
        resting.layer?.cornerCurve = .continuous
        resting.layer?.cornerRadius = radius
        resting.setAccessibilityElement(false)
        addSubview(resting)
        updateFill()
        // The idle fill is independent of the background sampled by the
        // surrounding glass. Only expose the interactive lens during a drag.
        glass.alphaValue = 0
        glass.style = .regular
        glass.cornerRadius = radius
        glass.effectIsInteractive = DevMotion.enabled
        glass.setAccessibilityElement(false)
        addSubview(glass)
        for (i,name) in names.enumerated() {
            let b = Option(title:name,target:self,action:#selector(choose(_:)))
            b.isBordered = false
            b.font = .systemFont(ofSize:12,weight:.medium)
            b.tag = i
            b.setAccessibilityLabel(name)
            if symbols.indices.contains(i) {
                b.image = NSImage(systemSymbolName:symbols[i], accessibilityDescription:nil)
                b.imagePosition = .imageLeading
                b.imageHugsTitle = true
                b.symbolConfiguration = .init(pointSize:11,weight:.medium)
            }
            b.focusRingType = .exterior
            widths.append(ceil((name as NSString).size(withAttributes:[.font:b.font!]).width) + (b.image == nil ? 18 : 36))
            icons.append(b.image)
            buttons.append(b)
            addSubview(b)
        }
        frame.size = intrinsicContentSize
        if equalWidths { setContentCompressionResistancePriority(.defaultLow,for:.horizontal) }
        select(0)
    }
    required init?(coder:NSCoder) { nil }
    override var intrinsicContentSize:NSSize { NSSize(width:widths.reduce(0,+)+CGFloat(max(0,widths.count-1))*2,height:DevStrip.side) }
    override func layout() {
        super.layout()
        let count = CGFloat(buttons.count)
        let step = (bounds.width + 2) / count
        let symbolsFit = !equalWidths || step - 2 >= (widths.max() ?? 0)
        var x:CGFloat = 0
        for (i,b) in buttons.enumerated() {
            let next = equalWidths ? (step*CGFloat(i+1)).rounded() : x + widths[i] + 2
            b.frame = CGRect(x:x,y:0,width:max(0,next-x-2),height:bounds.height)
            let icon = symbolsFit ? icons[i] : nil
            if b.image !== icon {
                b.image = icon
                b.imagePosition = icon == nil ? .noImage : .imageLeading
            }
            x = next
        }
        if !dragging, buttons.indices.contains(current) {
            resting.frame = buttons[current].frame
        }
    }
    override func hitTest(_ point:NSPoint) -> NSView? {
        guard !isHidden, frame.contains(point) else { return nil }
        // Include the two-point gaps without letting the glass intercept clicks.
        return buttons[index(at:convert(point,from:superview).x)]
    }
    private func index(at x:CGFloat) -> Int {
        buttons.firstIndex { x < $0.frame.maxX + 1 } ?? buttons.count-1
    }
    private func tint(_ value:Int) {
        for button in buttons {
            button.contentTintColor = button.tag == value ? .labelColor : .secondaryLabelColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }
    private func updateFill() {
        let high = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let color = dark ? NSColor.white : NSColor.black
        resting.layer?.backgroundColor = color.withAlphaComponent(high ? 0.25 : dark ? 0.18 : 0.115).cgColor
    }
    private func begin(_ button:NSButton,_ event:NSEvent) {
        guard button.isEnabled else { return }
        let point = convert(event.locationInWindow,from:nil)
        origin = point.x
        grab = point.x-button.frame.midX
        preview = button.tag
        tint(button.tag)
        glass.effectIsInteractive = DevMotion.enabled
    }
    private func move(_ event:NSEvent) {
        guard let grab else { return }
        let point = convert(event.locationInWindow,from:nil)
        guard dragging || abs(point.x-origin) >= 2 else { return }
        let candidate = index(at:point.x)
        if candidate != preview { preview = candidate; tint(candidate) }
        let x = point.x-grab
        let right = buttons.firstIndex { $0.frame.midX >= x } ?? buttons.count-1
        let b = buttons[right].frame
        let a = buttons[max(0,right-1)].frame
        let t = min(1,max(0,(x-a.midX)/max(1,b.midX-a.midX)))
        let frame = CGRect(x:a.minX+(b.minX-a.minX)*t,y:0,
                           width:a.width+(b.width-a.width)*t,height:bounds.height)
        // Stretch between detents, then settle around each label. Resist
        // movement beyond the end buttons without losing the grab point.
        let motion = DevMotion.enabled
        let stretch: CGFloat = motion ? 4*t*(1-t) : 0
        let over = x-frame.midX
        let drift: CGFloat = motion ? 2*over/(abs(over)+9) : 0
        let lift: CGFloat = motion ? 2 : 0
        glass.cornerRadius = radius + lift + 2*stretch
        glass.frame = frame.insetBy(dx:-lift-3*stretch,dy:-lift).offsetBy(dx:drift,dy:0)
        if !dragging {
            dragging = true
            NSAnimationContext.runAnimationGroup {
                $0.duration = motion ? 0.09 : 0
                resting.animator().alphaValue = 0
                glass.animator().alphaValue = 1
            }
        }
    }
    private func end(_ event:NSEvent) {
        guard grab != nil else { return }
        let point = convert(event.locationInWindow,from:nil)
        let destination = bounds.insetBy(dx:-3,dy:-3).contains(point) ? index(at:point.x) : current
        finish(at:destination)
        if destination != current { changed(destination) }
    }
    private func finish(at destination:Int? = nil) {
        guard grab != nil else { return }
        grab = nil
        preview = nil
        let index = destination ?? current
        tint(index)
        guard dragging else { return }
        dragging = false
        let target = buttons[index].frame
        resting.frame = target
        glass.cornerRadius = radius
        NSAnimationContext.runAnimationGroup {
            $0.duration = DevMotion.enabled ? 0.14 : 0
            $0.timingFunction = CAMediaTimingFunction(name:.easeOut)
            glass.animator().frame = target
            glass.animator().alphaValue = 0
            resting.animator().alphaValue = 1
        }
    }
    @objc private func cancelTracking(_ note:Notification) { finish() }
    override func viewDidHide() {
        finish()
        super.viewDidHide()
    }
    override func viewWillMove(toWindow newWindow:NSWindow?) {
        finish()
        NotificationCenter.default.removeObserver(self,name:NSWindow.didResignKeyNotification,object:window)
        super.viewWillMove(toWindow:newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(self,selector:#selector(cancelTracking(_:)),name:NSWindow.didResignKeyNotification,object:newWindow)
        }
    }
    @objc private func choose(_ sender:NSButton) { changed(sender.tag) }
    // Opening Photo may run a modal picker and then leave the value unchanged.
    func restoreSelection() {
        guard grab == nil else { return }
        tint(current)
        resting.frame = buttons[current].frame
    }
    func select(_ index:Int) {
        guard current != index, buttons.indices.contains(index) else { return }
        finish()
        let animate = current >= 0 && window != nil && DevMotion.enabled && !isHidden
        current = index
        tint(index)
        for b in buttons {
            b.setAccessibilityValue(b.tag == index)
        }
        let rect = buttons[index].frame
        if animate {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.16
                $0.timingFunction = CAMediaTimingFunction(name:.easeOut)
                resting.animator().frame = rect
            }
        } else { resting.frame = rect }
    }
}
