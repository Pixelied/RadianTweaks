import AppKit

private final class Preview: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // Build a fresh card for each tab. A missing snapshot or sample takes no space.
    init?(_ details: Details, width: CGFloat) {
        let body = NSView()
        var height: CGFloat = 0
        func line(_ text: String?, size: CGFloat, weight: NSFont.Weight, opacity: CGFloat) {
            guard let text, !text.isEmpty else { return }
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: size, weight: weight)
            label.textColor = .labelColor
            label.alphaValue = opacity
            label.lineBreakMode = .byTruncatingTail
            let h = ceil(label.intrinsicContentSize.height)
            label.frame = NSRect(x: 14, y: height == 0 ? 12 : height + 3, width: width - 28, height: h)
            height = label.frame.maxY
            body.addSubview(label)
        }
        if details.bytes > 0 {
            let used = ByteCountFormatter.string(fromByteCount: details.bytes, countStyle: .memory)
            line("Estimated memory   \(used)", size: 11, weight: .regular, opacity: 0.82)
        }
        line(details.address, size: 12, weight: .regular, opacity: 0.82)
        line(details.title, size: 13, weight: .semibold, opacity: 1)
        if let image = details.image {
            let inset: CGFloat = details.bezel ? 6 : 0
            let photoWidth = width - inset * 2
            let photo = NSView(frame: NSRect(x: inset, y: height > 0 ? height + 10 : inset,
                                             width: photoWidth, height: round(photoWidth * 0.58)))
            photo.wantsLayer = true
            photo.layer?.cornerRadius = 18 - inset
            if !details.bezel && height > 0 {
                photo.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            }
            photo.layer?.cornerCurve = .continuous
            photo.layer?.masksToBounds = true
            photo.layer?.contents = image
            // Keep the page header in view even for a tall window.
            let crop = photo.bounds.height * CGFloat(image.width) / (photo.bounds.width * CGFloat(image.height))
            photo.layer?.contentsRect = CGRect(x: 0, y: max(0, 1 - crop), width: 1, height: min(1, crop))
            photo.layer?.contentsGravity = .resizeAspectFill
            body.addSubview(photo)
            height = photo.frame.maxY + inset
        } else if height > 0 {
            height += 12
        }
        guard height > 0 else { return nil }
        body.frame = NSRect(x: 0, y: 0, width: width, height: height)
        super.init(frame: body.frame)
        if RTPatchOn("previewGlass") {
            let glass = NSGlassEffectView(frame: bounds)
            if RTPatchOn("previewClear") && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                glass.style = .clear
                // Clear glass can sit on a page opposite to the window's
                // appearance. Let AppKit tint its own material for legibility.
                glass.tintColor = NSColor(name: nil) { appearance in
                    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                        ? NSColor.black.withAlphaComponent(0.65) : NSColor.white.withAlphaComponent(0.60)
                }
            } else {
                glass.style = .regular
            }
            glass.cornerRadius = 18
            glass.contentView = body
            addSubview(glass)
        } else {
            let panel = NSVisualEffectView(frame: bounds)
            panel.material = .popover
            panel.blendingMode = .withinWindow
            panel.wantsLayer = true
            panel.layer?.cornerRadius = 18
            panel.layer?.cornerCurve = .continuous
            panel.layer?.masksToBounds = true
            panel.addSubview(body)
            addSubview(panel)
        }
    }

    required init?(coder: NSCoder) { nil }
}

private struct Details: Equatable {
    let title, address: String?
    let bytes: Int64
    let image: CGImage?

    let bezel: Bool

    init(_ tab: Any, in root: NSView) {
        // Each browser window has its own effective shell preferences.
        bezel = Mirror(reflecting: root).descendant("settings", "windowBezel") as? Bool ?? false
        func show(_ key: String) -> Bool { RTPatchOn(key) }
        let fields = Mirror(reflecting: tab)
        let nav = fields.descendant("_navigation").map(Mirror.init(reflecting:))
        let name = fields.descendant("_customTitle", 0) as? String ?? nav?.descendant("title") as? String
        let url = nav?.descendant("url") as? URL
        title = show("previewTitle") ? (name?.isEmpty == false ? name : url?.host ?? "New Tab") : nil
        // Omit credentials, query parameters and fragments.
        if show("previewURL"), let url, let host = url.host, !host.isEmpty {
            let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            address = domain + (url.path == "/" ? "" : url.path)
        } else {
            address = nil
        }
        if url != nil, show("previewThumbnail"), let snapshot = fields.descendant("_snapshot", 0) as AnyObject?,
           CFGetTypeID(snapshot) == CGImage.typeID {
            image = (snapshot as! CGImage)
        } else {
            image = nil
        }
        // A blank start page can have a prewarmed renderer, even with no website.
        if show("previewMemory"), url != nil, fields.descendant("_state").map({ "\($0)" }) == "ready",
           let container = fields.descendant("_session", 0, "container") as? NSView {
            bytes = RTPreviewMemory(container)
        } else {
            bytes = 0
        }
    }
}

