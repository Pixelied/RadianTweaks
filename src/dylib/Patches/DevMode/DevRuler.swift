import AppKit

/// Viewport axes stay outside the document. Values are CSS pixels, never Retina pixels.
struct DevRuler {
    struct Pin {
        let bounds: CGRect
        let text: String
        let line: (CGPoint,CGPoint)?
        func matches(_ rect:CGRect,_ segment:(CGPoint,CGPoint)?) -> Bool {
            guard rect == bounds else { return false }
            switch (line,segment) {
            case (nil,nil): return true
            case let (a?,b?): return a == b || (a.0 == b.1 && a.1 == b.0)
            default: return false
            }
        }
    }
    var kept: [Pin] = []
    var line: (CGPoint,CGPoint)?
    var outlining = false
    var measurement: (name:String,names:[String],values:[String])?
    var boxes: [CGRect] = []
    var summary = ""
    var properties: [String] = []
    var note = ""
    var issues = ""
    var expanded = false
    private var lastSnap: CGPoint?
    private var lastTick: CFTimeInterval = 0

    mutating func tick(_ point: CGPoint?, pin: Bool = false) {
        let old = lastSnap
        lastSnap = point
        let now = CACurrentMediaTime()
        guard pin || (point != nil && old != point),
              now-lastTick > (pin ? 0.045 : 0.09) else { return }
        lastTick = now
        NSHapticFeedbackManager.defaultPerformer.perform(pin ? .generic : .alignment, performanceTime: .now)
    }

    func draw(bounds:CGRect, selection:CGRect, scale:CGFloat) {
        let box = selection.intersection(bounds)
        let ink = NSColor.labelColor
        let edge: CGFloat = 18
        let font = NSFont.monospacedDigitSystemFont(ofSize:9,weight:.medium)
        func text(_ string:String,_ p:CGPoint,_ color:NSColor) {
            (string as NSString).draw(at:p,withAttributes:[.font:font,.foregroundColor:color])
        }
        NSColor.systemOrange.withAlphaComponent(0.62).setStroke()
        for r in boxes { NSBezierPath(rect:r).stroke() }
        for pin in kept {
            if pin.matches(selection,line) { continue }
            let r = pin.bounds, value = pin.text
            NSColor.controlAccentColor.setStroke()
            if let line = pin.line {
                let path = NSBezierPath()
                path.move(to:line.0)
                path.line(to:line.1)
                path.lineWidth = 1.5
                path.stroke()
            } else { NSBezierPath(rect:r).stroke() }

            let w = ceil((value as NSString).size(withAttributes:[.font:font]).width)
            guard w+edge+14 <= bounds.width else { continue }
            let p = CGPoint(x:min(bounds.width-w-14,max(edge,r.minX)),
                            y:max(edge,min(bounds.height-17,r.maxY+3)))
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect:CGRect(x:p.x,y:p.y,width:w+10,height:15),xRadius:5,yRadius:5).fill()
            text(value,CGPoint(x:p.x+5,y:p.y+2),.white)
        }
        func axis(_ extent:CGFloat,_ first:CGFloat,_ last:CGFloat) {
            NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
            CGRect(x:0,y:0,width:extent,height:edge).fill()
            if !box.isNull {
                NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
                CGRect(x:first,y:0,width:max(1,last-first),height:edge).fill()
            }
            // Keep major labels roughly 60–130 points apart across page zoom levels.
            let step = [1,2,5,10,20,25,50,100,200,500,1000].first { CGFloat($0)/scale >= 5.5 } ?? 1000
            let ticks = NSBezierPath()
            ticks.move(to:CGPoint(x:0,y:edge))
            ticks.line(to:CGPoint(x:extent,y:edge))
            for i in stride(from:step,through:Int(extent*scale),by:step) {
                let x = (CGFloat(i)/scale).rounded()
                let major = i % (step*10) == 0
                ticks.move(to:CGPoint(x:x,y:edge))
                ticks.line(to:CGPoint(x:x,y:edge-(major ? 7 : (i % (step*5) == 0 ? 5 : 3))))
                if major && x < extent-14 && (box.isNull || min(abs(first-x),abs(last-x)) > 32) {
                    let w = ("\(i)" as NSString).size(withAttributes:[.font:font]).width
                    text("\(i)",CGPoint(x:x-w/2,y:0),.secondaryLabelColor)
                }
            }
            ticks.lineWidth = 0.5
            ink.withAlphaComponent(0.65).setStroke()
            ticks.stroke()
            guard !box.isNull else { return }
            var previous = edge - 2
            let ends = abs(last-first)*scale < 0.1 ? [first] : [first,last]
            for x in ends where x >= 0 && x <= extent {
                let value = (x*scale*10).rounded()/10
                let str = value == value.rounded() ? String(Int(value)) : String(format:"%.1f",value)
                let width = ceil((str as NSString).size(withAttributes:[.font:font]).width)+8
                let left = min(extent-width,max(previous+2,x-width/2))
                guard left >= previous+1 else {continue}
                let rect = CGRect(x:left,y:0,width:width,height:13)
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect:rect,xRadius:6,yRadius:6).fill()
                CGRect(x:x-0.5,y:13,width:1,height:5).fill()
                text(str,CGPoint(x:left+4,y:1),.white)
                previous = rect.maxX
            }
        }
        axis(bounds.width,box.minX,box.maxX)
        NSGraphicsContext.saveGraphicsState()
        let flip = NSAffineTransform()
        flip.translateX(by:edge,yBy:0)
        flip.rotate(byDegrees:90)
        flip.concat()
        axis(bounds.height,box.minY,box.maxY)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
        CGRect(x:0,y:0,width:edge,height:edge).fill()
        text("px",CGPoint(x:3,y:3),.secondaryLabelColor)
    }
}

