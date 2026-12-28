import AppKit

/// One draft per website. Switching the menu never saves or loses a partial edit.
final class AliasEditor: NSObject, NSTextFieldDelegate {
    private let sites: [Website]
    private var drafts: [String: String] = [:]
    private let menu = NSPopUpButton()
    private let field = NSTextField()
    private let note = NSTextField(wrappingLabelWithString: "")
    private let alert = NSAlert()
    private var selected: Website { sites[menu.indexOfSelectedItem] }

    static let row = Row(id: "websiteAliases", title: "Additional Shortcuts", control: .button("Manage…") {
        guard let window = RTViews(RTRadianSettingsSidebar).first?.window else { return }
        let sites = NSApp.windows.lazy.compactMap { Website.list(in: $0) }.first?.elements.compactMap(Website.init) ?? []
        if sites.isEmpty {
            let help = NSAlert()
            help.messageText = "No website searches available"
            help.informativeText = "Open a browser window and add a website in Settings → Search → Website Search."
            help.beginSheetModal(for: window)
        } else {
            AliasEditor(sites).edit(in: window)
        }
    })

    /// Include the same editor on Radian’s own Website Search page.
    static func add(to pages: Value) {
        let shown = pages.elements
        guard let page = shown.last, page["id"]?["path"]?.get([String].self) == ["search", "sites"],
              let sections = page["sections"], let first = sections.elements.first,
              let rows = first["rows"], let template = rows.elements.first else { return }
        let rest = sections.elements.dropFirst()
        guard !rows.elements.contains(where: { $0["id"]?.get(String.self) == row.id }) else { return }
        rows.set(elements: rows.elements + [Page.make(row, like: template)])
        sections.set(elements: [first] + rest)
        pages.set(elements: shown)
    }

    private init(_ sites: [Website]) {
        self.sites = sites
        super.init()
        for site in sites {
            let item = NSMenuItem()
            item.title = site.name + (site.shortcut.isEmpty ? "" : "   ·   \(site.shortcut)")
            item.toolTip = site.host
            menu.menu?.addItem(item)
        }
        menu.selectItem(at: 0)
        menu.target = self
        menu.action = #selector(selectSite)
        menu.setAccessibilityLabel("Website and original shortcut")
        field.placeholderString = "Shortcuts, separated by commas"
        field.setAccessibilityLabel("Additional shortcuts")
        field.delegate = self
        field.bezelStyle = .roundedBezel
        note.font = .systemFont(ofSize: 11)
        note.maximumNumberOfLines = 2
        alert.messageText = "Website Search Aliases"
        alert.informativeText = "Choose a website and edit its extra shortcuts. The original shortcut stays in Website Search."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let body = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 104))
        menu.frame = NSRect(x: -3, y: 76, width: 306, height: 26)
        field.frame = NSRect(x: 0, y: 40, width: 300, height: 26)
        note.frame = NSRect(x: 2, y: 0, width: 296, height: 32)
        for view in [menu, field, note] { body.addSubview(view) }
        alert.accessoryView = body
        selectSite()
    }

    private func edit(in window: NSWindow) {
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [self] response in
            guard response == .alertFirstButtonReturn, RTPatchOn("searchAliases"), let result = validate() else { return }
            SearchAliases.saved = result
        }
    }

    @objc private func selectSite() {
        field.stringValue = drafts[selected.id] ?? SearchAliases.saved[selected.id]?.joined(separator: ", ") ?? ""
        _ = validate()
    }

    func controlTextDidChange(_ notification: Notification) {
        drafts[selected.id] = field.stringValue
        _ = validate()
    }

    private func validate() -> [String: [String]]? {
        var result = SearchAliases.saved
        for (id, draft) in drafts {
            let words = draft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
            result[id] = words.isEmpty ? nil : words
        }
        func error(_ message: String) -> [String: [String]]? {
            note.stringValue = message
            note.textColor = .systemRed
            alert.buttons[0].isEnabled = false
            return nil
        }
        for site in [selected] + sites.filter({ $0.id != selected.id && drafts[$0.id] != nil }) {
            var seen = Set<String>()
            for word in result[site.id] ?? [] {
                if word.contains(where: \.isWhitespace) { return error("Use one word per shortcut for \(site.name).") }
                if !seen.insert(word).inserted { return error("“\(word)” is listed twice for \(site.name).") }
                if let owner = SearchAliases.nativeOwner(word, sites: sites)
                    ?? sites.first(where: { $0.id != site.id && result[$0.id]?.contains(word) == true }) {
                    return error("“\(word)” is already used by \(owner.name).")
                }
            }
        }
        note.stringValue = "Separate shortcuts with commas. Clear the field to remove all aliases for this site."
        note.textColor = .secondaryLabelColor
        alert.buttons[0].isEnabled = true
        return result
    }
}