@objc(RTTabPreviews) final class TabPreviews: NSResponder {
    private static let owner = TabPreviews()
    private static let rows = NSMapTable<NSTrackingArea, NSView>.weakToWeakObjects()
    private var lastExit: TimeInterval = 0
    private weak var row: NSView?
    private var area: NSTrackingArea?
    private var preview: Preview?
    private var details: Details?
    private var timer: Timer?
    private var monitor: Any?

    private static func area(in row: NSView) -> NSTrackingArea? {
        row.trackingAreas.first { $0.owner as AnyObject? === owner }
    }

    @objc static func tracking(_ row: NSView) -> Bool { area(in: row) != nil }

    @objc static func track(_ row: NSView, enabled: Bool) {
        if let old = area(in: row) {
            if enabled && old.rect == row.bounds { return }
            if owner.area === old { dismiss() }
            rows.removeObject(forKey: old)
            row.removeTrackingArea(old)
        }
        if enabled && !row.bounds.isEmpty {
            let area = NSTrackingArea(rect: row.bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                      owner: owner, userInfo: nil)
            rows.setObject(row, forKey: area)
            row.addTrackingArea(area)
        }
    }

    @objc static func dismiss() { owner.close() }

    @objc private func close() {
        timer?.invalidate()
        timer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NotificationCenter.default.removeObserver(self)
        preview?.removeFromSuperview()
        preview = nil
        details = nil
        area = nil
        row = nil
        RTEndPreviewMemory()
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === area {
            if preview != nil { lastExit = event.timestamp }
            close()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        let switching = preview != nil || event.timestamp - lastExit < 0.12
        close()
        guard NSEvent.pressedMouseButtons == 0, let area = event.trackingArea,
              let row = Self.rows.object(forKey: area),
              let window = row.window, window.isKeyWindow, row.bounds.contains(row.convert(event.locationInWindow, from: nil)) else { return }
        self.area = area
        self.row = row
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification, NSWindow.didResizeNotification] {
            center.addObserver(self, selector: #selector(close), name: name, object: window)
        }
        center.addObserver(self, selector: #selector(close), name: NSApplication.didResignActiveNotification, object: nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .keyDown, .scrollWheel]) { [weak self] event in
            self?.close()
            return event
        }
        timer = Timer.scheduledTimer(withTimeInterval: switching ? 0.06 : 0.32, repeats: false) { [weak self] _ in
            self?.refresh()
        }
    }

    private func refresh() {
        guard let row, !row.isHiddenOrHasHiddenAncestor, !row.visibleRect.isEmpty,
              let root = row.window?.contentView, let tab = Mirror(reflecting: row).descendant("tab", 0) else { return close() }
        let next = Details(tab, in: root)
        if next != details {
            let first = preview == nil
            preview?.removeFromSuperview()
            preview = nil
            details = next
            let anchor = root.convert(row.bounds, from: row)
            let right = anchor.midX < root.bounds.midX
            let space = right ? root.bounds.maxX - anchor.maxX : anchor.minX - root.bounds.minX
            guard space >= 166 else { return close() }
            if let card = Preview(next, width: min(space - 26, 272)) {
                let x = right ? anchor.maxX + 14 : anchor.minX - 14 - card.frame.width
                let y = max(12, min(root.bounds.height - card.frame.height - 12, anchor.midY - card.frame.height / 2))
                card.setFrameOrigin(NSPoint(x: x, y: round(y)))
                preview = card
                root.addSubview(card, positioned: .above, relativeTo: nil)
                if first && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    card.alphaValue = 0
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.14
                        card.animator().alphaValue = 1
                    }
                }
            }
        }
        let waiting = next.bytes == 0 && RTPatchOn("previewMemory") && next.address != nil
        timer = Timer.scheduledTimer(withTimeInterval: waiting ? 0.5 : 1.5, repeats: false) { [weak self] _ in
            self?.refresh()
        }
    }
}