final class DevRulerHUD: NSGlassEffectView {
    private let status = NSTextField(labelWithString:"")
    private static let css = ["Layout","Type","Padding","Margin","Gap","Motion"]
    private let labels = css.map { NSTextField(labelWithString:$0) }
    private let values = (0..<6).map { _ in NSTextField(labelWithString:"—") }
    private let audit = NSTextField(labelWithString:"")
    private let note = NSTextField(labelWithString:"")
    private let actions = ["Pin","Outlines","Note"].map { NSButton(title:$0,target:nil,action:nil) }
    private var showingCheck = false
    private let toggle = NSButton(), copy = NSButton(), icon = NSImageView()
    private let panel = NSView(), divider = NSView()
    private(set) var target = CGRect.zero
    private var dockTop = false
    weak var owner: DevOverlay?
    override init(frame:CGRect) {
        super.init(frame:frame)
        style = .regular
        tintColor = NSColor(name:nil) { a in
            a.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
                ? NSColor.windowBackgroundColor.withAlphaComponent(0.72) : .white.withAlphaComponent(0.56)
        }
        cornerRadius = 18
        wantsLayer = true
        contentView = panel
        panel.clipsToBounds = true
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.systemGray.withAlphaComponent(0.25).cgColor
        panel.addSubview(divider)
        icon.image = NSImage(systemSymbolName:"ruler",accessibilityDescription:nil)
        icon.contentTintColor = .labelColor
        for b in [copy,toggle] {
            b.target = self
            b.isBordered = false
            b.showsBorderOnlyWhileMouseInside = true
            b.borderShape = .capsule
            b.controlSize = .regular
            b.font = .systemFont(ofSize:12,weight:.medium)
            panel.addSubview(b)
        }
        toggle.action = #selector(expand)
        copy.action = #selector(send)
        copy.image = NSImage(systemSymbolName:"doc.on.doc",accessibilityDescription:"Copy report")
        copy.setAccessibilityLabel("Copy report")
        copy.imagePosition = .imageOnly
        toggle.imagePosition = .imageOnly
        for b in actions + [toggle,copy] {
            b.symbolConfiguration = .init(pointSize:13,weight:.medium)
        }
        status.font = .monospacedDigitSystemFont(ofSize:13,weight:.semibold)
        status.textColor = .labelColor
        // Resolve against the glass view's appearance even when Radian
        // uses a different theme from the rest of the desktop.
        let caption = NSColor(name:nil) { appearance in
            appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
                ? NSColor.white.withAlphaComponent(0.73)
                : NSColor.black.withAlphaComponent(0.63)
        }
        for label in labels {
            label.font = .systemFont(ofSize:12)
            label.textColor = caption
        }
        for field in values + [note] {
            field.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
            field.textColor = .labelColor
        }
        for (i,button) in actions.enumerated() {
            button.target = self
            button.action = #selector(run(_:))
            button.tag = i
            button.image = NSImage(systemSymbolName:["pin","square.dashed","note.text"][i], accessibilityDescription:nil)
            button.imagePosition = .imageOnly
            button.controlSize = .small
            button.isBordered = false
            button.showsBorderOnlyWhileMouseInside = true
            button.borderShape = .capsule
            button.setButtonType(.toggle)
            button.toolTip = ["Pin or release this measurement (⌥S)","Outline visible elements (X)","Add or edit a note (N)"][i]
            panel.addSubview(button)
        }
        audit.font = .systemFont(ofSize:11,weight:.medium)
        audit.textColor = caption
        for field in [status,note,audit] + labels + values {
            field.lineBreakMode = .byTruncatingTail
            panel.addSubview(field)
        }
        panel.addSubview(icon)
    }
    required init?(coder:NSCoder){ nil }
    @objc private func run(_ button:NSButton) {
        switch button.tag {
        case 0: owner?.togglePin()
        case 1: owner?.toggleOutlines()
        default: button.state = .off;owner?.annotate()
        }
    }
    @objc private func expand() { owner?.toggleDetails() }
    @objc private func send() { owner?.copyReport() }
    func update(_ ruler:DevRuler, hint:String, bounds:CGRect, selection:CGRect, pointer:CGPoint) {
        let firstLine = ruler.summary.split(separator:"\n").first.map(String.init)
        let parts = firstLine?.components(separatedBy:"   ") ?? []
        var name = parts.first ?? "Measure"
        var compact = name
        if let m = ruler.measurement {
            compact = m.name == "Rectangle" ? m.values[4].replacingOccurrences(of:" px",with:"")+" × "+m.values[5] : m.name
            name = compact
        } else if parts.count > 1 {
            compact = parts[1]
            name = parts[0]+"   "+compact
        }
        let copied = hint.hasPrefix("Copied")
        let symbol = copied ? "checkmark" : "doc.on.doc"
        if showingCheck != copied {
            showingCheck = copied
            copy.image = NSImage(systemSymbolName:symbol,accessibilityDescription:"Copy report")
            DevMotion.appear(copy)
        }
        if copied { name = hint; compact = "Copied" }
        if hint == "Copy failed" { name = hint; compact = hint }
        if hint.hasPrefix("Click the second") { name = hint; compact = "Pick end" }
        let textWidth = ceil((name as NSString).size(withAttributes:[.font:status.font!]).width)
        let desired = ruler.expanded ? 404 : min(404,max(280,210 + textWidth))
        let width = min(desired,max(0,bounds.width-(bounds.width < 420 ? 32 : 56)))
        let columns = width >= 360 ? 2 : 1
        let shortcuts = width >= 280
        let extra:CGFloat = (ruler.issues.isEmpty ? 0 : 22)+(ruler.note.isEmpty ? 0 : 22)
        let fullHeight = 44 + 20 + CGFloat(6/columns)*24 + extra
        let expanded = ruler.expanded && bounds.height >= fullHeight+68
        let height:CGFloat = expanded ? fullHeight : 44
        isHidden = width < 240 || bounds.height < height+68
        guard !isHidden else { return }
        let x = round((bounds.width-width)/2)
        let bottom = CGRect(x:x,y:bounds.height-height-14,width:width,height:height)
        let top = CGRect(x:x,y:30,width:width,height:height)
        // Move to the other edge only if it clears the target. Avoid chasing
        // the pointer across the page when inspecting a viewport-sized box.
        let focus = selection.intersection(bounds).insetBy(dx:-8,dy:-8)
        if !selection.isNull {
            if bottom.intersects(focus) && !top.intersects(focus) { dockTop = true }
            else if top.intersects(focus) && !bottom.intersects(focus) { dockTop = false }
            else if bottom.contains(pointer) && !top.contains(pointer) { dockTop = true }
            else if top.contains(pointer) && !bottom.contains(pointer) { dockTop = false }
        }
        let next = dockTop ? top : bottom
        if target != next {
            let initial = target.isEmpty
            let switched = !initial && (target.minY < 40) != dockTop
            target = next
            if !initial && !switched && DevMotion.enabled {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    context.timingFunction = CAMediaTimingFunction(controlPoints:0.2,0.88,0.2,1)
                    animator().frame = next
                }
            } else {
                frame = next
                DevMotion.appear(self,lift:dockTop ? -3 : 3)
            }
            let header = height-44
            divider.frame = CGRect(x:16,y:header,width:width-32,height:0.5)
            icon.frame = CGRect(x:14,y:header+12,width:17,height:20)
            toggle.image = NSImage(systemSymbolName:expanded ? "chevron.up" : "chevron.down",accessibilityDescription:nil)
            toggle.setAccessibilityLabel(expanded ? "Collapse details" : "Show details")
            toggle.frame = CGRect(x:width-37,y:header+7,width:30,height:30)
            copy.frame = toggle.frame.offsetBy(dx:-31,dy:0)
            var edge = copy.frame.minX
            for b in actions.reversed() {
                if shortcuts { edge -= 30 }
                b.frame = CGRect(x:edge,y:header+7,width:30,height:30)
            }
            status.frame = CGRect(x:39,y:header+13,width:edge-43,height:18)
        }
        // Compare each axis across a row. For CSS keep related properties
        // together in columns. Switching targets need not resize the panel.
        let header = height-44
        let span = floor((width-32)/CGFloat(columns))
        for i in labels.indices {
            let slot = ruler.measurement != nil && columns == 2 ? [0,3,1,4,2,5][i] : i
            let col = slot/(6/columns)
            let x = 14+CGFloat(col)*(span+8)
            let y = header-28-CGFloat(slot%(6/columns))*24
            labels[i].frame = CGRect(x:x,y:y,width:67,height:17)
            values[i].frame = CGRect(x:x+68,y:y,width:span-78,height:17)
        }
        audit.frame = CGRect(x:14,y:9,width:width-28,height:16)
        note.frame = CGRect(x:14,y:ruler.issues.isEmpty ? 9 : 31,width:width-28,height:16)
        audit.stringValue = ruler.issues.isEmpty ? "" : "Page    "+ruler.issues
        audit.toolTip = audit.stringValue + " · Visible elements with horizontal overflow hidden or clipped"
        audit.isHidden = !expanded || ruler.issues.isEmpty
        for field in labels + values { field.isHidden = !expanded }
        divider.isHidden = !expanded
        let text = (name as NSString).size(withAttributes:[.font:status.font!]).width <= status.frame.width ? name : compact
        if status.stringValue != text { status.stringValue = text }
        actions[0].toolTip = ruler.kept.isEmpty ? "Pin measurement (⌥S)" : "Pin or unpin (⌥S) · \(ruler.kept.count) pinned"
        status.toolTip = (firstLine ?? name)+" · "+hint
        copy.toolTip = "Copy report (⌘C)"
        toggle.isEnabled = bounds.height >= fullHeight+68
        toggle.toolTip = "Toggle details (Space)"
        for (i, value) in values.enumerated() {
            let captions = ruler.measurement?.names ?? Self.css
            if labels[i].stringValue != captions[i] { labels[i].stringValue = captions[i] }
            let data = ruler.measurement?.values ?? ruler.properties
            let text = i < data.count ? data[i] : "—"
            if value.stringValue != text {
                value.stringValue = text
                value.toolTip = text
            }
        }
        for button in actions { button.isHidden = !shortcuts }
        actions[0].isEnabled = !selection.isNull
        let pinned = ruler.kept.contains { $0.matches(selection,ruler.line) }
        actions[0].state = pinned ? .on : .off
        let actionName = pinned ? "Unpin" : "Pin"
        if actions[0].title != actionName { actions[0].title = actionName }
        actions[1].state = ruler.outlining ? .on : .off
        actions[1].contentTintColor = ruler.outlining ? .controlAccentColor : .labelColor
        actions[0].contentTintColor = pinned ? .controlAccentColor : .labelColor
        actions[2].state = ruler.note.isEmpty ? .off : .on
        note.isHidden = !expanded || !shortcuts || ruler.note.isEmpty || note.frame.width < 65
        note.toolTip = ruler.note

        copy.isEnabled = !selection.isNull || !ruler.kept.isEmpty || !ruler.note.isEmpty || !ruler.issues.isEmpty
        if !ruler.note.isEmpty { note.stringValue = "Note   "+ruler.note }
    }
}
