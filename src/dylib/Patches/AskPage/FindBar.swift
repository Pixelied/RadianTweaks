import AppKit
import FoundationModels

/// Snapshot the tab owned by this particular find bar, including the document
/// generation so a reload of the same URL also cancels a pending answer.
struct FindRequest: Equatable {
    let query: String
    let identifier: Int
    let container: NSView
    let url: URL
    let generation: AnyHashable

    init?(tab: Any, input: String) {
        guard child(tab, "_findIsVisible") as? Bool == true,
              let query = child(tab, "_findQuery") as? String, query == input,
              !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let result = child(tab, "_findResult"),
              child(result, "isFinal") as? Bool == true,
              child(result, "count") as? Int == 0,
              let identifier = child(result, "identifier") as? Int,
              let next = child(tab, "_nextFindIdentifier") as? Int, next > 1, identifier == next - 1,
              let navigation = child(tab, "_navigation"),
              child(navigation, "isLoading") as? Bool == false,
              let url = child(navigation, "url") as? URL,
              let session = child(tab, "_session"),
              let generation = child(session, "contentGeneration") as? AnyHashable,
              let container = child(session, "container") as? NSView else { return nil }
        self.query = query
        self.identifier = identifier
        self.container = container
        self.url = url
        self.generation = generation
    }
}

/// Draw inside the existing glass, preserving NSButton keyboard and accessibility behavior.
private final class FindAction: NSButton {
    private var tracking: NSTrackingArea?
    private var hovering = false { didSet { needsDisplay = true } }
    private weak var field: NSTextField?

