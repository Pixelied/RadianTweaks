import AppKit

extension Website {
    init?(_ site: Value) {
        guard let id = site["id"]?.get(String.self), let name = site["name"]?.get(String.self),
              let shortcut = site["shortcut"]?.get(String.self), let address = site["address"]?.get(String.self) else { return nil }
        let host = URL(string: address.replacingOccurrences(of: "%s", with: "query"))?.host ?? ""
        self.init(id: id, name: name, shortcut: shortcut, host: host)
    }

    static func preferences(in window: NSWindow?) -> Value? {
        guard let controller = window?.windowController,
              let search = Mirror(reflecting: controller).descendant("model", "host", "registry", "search") as AnyObject?,
              let type = RTClass(RTRadianSearchSettings), Swift.type(of: search) == type else { return nil }
        return Value(search, "_preferences")
    }
}

@objc(RTSearchAliases) final class SearchAliases: NSObject {
    static var saved: [String: [String]] {
        get { RTDefaults().dictionary(forKey: "websiteAliases") as? [String: [String]] ?? [:] }
        set { RTDefaults().set(newValue, forKey: "websiteAliases") }
    }

    // Let Radian make the offer, chip and query. Only lend its resolver one
    // shortcut while it handles that exact edit. Never write searchPreferences.
    @objc static func match(_ field: Any, coordinator: NSObject, tab: Bool, run: () -> Void) {
        guard let field = field as? NSTextField, let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText(),
              let model = Mirror(reflecting: coordinator).descendant("parent", "autocomplete", 0),
              Mirror(reflecting: model).descendant("_siteSearch", 0) == nil else { return run() }
        var input = editor.string
        if input.last == " " { input.removeLast() }
        guard !input.isEmpty, !input.contains(where: \.isWhitespace) else { return run() }
        let word = input.lowercased()
        let aliases = saved
        guard (tab && word.count <= 4) || aliases.values.contains(where: { $0.contains(word) }),
              let list = Website.preferences(in: field.window)?["siteSearches"] else { return run() }
        let entries = list.elements
        let sites = entries.compactMap { Website($0) }
        guard sites.count == entries.count,
              let index = Website.resolve(word, sites: sites, aliases: aliases, infer: tab) else { return run() }
        let original = Value(copying: list)
        entries[index]["shortcut"]?.set(word)
        list.set(elements: entries)
        defer { list.set(original) }
        run()
    }
}
