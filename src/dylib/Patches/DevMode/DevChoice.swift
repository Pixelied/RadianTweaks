import SwiftUI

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
        // Use the system material for the backdrop. Putting the text behind
        // clear glass mirrors entire glyphs on a 26 pt strip. Instead bend
        // just the button's monochrome ink along the moving glass contour.
        var lens: CGRect = .null
        var curvature: CGFloat = 0
        var amount: CGFloat = 0

        override func draw(_ dirtyRect:NSRect) {
            guard amount > 0, lens.intersects(bounds), let output = NSGraphicsContext.current?.cgContext else {
                super.draw(dirtyRect)
                return
            }
            let scale = window?.backingScaleFactor ?? 2
            let w = Int(ceil(bounds.width*scale)), h = Int(ceil(bounds.height*scale))
            guard w > 1, h > 1,
                  let ink = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
                  let pixels = ink.data?.assumingMemoryBound(to:UInt8.self),
                  let image = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
                  let rgba = image.data?.assumingMemoryBound(to:UInt8.self)
            else { super.draw(dirtyRect); return }
            ink.scaleBy(x:scale,y:scale)
            if isFlipped { ink.translateBy(x:0,y:bounds.height); ink.scaleBy(x:1,y:-1) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext:ink,flipped:isFlipped)
            super.draw(bounds)
            NSGraphicsContext.restoreGraphicsState()

            let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            let r = min(curvature,lens.height/2)
            let flat = lens.width/2-r
            let cx = lens.midX*scale
            let gain = amount*scale
            func alpha(_ x:CGFloat,_ y:CGFloat) -> CGFloat {
                guard x >= 0, y >= 0, x < CGFloat(w-1), y < CGFloat(h-1) else { return 0 }
                let i = 4*(Int(y)*w+Int(x))
                let dx = x-CGFloat(Int(x)), dy = y-CGFloat(Int(y))
                func weight(_ offset:Int) -> CGFloat {
                    dark ? CGFloat(pixels[offset]) : max(0,CGFloat(pixels[offset+3])-CGFloat(pixels[offset]))
                }
                let t = weight(i)*(1-dx) + weight(i+4)*dx
                let b = weight(i+w*4)*(1-dx) + weight(i+w*4+4)*dx
                return t*(1-dy)+b*dy
            }
            for row in 0..<h {
                let y = CGFloat(row)
                let dy = (y+0.5-CGFloat(h)/2)/scale
                let ny = max(0,abs(dy)-lens.height/2+r)
                for col in 0..<w {
                    let i = row*w+col
                    let x = CGFloat(col)
                    let dx = (x+0.5-cx)/scale
                    let nx = max(0,abs(dx)-flat)
                    let distance = (nx*nx+ny*ny).squareRoot()
                    let depth = r-distance
                    let dst = rgba.advanced(by:4*i)
                    if depth <= 0 {
                        dst.update(from:pixels.advanced(by:i*4),count:4)
                        continue
                    }
                    // Mild center magnification. Dispersion is confined to
                    // the last few points along the rounded leading edges.
                    let edge = max(0,1-depth/6)
                    let bend = edge*edge*gain/max(1,distance)
                    let sx = nx*(dx<0 ? -bend : bend)
                    let sy = ny*(dy<0 ? -bend : bend)
                    let u = x-dx*0.035*gain-2.25*sx
                    let v = y-dy*0.045*gain-2.25*sy
                    let red = alpha(u-0.82*sx,v-0.82*sy)
                    let green = alpha(u,v)
                    let blue = alpha(u+0.82*sx,v+0.82*sy)
                    let a = max(red,green,blue)
                    let tint = 1 - 0.16*amount
                    dst[0] = UInt8((dark ? red : a-red) * tint)
                    dst[1] = UInt8((dark ? green : a-green) * tint)
                    dst[2] = UInt8((dark ? blue : a-blue) * tint)
                    dst[3] = UInt8(a * tint)
                }
            }
            guard let result = image.makeImage() else { super.draw(dirtyRect);return }
            output.saveGState()
            if isFlipped { output.translateBy(x:0,y:bounds.height); output.scaleBy(x:1,y:-1) }
            output.draw(result,in:bounds)
            output.restoreGState()
        }

        override func mouseDown(with event:NSEvent) { (superview as? DevChoice)?.begin(self,event) }
        override func mouseDragged(with event:NSEvent) { (superview as? DevChoice)?.move(event) }
        override func mouseUp(with event:NSEvent) { (superview as? DevChoice)?.end(event) }
    }
    private var radius: CGFloat { equalWidths ? 8 : DevStrip.radius }
    private let resting = NSView()
    private let glass = NSGlassEffectView()
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var target = CGRect.zero
    private var center = CGFloat.zero, speed = CGFloat.zero
    private var lift = CGFloat.zero, liftSpeed = CGFloat.zero
    private var width = CGFloat.zero, widthSpeed = CGFloat.zero
    private let equalWidths:Bool
    private var grab:CGFloat?
    private var preview:Int?
    private var icons:[NSImage?] = []
    private var buttons: [Option] = []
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
        glass.style = .clear
        glass.cornerRadius = radius
        glass.effectIsInteractive = DevMotion.enabled
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.16)
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = CGSize(width:0,height:-2)
        glass.shadow = shadow
        glass.setAccessibilityElement(false)
        clipsToBounds = false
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
        if grab == nil, buttons.indices.contains(current), target != buttons[current].frame {
            aim(at:buttons[current].frame, animated:false)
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
        grab = point.x-button.frame.midX
        preview = button.tag
        tint(button.tag)
        glass.effectIsInteractive = DevMotion.enabled
        aim(at:button.frame)
    }
    private func move(_ event:NSEvent) {
        guard let grab else { return }
        let point = convert(event.locationInWindow,from:nil)
        let candidate = index(at:point.x)
        if candidate != preview { preview = candidate; tint(candidate) }
        // Preserve the grab offset. Blend widths when moving between unequal labels.
        let x = point.x-grab
        let right = buttons.firstIndex { $0.frame.midX >= x } ?? buttons.count-1
        let b = buttons[right].frame
        let a = buttons[max(0,right-1)].frame
        let t = min(1,max(0,(x-a.midX)/max(1,b.midX-a.midX)))
        let frame = CGRect(x:a.minX+(b.minX-a.minX)*t,y:0,
                           width:a.width+(b.width-a.width)*t,height:bounds.height)
        let over = x-frame.midX
        aim(at:frame.offsetBy(dx:2*over/(abs(over)+10),dy:0))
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
        aim(at:buttons[index].frame)
    }

    // A single interruptible motion drives the resting fill and the lens.
    // Retargeting while settling keeps both position and velocity continuous.
    private func aim(at frame:CGRect, animated:Bool = true) {
        target = frame
        guard animated, DevMotion.enabled, window != nil, !isHiddenOrHasHiddenAncestor else {
            settle()
            return
        }
        guard link == nil else { return }
        lastTick = CACurrentMediaTime()
        let clock = displayLink(target:self,selector:#selector(tick(_:)))
        link = clock
        clock.add(to:.main,forMode:.common)
    }
    private func settle() {
        link?.invalidate()
        link = nil
        center = target.midX
        width = target.width
        lift = grab == nil || !DevMotion.enabled ? 0 : 1
        speed = 0
        widthSpeed = 0
        liftSpeed = 0
        drawIndicator()
    }
    @objc private func tick(_ clock:CADisplayLink) {
        let now = clock.targetTimestamp
        let dt = min(0.05,max(0,now-lastTick))
        lastTick = now
        let held = grab != nil
        let motion = Spring(duration:held ? 0.12 : 0.26,bounce:held ? 0 : 0.06)
        motion.update(value:&center,velocity:&speed,target:target.midX,deltaTime:dt)
        motion.update(value:&width,velocity:&widthSpeed,target:target.width,deltaTime:dt)
        let height:CGFloat = held ? 1 : 0
        Spring(duration:held ? 0.25 : 0.32,bounce:held ? 0.12 : 0)
            .update(value:&lift,velocity:&liftSpeed,target:height,deltaTime:dt)
        if abs(center-target.midX)<0.04 && abs(speed)<0.5 &&
           abs(width-target.width)<0.04 && abs(widthSpeed)<0.5 &&
           abs(lift-height)<0.002 && abs(liftSpeed)<0.08 {
            settle()
        } else { drawIndicator() }
    }
    private func drawIndicator() {
        let phase = min(1,max(0,lift))
        let stretch = min(5,abs(speed)*0.011)*phase
        let base = CGRect(x:center-width/2,y:0,width:width,height:bounds.height)
        // Floating strips have only four points between the button and
        // their glass mask. Keep a two-point reveal even on a fast flick.
        let rise = equalWidths ? 4*lift : 2*phase
        var rect = base.insetBy(dx:-(equalWidths ? 3 : 2)*lift-stretch,dy:-rise+stretch*0.22)
        if !equalWidths {
            let limit = bounds.insetBy(dx:-2,dy:-2)
            let left = max(limit.minX,rect.minX)
            rect = CGRect(x:left,y:rect.minY,width:max(0,min(limit.maxX,rect.maxX)-left),height:rect.height)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass.cornerRadius = radius + (equalWidths ? 8 : 4)*lift
        glass.frame = rect
        resting.frame = rect
        resting.layer?.cornerRadius = glass.cornerRadius
        resting.alphaValue = 1-0.73*phase
        glass.alphaValue = phase
        for button in buttons {
            // Skip the empty padding when a lifted lens barely overlaps its neighbors.
            let affected = phase > 0 && button.frame.insetBy(dx:3,dy:0).intersects(rect)
            if affected || button.amount > 0 {
                button.lens = rect.offsetBy(dx:-button.frame.minX,dy:0)
                button.curvature = glass.cornerRadius
                button.amount = affected ? phase : 0
                button.needsDisplay = true
            }
        }
        CATransaction.commit()
    }
    @objc private func cancelTracking(_ note:Notification) { finish() }
    override func viewDidHide() {
        finish()
        settle()
        super.viewDidHide()
    }
    override func viewWillMove(toWindow newWindow:NSWindow?) {
        finish()
        settle()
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
        aim(at:buttons[current].frame)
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
        aim(at:buttons[index].frame,animated:animate)
    }
}
