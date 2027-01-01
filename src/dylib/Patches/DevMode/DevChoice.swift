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
    private let highlight = NSView()
    private let glass = NSGlassEffectView()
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
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = equalWidths ? 8 : DevStrip.radius
        highlight.layer?.cornerCurve = .continuous
        addSubview(highlight)
        glass.style = .regular
        glass.cornerRadius = DevStrip.side/2 + 2
        glass.alphaValue = 0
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
        if grab == nil, buttons.indices.contains(current) { highlight.frame = buttons[current].frame }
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
    private func begin(_ button:NSButton,_ event:NSEvent) {
        guard button.isEnabled else { return }
        let point = convert(event.locationInWindow,from:nil)
        grab = point.x-button.frame.midX
        preview = button.tag
        tint(button.tag)
        glass.frame = button.frame
        let lifted = button.frame.insetBy(dx:-2,dy:-2)
        NSAnimationContext.runAnimationGroup {
            $0.duration = DevMotion.enabled ? 0.11 : 0
            $0.timingFunction = CAMediaTimingFunction(name:.easeOut)
            highlight.animator().alphaValue = 0
            glass.animator().alphaValue = 1
            glass.animator().frame = lifted
        }
    }
    private func move(_ event:NSEvent) {
        guard let grab else { return }
        let point = convert(event.locationInWindow,from:nil)
        let candidate = index(at:point.x)
        if candidate != preview { preview = candidate; tint(candidate) }
        // Track the grab point, including grabs near a segment's edge.
        // Interpolate widths for the unequal Capture and color choices.
        let x = point.x-grab
        let right = buttons.firstIndex { $0.frame.midX >= x } ?? buttons.count-1
        let b = buttons[right].frame
        let a = buttons[max(0,right-1)].frame
        let t = min(1,max(0,(x-a.midX)/max(1,b.midX-a.midX)))
        let frame = CGRect(x:a.minX+(b.minX-a.minX)*t,y:0,
                           width:a.width+(b.width-a.width)*t,height:bounds.height)
        glass.frame = frame.insetBy(dx:-2,dy:-2)
    }
    private func end(_ event:NSEvent) {
        guard grab != nil else { return }
        let point = convert(event.locationInWindow,from:nil)
        let destination = bounds.insetBy(dx:-3,dy:-3).contains(point) ? index(at:point.x) : current
        // Collapse in place. Returning to the previous value here would send
        // the fading glass in the opposite direction from the selected label.
        finish(at:destination)
        if destination != current { changed(destination) }
    }
    private func finish(at destination:Int? = nil) {
        guard grab != nil else { return }
        grab = nil
        preview = nil
        let index = destination ?? current
        tint(index)
        let target = buttons[index].frame
        highlight.frame = glass.frame.insetBy(dx:2,dy:2)
        NSAnimationContext.runAnimationGroup {
            $0.duration = DevMotion.enabled ? 0.15 : 0
            $0.timingFunction = CAMediaTimingFunction(name:.easeOut)
            glass.animator().frame = target
            glass.animator().alphaValue = 0
            highlight.animator().frame = target
            highlight.animator().alphaValue = 1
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
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlight()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateHighlight()
    }
    private func updateHighlight() {
        let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        highlight.layer?.backgroundColor = (dark ? NSColor.white : .black).withAlphaComponent(dark ? 0.17 : 0.09).cgColor
    }
    @objc private func choose(_ sender:NSButton) { changed(sender.tag) }
    // Opening Photo may run a modal picker and then leave the value unchanged.
    func restoreSelection() {
        guard grab == nil else { return }
        tint(current)
        highlight.frame = buttons[current].frame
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
                highlight.animator().frame = rect
            }
        } else { highlight.frame = rect }
    }
}
