import AppKit

struct Website {
    let id, name, shortcut, host: String

    init?(_ site: Value) {
        guard let id = site["id"]?.get(String.self), let name = site["name"]?.get(String.self),
              let shortcut = site["shortcut"]?.get(String.self), let address = site["address"]?.get(String.self) else { return nil }
        self.id = id
        self.name = name
        self.shortcut = shortcut
        host = URL(string: address.replacingOccurrences(of: "%s", with: "query"))?.host ?? ""
    }

    static func list(in window: NSWindow?) -> Value? {
        guard let controller = window?.windowController,
              let search = Mirror(reflecting: controller).descendant("model", "host", "registry", "search") as AnyObject?,
              let type = RTClass(RTRadianSearchSettings), Swift.type(of: search) == type else { return nil }
        return Value(search, "_preferences")?["siteSearches"]
    }
}

@objc(RTSearchAliases) final class SearchAliases: NSObject {
    static var saved: [String: [String]] {
        get { RTDefaults().dictionary(forKey: "websiteAliases") as? [String: [String]] ?? [:] }
        set { RTDefaults().set(newValue, forKey: "websiteAliases") }
    }

    static func nativeOwner(_ word: String, sites: [Website]) -> Website? {
        sites.first { site in
            let host = site.host.hasPrefix("www.") ? String(site.host.dropFirst(4)) : site.host
            let label = String(host.split(separator: ".").first ?? "")
            return [site.shortcut, site.name, site.host, host, label].contains { $0.lowercased() == word }
        }
    }

    // Let Radian make the offer, chip and query. Only lend its resolver one
    // shortcut while it handles that exact edit. Never write searchPreferences.
    @objc static func match(_ field: Any, coordinator: NSObject, run: () -> Void) {
        guard let field = field as? NSTextField, let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText(),
              let model = Mirror(reflecting: coordinator).descendant("parent", "autocomplete", 0),
              Mirror(reflecting: model).descendant("_siteSearch", 0) == nil else { return run() }
        var input = editor.string
        if input.last == " " { input.removeLast() }
        guard !input.isEmpty, !input.contains(where: \.isWhitespace) else { return run() }
        let word = input.lowercased()
        let matches = saved.filter { $0.value.contains(word) }
        guard !matches.isEmpty, let list = Website.list(in: field.window) else { return run() }
        let entries = list.elements
        let sites = entries.compactMap(Website.init)
        // Ignore aliases of deleted sites. A newly assigned native shortcut always wins.
        let owners = sites.indices.filter { matches[sites[$0].id] != nil }
        guard sites.count == entries.count, nativeOwner(word, sites: sites) == nil,
              owners.count == 1, let index = owners.first else { return run() }
        let original = Value(copying: list)
        entries[index]["shortcut"]?.set(word)
        list.set(elements: entries)
        defer { list.set(original) }
        run()
    }
}