    func configure(field: NSTextField, symbol: String? = nil) {
        self.field = field
        isBordered = false
        focusRingType = .none
        font = field.font ?? .systemFont(ofSize: 13)
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
            imagePosition = .imageLeading
        }
        setAccessibilityLabel(title)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        if let window { hovering = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        let ink = field?.textColor ?? .labelColor
        // Match ShellToolbarButton's hover capsule and press/disabled opacity.
        let active = (hovering || isHighlighted) && isEnabled
        if image == nil || active {
            ink.withAlphaComponent(active ? 0.09 : 0.05).setFill()
            let radius = bounds.height / 2
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
        let opacity: CGFloat = !isEnabled ? 0.35 : isHighlighted ? 0.8 : 1
        let color = ink.withAlphaComponent(0.85 * opacity)
        let attributes: [NSAttributedString.Key: Any] = [.font: font ?? .systemFont(ofSize: 13), .foregroundColor: color]
        let size = title.size(withAttributes: attributes)
        let image = bounds.width >= 56 ? self.image : nil
        let icon = image?.size ?? .zero
        let gap: CGFloat = image == nil ? 0 : 4
        let x = (bounds.width - size.width - icon.width - gap) / 2
        if let image {
            let rect = NSRect(x: x, y: (bounds.height - icon.height) / 2, width: icon.width, height: icon.height)
            let symbol = image.withSymbolConfiguration(.init(hierarchicalColor: ink))
            symbol?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.55 * opacity,
                         respectFlipped: true, hints: nil)
        }
        title.draw(at: NSPoint(x: x + icon.width + gap, y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }
}

private final class PassageView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor @objc(RTAskPage) final class AskPage: NSObject {
    private static let bars = NSMapTable<NSView, AskPage>.weakToStrongObjects()
    private weak var bar: NSView?
    private weak var field: NSTextField?
    private weak var previous: NSView?
    private weak var next: NSView?
    private weak var countPill: CALayer?
    private weak var countText: CALayer?
    private var countOpacity: (pill: Float, text: Float)?
    private var originalWidth: CGFloat?
    private var expandedWidth: CGFloat?
    private var timer: Timer?
    // Only a final native miss can establish a prefix. Subsequent edits
    // keep that original prefix, so backspacing within the suffix is cheap.
    private var missedPrefix: String?
    private var reusedIdentifier: Int?
    private var pendingEdit: (previous: FindRequest, input: String)?
    private var candidate: FindRequest?
    private var request: FindRequest?
    private var work: Task<Void, Never>?
    private var source: String?
    private let ask = FindAction(title: "Ask", target: nil, action: #selector(askClicked(_:)))
    private let panel = NSGlassEffectView()
    private let scroll = NSScrollView()
    private let passage = PassageView()
    private let quote = NSTextField(wrappingLabelWithString: "")
    private let rule = NSBox()
    private let answer = NSTextField(wrappingLabelWithString: "")
    private let jump = FindAction(title: "Show on Page", target: nil, action: #selector(showSource(_:)))

    @objc static func observe(_ bar: NSView) {
        guard bar.window != nil, !bar.isHiddenOrHasHiddenAncestor else { return }
        if let controller = bars.object(forKey: bar) {
            // Radian lays out its count and editor again on every search update.
            if controller.ask.superview != nil {
                let value = controller.current()
                controller.adoptCachedResult(value)
                if value == controller.request { controller.layoutAsk() }
                else if controller.pendingEdit == nil && controller.reusedIdentifier == nil { controller.clear() }
            }
            return
        }
        guard let controller = AskPage(bar) else { return }
        bars.setObject(controller, forKey: bar)
        controller.start()
    }

    @objc static func edited(_ bar: NSView) {
        if bars.object(forKey: bar) == nil { observe(bar) }
        guard let controller = bars.object(forKey: bar), let field = controller.field,
              let tab = child(bar, "tab"), let old = child(tab, "_findQuery") as? String,
              let previous = controller.current(input: old),
              !((field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false) else {
            bars.object(forKey: bar)?.clear()
            return
        }
        let input = field.stringValue
        controller.adoptCachedResult(previous)
        let prefix = controller.request == previous ? controller.missedPrefix ?? old : old
        guard input != old, input.hasPrefix(prefix) else {
            controller.clear()
            return
        }
        controller.cancelAnswer()
        controller.missedPrefix = prefix
        controller.pendingEdit = (previous, input)
    }

    // Radian has committed the new query and cleared the old result by the
    // time it dispatches to CEF. Consume the edit once, on that bridge only.
    @objc static func cachedSession(_ bridge: NSObject, text: String, identifier: Int) -> NSObject? {
        for case let controller as AskPage in bars.objectEnumerator()?.allObjects ?? [] {
            guard let edit = controller.pendingEdit, let bar = controller.bar,
                  let tab = child(bar, "tab"), let session = child(tab, "_session") as? NSObject,
                  child(session, "bridge") as? NSObject === bridge else { continue }
            controller.pendingEdit = nil
            guard edit.input == text, controller.field?.stringValue == text,
                  !bar.isHiddenOrHasHiddenAncestor, let window = bar.window,
                  edit.previous.container.window === window,
                  !edit.previous.container.isHiddenOrHasHiddenAncestor,
                  child(tab, "_findIsVisible") as? Bool == true,
                  child(tab, "_findQuery") as? String == text,
                  identifier > 1, identifier < Int.max, edit.previous.identifier == identifier - 1,
                  child(tab, "_nextFindIdentifier") as? Int == identifier + 1,
                  child(session, "container") as? NSView === edit.previous.container,
                  child(session, "contentGeneration") as? AnyHashable == edit.previous.generation,
                  let navigation = child(tab, "_navigation"),
                  child(navigation, "isLoading") as? Bool == false,
                  child(navigation, "url") as? URL == edit.previous.url else {
                controller.clear()
                return nil
            }
            controller.reusedIdentifier = identifier
            return session
        }
        return nil
    }

    private func adoptCachedResult(_ value: FindRequest?) {
        guard let value, reusedIdentifier == value.identifier else { return }
        reusedIdentifier = nil
        candidate = value
        request = value
    }

    @objc static func submit(_ bar: NSView, field: NSControl) -> Bool {
        guard let controller = bars.object(forKey: bar), controller.field === field else { return false }
        controller.adoptCachedResult(controller.current())
        guard controller.ask.superview != nil, controller.current() == controller.request,
              controller.request != nil else { return false }
        controller.submit()
        return true
    }

    @objc static func stop() {
        for case let controller as AskPage in bars.objectEnumerator()?.allObjects ?? [] { controller.reset() }
        bars.removeAllObjects()
    }

    private init?(_ bar: NSView) {
        guard let field = child(bar, "field") as? NSTextField,
              let previous = child(bar, "previous") as? NSView,
              let next = child(bar, "next") as? NSView else { return nil }
        self.bar = bar
        self.field = field
        countPill = child(bar, "countPill") as? CALayer
        countText = child(bar, "countText") as? CALayer
        self.previous = previous
        self.next = next
        super.init()
        ask.target = self
        ask.configure(field: field)
        ask.identifier = NSUserInterfaceItemIdentifier("find-ask")
        ask.toolTip = "No matches. Ask about this page (Return)"
        ask.setAccessibilityHelp(ask.toolTip)
        if let glass = child(bar, "glass") as? NSGlassEffectView {
            panel.style = glass.style
            panel.cornerRadius = glass.cornerRadius
        } else {
            panel.cornerRadius = 18
        }
        let content = NSView()
        panel.contentView = content
        for label in [quote, answer] {
            label.font = field.font ?? .systemFont(ofSize: 13)
            label.isSelectable = true
            label.lineBreakMode = .byWordWrapping
        }
        quote.identifier = NSUserInterfaceItemIdentifier("find-quote")
        quote.setAccessibilityLabel("Page quote")
        rule.boxType = .custom
        rule.borderWidth = 0
        rule.fillColor = .separatorColor
        rule.cornerRadius = 1
        rule.setAccessibilityElement(false)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = passage
        content.addSubview(scroll)
        jump.target = self
        jump.configure(field: field, symbol: "text.magnifyingglass")
        jump.identifier = NSUserInterfaceItemIdentifier("find-source")
        for view in [rule, quote, jump, answer] { passage.addSubview(view) }
    }

    private func start() {
        // A final CEF update need not change the bar's layout. Watch just while
        // Find is visible, without polling the browser or reading page text.
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.refresh()
            }
        }
        refresh()
    }

    private func current(input: String? = nil) -> FindRequest? {
        guard let bar, let window = bar.window, !bar.isHiddenOrHasHiddenAncestor,
              let field, let tab = child(bar, "tab"),
              let value = FindRequest(tab: tab, input: input ?? field.stringValue),
              value.container.window === window, !value.container.isHiddenOrHasHiddenAncestor else { return nil }
        return value
    }

    private func refresh() {
        guard let bar, bar.window != nil, !bar.isHiddenOrHasHiddenAncestor else {
            reset()
            if let bar { Self.bars.removeObject(forKey: bar) }
            return
        }
        let value = current()
        adoptCachedResult(value)
        if value == nil { candidate = nil }
        if request != value {
            // Wait for two consecutive observations. Rapid edits can produce
            // a late final zero just before the new result arrives.
            if candidate != value || value == nil {
                clear()
                candidate = value
                return
            }
            request = value
            missedPrefix = value?.query
        }
        guard value != nil else { return }
        layoutAsk()
        if panel.superview != nil, panel.appearance !== field?.effectiveAppearance {
            panel.appearance = field?.effectiveAppearance
            jump.needsDisplay = true
        }
        if panel.superview != nil { position() }
    }

    // The zero-count badge and disabled arrows are redundant once Ask
    // appears. Leave the native bar, field editor and Done button in place.
    private func layoutAsk() {
        guard let field, let previous, let next, let parent = previous.superview,
              next.superview === parent, field.superview === parent else { return }
        let slot = previous.frame.union(next.frame)
        guard slot.width >= 36 else { return }
        let width = min(slot.width, ceil(ask.title.size(withAttributes: [.font: ask.font ?? NSFont.systemFont(ofSize: 13)]).width) + 20)
        let frame = NSRect(x: slot.maxX - width, y: slot.minY, width: width, height: slot.height)
        if ask.superview == nil {
            previous.isHidden = true
            next.isHidden = true
            parent.addSubview(ask)
        }
        if ask.frame != frame { ask.frame = frame }
        guard countPill != nil, countText != nil else { return }
        setCountVisible(false)
        let available = max(0, frame.minX - field.frame.minX - 8)
        if field.frame.width != expandedWidth { originalWidth = field.frame.width }
        expandedWidth = available
        if field.frame.width != available {
            field.setFrameSize(NSSize(width: available, height: field.frame.height))
        }
    }

    private func setCountVisible(_ visible: Bool) {
        // Leave Radian in control of the layers’ hidden state and original tint.
        guard let countPill, let countText else { return }
        if countOpacity == nil { countOpacity = (countPill.opacity, countText.opacity) }
        guard let saved = countOpacity else { return }
        if visible { countOpacity = nil }
        let pill = visible ? saved.pill : 0
        let text = visible ? saved.text : 0
        guard countPill.opacity != pill || countText.opacity != text else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        countPill.opacity = pill
        countText.opacity = text
        CATransaction.commit()
    }

    private func reset() {
        timer?.invalidate()
        timer = nil
        clear()
    }

    private func cancelAnswer() {
        work?.cancel()
        work = nil
        ask.isEnabled = true
        source = nil
        panel.removeFromSuperview()
        answer.stringValue = ""
        quote.stringValue = ""
        jump.toolTip = nil
    }

    private func clear() {
        cancelAnswer()
        candidate = nil
        request = nil
        missedPrefix = nil
        pendingEdit = nil
        reusedIdentifier = nil
        if ask.superview != nil {
            ask.removeFromSuperview()
            if let originalWidth, let field {
                setCountVisible(true)
                if field.frame.width == expandedWidth {
                    field.setFrameSize(NSSize(width: originalWidth, height: field.frame.height))
                }
                bar?.needsLayout = true
            }
            originalWidth = nil
            expandedWidth = nil
            previous?.isHidden = false
            next?.isHidden = false
        }
    }

    private func display(_ message: String, source: String? = nil) {
        guard let bar, let root = bar.window?.contentView else { return }
        self.source = source
        quote.stringValue = source ?? ""
        quote.isHidden = source == nil
        rule.isHidden = source == nil
        quote.textColor = field?.textColor ?? .labelColor
        quote.alphaValue = 0.82  // a color with alpha would keep the app's appearance, not the page's
        let edges = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let repeated = source?.trimmingCharacters(in: edges).caseInsensitiveCompare(message.trimmingCharacters(in: edges)) == .orderedSame
        answer.stringValue = repeated ? "" : message
        answer.textColor = field?.textColor ?? .labelColor
        jump.title = "Show on Page"
        jump.toolTip = source
        jump.isHidden = source == nil
        panel.appearance = field?.effectiveAppearance ?? bar.effectiveAppearance
        if panel.superview == nil { root.addSubview(panel) }
        position()
        passage.scroll(.zero)
    }

    private func position() {
        guard let bar, let root = panel.superview else { return }
        let rect = bar.convert(bar.bounds, to: root)
        let width = min(rect.width, root.bounds.width - 16)
        guard width > 40 else { return }
        let inner = width - 28
        func labelHeight(_ label: NSTextField, width: CGFloat) -> CGFloat {
            guard !label.stringValue.isEmpty else { return 0 }
            let bounds = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
            return ceil(label.cell?.cellSize(forBounds: bounds).height ?? 16)
        }

        var top: CGFloat = 0
        if !quote.isHidden {
            let indent: CGFloat = 10
            let lines = labelHeight(quote, width: inner - indent)
            quote.frame = NSRect(x: indent, y: 0, width: inner - indent, height: lines)
            jump.frame = NSRect(x: 4, y: lines + 4, width: min(inner - 4, jump.fittingSize.width + 16), height: 24)
            rule.frame = NSRect(x: 0, y: 1, width: 2, height: jump.frame.maxY - 2)
            top = jump.frame.maxY + (answer.stringValue.isEmpty ? 0 : 8)
        }
        answer.frame = NSRect(x: 0, y: top, width: inner, height: labelHeight(answer, width: inner))
        let fullHeight = answer.frame.maxY
        let height = min(fullHeight + 28, max(44, root.bounds.height * 0.65))
        let y = root.isFlipped ? rect.maxY + 4 : rect.minY - height - 4
        panel.frame = NSRect(x: rect.maxX - width, y: y, width: width, height: height)
        scroll.frame = NSRect(x: 14, y: 14, width: inner, height: height - 28)
        passage.frame = NSRect(x: 0, y: 0, width: inner, height: fullHeight)
    }

    // Keep table columns and line breaks intact. Give the model context for
    // "this section" and include text normally absent from body.innerText.
    static let pageText = #"""
    (() => {
        const body = document.body;
        if (!body) return "";
        const chunks = [];
        const add = (text, limit) => {
            if (text?.trim()) chunks.push(text.trim().slice(0, limit));
        };
        const text = body.innerText;
        // A single main article can start hundreds of words after navigation
        // and file lists. Keep its introduction first, without duplicating it
        // or discarding the rest of the page.
        const articles = body.querySelectorAll("article");
        const article = articles.length === 1 ? articles[0].innerText?.trim() : "";
        const start = article && article.length > text.length / 2 ? text.indexOf(article) : -1;
        if (start >= 0) add(article, 2000000);
        if (!text.includes(document.title)) add(document.title, 512);
        const selected = document.getSelection();
        if (selected && !selected.isCollapsed && selected.anchorNode &&
            !selected.anchorNode.parentElement?.closest('input,textarea,[contenteditable]')) {
            add(selected.toString(), 3000);
        }
        const visible = element => element.getClientRects().length && element.checkVisibility({visibilityProperty: true});
        const headings = [...body.querySelectorAll("h1,h2,h3,[role=heading]")].slice(0, 500);
        const heading = headings.filter(h => visible(h) && h.getBoundingClientRect().top <= innerHeight * 0.33).pop();
        if (heading && scrollY > 0) add(heading.innerText, 512);
        if (start < 0) {
            add(text, 2000000);
        } else {
            add(text.slice(0, start), 2000000);
            add(text.slice(start + article.length), 2000000);
        }
        for (const frame of [...body.querySelectorAll("iframe")].slice(0, 12)) {
            if (visible(frame)) add(frame.contentDocument?.body?.innerText, 64000);
        }
        for (const img of [...body.querySelectorAll("img[alt]")].slice(0, 120)) {
            if (visible(img) && img.alt.length > 8 && !text.includes(img.alt)) add(img.alt, 512);
        }
        return chunks.join("\n\n").slice(0, 2000000);
    })()
    """#

    @objc private func askClicked(_ sender: NSButton) { submit() }

    private func submit() {
        adoptCachedResult(current())
        guard let request, current() == request, work == nil else { return }
        if let failure = PageAnswer.availabilityFailure(for: SystemLanguageModel.default.availability) {
            display(failure.localizedDescription)
            return
        }
        ask.isEnabled = false
        display("Reading this page…")
        work = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.work = nil; self?.ask.isEnabled = true }
            }
            guard !Task.isCancelled, self?.current() == request else { return }
            let text: String? = await withCheckedContinuation { continuation in
                RTEvaluateFindPage(request.container, Self.pageText) {
                    continuation.resume(returning: $0 as? String)
                }
            }
            guard !Task.isCancelled, self?.current() == request else { return }
            guard let text, !text.isEmpty else { self?.display("Couldn’t read this page."); return }
            self?.display("Finding an answer…")
            do {
                let result = try await PageAnswer.answer(question: request.query, text: text)
                guard !Task.isCancelled, self?.current() == request else { return }
                self?.display(result.answer, source: result.source)
            } catch {
                guard !Task.isCancelled, self?.current() == request else { return }
                self?.display((error as? LocalizedError)?.errorDescription ?? "Couldn’t answer this question. Try rephrasing it.")
            }
        }
    }

    @objc private func showSource(_ sender: NSButton) {
        guard let request, current() == request, let source,
              let data = try? JSONEncoder().encode([request.url.absoluteString, source]),
              let args = String(data: data, encoding: .utf8) else { return }
        let script = #"""
        (([url, text]) => {
            if (location.href !== url) return false;
            // Chromium cannot search across block boundaries. Prefer the
            // whole citation, then try its longest line against the same page.
            const frames = [...document.querySelectorAll("iframe")].slice(0, 12)
                .filter(frame => frame.contentDocument && frame.getClientRects().length);
            const line = text.split(/[\r\n\t]+/).map(s => s.trim()).sort((a,b) => b.length - a.length)[0];
            for (const quote of new Set([text, line])) {
                if (!quote) continue;
                if (window.find(quote, false, false, true)) return true;
                for (const frame of frames) {
                    if (frame.contentWindow.find(quote, false, false, true)) return true;
                }
            }
            const img = [...document.images].find(el => el.alt.includes(text) && el.getClientRects().length);
            if (!img) return false;
            img.scrollIntoView({block: "center"});
            return true;
        })(\#(args))
        """#
        RTEvaluateFindPage(request.container, script) { [weak self] found in
            guard let self, self.current() == request, self.source == source else { return }
            if found as? Bool != true { self.jump.title = "Passage unavailable" }
        }
    }
}
