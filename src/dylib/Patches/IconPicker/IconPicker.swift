import AppKit
import SwiftUI

private let prefs = RTDefaults()!
private enum Art {
  static let icons =
    (try? JSONDecoder().decode(
      [String: String].self,
      from: RTIconData(false))) ?? [:]
  static let names = icons.keys.sorted()
  static let cache = NSCache<NSString, NSImage>()
  static func image(_ name: String) -> NSImage {
    if let hit = cache.object(forKey: name as NSString) { return hit }
    let img =
      NSImage(data: Data((icons[name] ?? "").utf8)) ?? NSImage(size: NSSize(width: 24, height: 24))
    img.isTemplate = true
    cache.setObject(img, forKey: name as NSString)
    return img
  }
  static let savedStar: NSImage = {
    let svg =
      icons["star"]?.replacingOccurrences(of: "fill=\"none\"", with: "fill=\"#000000\"") ?? ""
    guard let result = NSImage(data: Data(svg.utf8)) else { return image("star") }
    result.isTemplate = true
    return result
  }()
  static func color(_ hex: String) -> NSColor {
    let v = Int(hex, radix: 16) ?? 0
    return NSColor(
      srgbRed: CGFloat(v >> 16) / 255, green: CGFloat((v >> 8) & 255) / 255,
      blue: CGFloat(v & 255) / 255, alpha: 1)
  }
  // Keep the source swatch intact and adjust only the displayed glyph.
  static func legible(_ source: String, dark: Bool) -> String {
    let c = color(source)
    let channels = [Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)]
    func luminance(_ rgb: [Double]) -> Double {
      let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
      return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
    }
    for i in 0...20 {
      let t = Double(i) / 20
      let rgb = channels.map { $0 * (1 - t) + (dark ? t : 0) }
      if dark ? luminance(rgb) >= 0.25 : luminance(rgb) <= 0.22 {
        return rgb.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
      }
    }
    return source
  }
  static func hex(_ c: Color) -> String {
    let n = NSColor(c).usingColorSpace(.sRGB) ?? .black
    return [n.redComponent, n.greenComponent, n.blueComponent].map {
      String(format: "%02X", Int((max(0, min(1, $0)) * 255).rounded()))
    }.joined()
  }
  static func render(_ value: [String], folder: Bool) -> CGImage? {
    let size = NSSize(width: 72, height: 72)
    let canvas = NSImage(size: size, flipped: false) { rect in
      func draw(_ key: String, _ box: NSRect, _ color: NSColor) {
        image(key).draw(in: box)
        color.setFill()
        box.fill(using: .sourceAtop)
      }
      let tint = color(value[1])
      if folder && value[0] != "folder-default" {
        tint.setFill()
        NSBezierPath(
          roundedRect: NSRect(x: 0, y: 5, width: 72, height: 55), xRadius: 11, yRadius: 11
        ).fill()
        NSBezierPath(
          roundedRect: NSRect(x: 1, y: 45, width: 31, height: 23), xRadius: 6, yRadius: 6
        ).fill()
        let glyph = image(value[0])
        glyph.draw(
          in: NSRect(x: 15, y: 11, width: 42, height: 42), from: .zero, operation: .destinationOut,
          fraction: 1)
      } else {
        draw(value[0], rect, tint)
      }
      return true
    }
    return canvas.cgImage(forProposedRect: nil, context: nil, hints: nil)
  }
}

private struct Spectrum: View {
  @Binding var tint: Color
  @State private var hue: Double
  @State private var saturation: Double
  @State private var brightness: Double
  init(tint: Binding<Color>) {
    _tint = tint
    let c = NSColor(tint.wrappedValue).usingColorSpace(.sRGB) ?? .systemBlue
    _hue = State(initialValue: c.hueComponent)
    _saturation = State(initialValue: c.saturationComponent)
    _brightness = State(initialValue: c.brightnessComponent)
  }
  func update() { tint = Color(hue: hue, saturation: saturation, brightness: brightness) }
  var marker: some View {
    Circle().strokeBorder(.white, lineWidth: 2.5).frame(width: 16, height: 16).shadow(radius: 2)
      .allowsHitTesting(false)
  }
  var body: some View {
    VStack(spacing: 16) {
      GeometryReader { g in
        LinearGradient(
          colors: [.white, Color(hue: hue, saturation: 1, brightness: 1)], startPoint: .leading,
          endPoint: .trailing
        )
        .overlay(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(marker.position(x: saturation * g.size.width, y: (1 - brightness) * g.size.height))
        .contentShape(Rectangle()).gesture(
          DragGesture(minimumDistance: 0).onChanged { e in
            saturation = min(1, max(0, e.location.x / g.size.width))
            brightness = 1 - min(1, max(0, e.location.y / g.size.height))
            update()
          })
      }
      GeometryReader { g in
        LinearGradient(
          colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) },
          startPoint: .leading, endPoint: .trailing
        )
        .clipShape(Capsule()).overlay(marker.position(x: hue * g.size.width, y: 8))
        .contentShape(Rectangle()).gesture(
          DragGesture(minimumDistance: 0).onChanged { e in
            hue = min(1, max(0, e.location.x / g.size.width))
            update()
          })
      }.frame(height: 16)
    }
  }
}
private struct PickerPanel: View {
  let folder: Bool
  let save: ([String]?) -> Void
  @State var name: String
  @State var tint: Color
  @State private var query = ""
  @State private var category = 0
  @State private var editing = false
  @State private var revision = 0
  @State private var hovered: String?
  @FocusState private var focused: Bool
  @State private var favorites = prefs.stringArray(forKey: "dooFavorites") ?? []
  @State private var recent = prefs.stringArray(forKey: "dooRecent") ?? []
  @Environment(\.colorScheme) private var scheme
  var displayHex: String { Art.legible(hex, dark: scheme == .dark) }
  var ink: Color { Color(nsColor: Art.color(displayHex)) }
  var hex: String { Art.hex(tint) }
  static let groups = [
    ("clock-default", "Recent"), ("grid-01", "All"), ("face-smile", "People and communication"),
    ("folder-default", "Files"), ("camera", "Media and technology"), ("sun", "Everyday"),
    ("arrow-right", "Arrows and navigation"),
  ]
  static let categories =
    (try? JSONDecoder().decode(
      [String: Int].self,
      from: RTIconData(true))) ?? [:]
  var matches: [String] {
    if !query.isEmpty {
      let needle = query.replacingOccurrences(of: " ", with: "-")
      return Art.names.filter {
        $0.localizedCaseInsensitiveContains(needle)
      }
    }
    if category == 0 {
      var used = Set<String>()
      return
        (recent + [
          name, "heart", "home-default", "folder-default", "camera", "sun", "face-smile",
          "music-beam-note", "globe", "laptop", "chat-default", "star",
        ] + Art.names).filter { Art.icons[$0] != nil && used.insert($0).inserted }
    }
    return category == 1 ? Art.names : Art.names.filter { Self.categories[$0] == category }
  }
  func apply() {
    prefs.set(Array(([name] + recent.filter { $0 != name }).prefix(48)), forKey: "dooRecent")
    save([name, hex])
  }
  var search: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField("Search", text: $query).textFieldStyle(.plain).focused($focused)
        .onSubmit {
          if let first = matches.first {
            name = first
            apply()
          }
        }
      if !query.isEmpty {
        Button {
          query = ""
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }
      }
    }.font(.system(size: 15)).padding(.horizontal, 11).frame(height: 30)
      .background(.quaternary.opacity(0.4), in: Capsule())
      .overlay(
        Capsule().strokeBorder(
          focused ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.2),
          lineWidth: focused ? 3 : 1)
      )
      .padding(.horizontal, 10).padding(.vertical, 10)
  }
  var grid: some View {
    let keys = matches
    return ScrollView {
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 3), count: 6), spacing: 2) {
        ForEach(keys, id: \.self) { key in
          Button {
            name = key
            apply()
          } label: {
            Image(nsImage: Art.image(key)).resizable().renderingMode(.template).frame(
              width: 27, height: 27
            )
            .foregroundStyle(name == key ? ink : Color.primary)
            .frame(width: 44, height: 42)
            .background(
              name == key ? ink.opacity(0.17) : Color.primary.opacity(hovered == key ? 0.09 : 0),
              in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .contentShape(Rectangle())
          }.onHover { inside in if inside { hovered = key } else if hovered == key { hovered = nil }
          }.help(key).accessibilityLabel(key)
        }
      }
      if keys.isEmpty { Text("No icons found").foregroundStyle(.secondary).padding() }
    }.scrollIndicators(.hidden).id("\(category)-\(query)")
  }
  var palette: some View {
    VStack(spacing: 17) {
      HStack {
        Button {
          editing = false
        } label: {
          Image(systemName: "chevron.left").frame(width: 26, height: 26)
        }.help("Back to icons")
        if let cg = Art.render([name, displayHex], folder: folder) {
          Image(decorative: cg, scale: 2).resizable().frame(width: 28, height: 28)
        }
        Text("#" + hex).monospaced().textSelection(.enabled)
        Spacer()
        if folder { Button("Folder only") { name = "folder-default" }.buttonStyle(.glass) }
      }
      Spectrum(tint: $tint).id(revision)
      VStack(spacing: 12) {
        favoriteStrip
        HStack(spacing: 10) {
          Button {
            save(nil)
          } label: {
            actionLabel("refresh", "Restore")
          }.buttonStyle(.glass)
          Button(action: apply) {
            actionLabel("check-tick-single", "Apply")
          }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
        }.buttonBorderShape(.capsule).controlSize(.large)
      }
    }.padding(18)
  }
  private func actionLabel(_ icon: String, _ title: String) -> some View {
    HStack(spacing: 6) {
      Image(nsImage: Art.image(icon)).resizable().renderingMode(.template)
        .frame(width: 15, height: 15)
      Text(title).font(.system(size: 13, weight: .medium))
    }.frame(maxWidth: .infinity)
  }

  private func swatch(_ index: Int) -> some View {
    let saved = index < favorites.count ? favorites[index] : nil
    let selected = saved == hex
    return Button {
      if let saved {
        tint = Color(nsColor: Art.color(saved))
        revision += 1
      } else if !favorites.contains(hex) {
        favorite()
      }
    } label: {
      ZStack {
        if let saved {
          let color = Color(nsColor: Art.color(Art.legible(saved, dark: scheme == .dark)))
          Circle().fill(color).frame(width: selected ? 22 : 26, height: selected ? 22 : 26)
          if selected { Circle().strokeBorder(color, lineWidth: 1.5) }
        } else {
          Circle().fill(Color.primary.opacity(0.065)).frame(width: 26, height: 26)
          Image(nsImage: Art.image("plus-default")).resizable().renderingMode(.template)
            .frame(width: 14, height: 14).foregroundStyle(.secondary)
        }
      }.frame(width: 30, height: 30).contentShape(Circle())
    }.help(saved.map { "Use #" + $0 } ?? "Save current color")
      .accessibilityLabel(saved.map { "Favorite color #" + $0 } ?? "Save current color")
  }

  private var favoriteStrip: some View {
    let saved = favorites.contains(hex)
    let full = !saved && favorites.count >= 5
    let hint =
      saved
      ? "Remove from favorites" : (full ? "Remove a favorite to make room" : "Add to favorites")
    return HStack(spacing: 10) {
      HStack(spacing: 0) {
        ForEach(0..<5, id: \.self) { i in
          swatch(i)
          if i < 4 { Spacer(minLength: 2) }
        }
      }.padding(.horizontal, 9).frame(height: 42)
        .glassEffect(.regular, in: Capsule())
      Button(action: favorite) {
        Image(nsImage: saved ? Art.savedStar : Art.image("star"))
          .resizable().renderingMode(.template).frame(width: 21, height: 21)
          .foregroundStyle(saved ? Color(nsColor: .systemOrange) : Color.primary)
          .frame(width: 42, height: 42).contentShape(Circle())
      }.buttonStyle(.plain).glassEffect(.regular.interactive(), in: Circle())
        .disabled(full).opacity(full ? 0.4 : 1).help(hint).accessibilityLabel(hint)
    }.animation(.snappy(duration: 0.18), value: favorites)
  }

  var footer: some View {
    HStack(spacing: 3) {
      ForEach(Self.groups.indices, id: \.self) { i in
        Button {
          category = i
          query = ""
          focused = false
        } label: {
          Image(nsImage: Art.image(Self.groups[i].0)).resizable().frame(width: 17, height: 17)
            .frame(width: 30, height: 30).background(
              category == i && query.isEmpty ? Color.primary.opacity(0.13) : .clear, in: Circle()
            )
            .contentShape(Circle())
        }.help(Self.groups[i].1).accessibilityLabel(Self.groups[i].1)
      }
      Divider().frame(height: 17)
      Button {
        focused = false
        editing = true
      } label: {
        Circle().fill(ink).overlay(Circle().strokeBorder(.secondary.opacity(0.4))).frame(
          width: 20, height: 20
        ).frame(width: 30, height: 30)
      }.help("Choose a color or manage favorites").accessibilityLabel("Choose a color")
      Button {
        save(nil)
      } label: {
        Image(systemName: "arrow.counterclockwise").frame(width: 28, height: 30)
      }.help("Restore original")
    }.frame(maxWidth: .infinity).frame(height: 44).background(.ultraThinMaterial)
  }
  var body: some View {
    Group {
      if editing {
        palette
      } else {
        VStack(spacing: 0) {
          search
          grid
          Divider()
          footer
        }.onAppear { focused = true }
      }
    }.buttonStyle(.plain).frame(width: 320, height: 444)
    // NSPopover owns the continuous glass surface, including its arrow.
  }
  func favorite() {
    if let i = favorites.firstIndex(of: hex) {
      favorites.remove(at: i)
    } else if favorites.count < 5 {
      favorites.append(hex)
    }
    prefs.set(favorites, forKey: "dooFavorites")
  }
}

private final class Decoration {
  weak var target: CALayer?
  let original: CALayer?
  let cover = CALayer(), blank = CALayer()
  let value: [String]
  init(_ l: CALayer, _ v: [String], _ folder: Bool) {
    original = l.mask
    target = l
    value = v
    cover.contents = Art.render(v, folder: folder)
    cover.contentsGravity = .resizeAspect
    l.mask = blank
    l.superlayer?.insertSublayer(cover, above: l)
  }
  func remove() {
    if target?.mask === blank { target?.mask = original }
    cover.removeFromSuperlayer()
  }
}

@objc(RTIconPicker) final class IconPicker: NSObject {
  private static var menuObserver: NSObjectProtocol?
  private static weak var contextRow: NSView?
  private static var contextID: String?
  private static let iconAction = #selector(changeIcon(_:))

  private static func addMenuItem(_ menu: NSMenu) {
    guard menu.supermenu == nil, let row = contextRow, let id = contextID,
      row.window != nil,
      menu.items.contains(where: { $0.title == "Reload" || $0.title == "Duplicate" })
    else { return }
    contextID = nil
    for old in menu.items where old.action == iconAction { menu.removeItem(old) }
    let item = NSMenuItem(title: "Change Icon…", action: iconAction, keyEquivalent: "")
    item.target = IconPicker.self
    item.representedObject = id
    let pin = menu.items.firstIndex { ["Pin Tab", "Unpin Tab"].contains($0.title) }
    menu.insertItem(item, at: pin.map { $0 + 1 } ?? 0)
  }

  @objc private static func changeIcon(_ sender: NSMenuItem) {
    guard let row = contextRow, let id = sender.representedObject as? String else { return }
    DispatchQueue.main.async { [weak row] in
      guard monitor != nil, let row, row.window != nil else { return }
      show(row, id, false)
    }
  }

  private static var monitor: Any?, timer: Timer?, pop: NSPopover?
  private static var choices = prefs.dictionary(forKey: "dooItems") as? [String: [String]] ?? [:]
  private static var decorated = [ObjectIdentifier: Decoration]()
  @objc static func setActive(_ active: Bool) {
    if let monitor {
      NSEvent.removeMonitor(monitor)
      Self.monitor = nil
    }
    if let menuObserver { NotificationCenter.default.removeObserver(menuObserver) }
    menuObserver = nil
    contextRow = nil
    contextID = nil
    timer?.invalidate()
    pop?.close()
    decorated.values.forEach { $0.remove() }
    decorated.removeAll()
    guard active else { return }
    menuObserver = NotificationCenter.default.addObserver(
      forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
    ) { note in
      if let menu = note.object as? NSMenu { addMenuItem(menu) }
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { e in
      contextID = nil
      let flags = e.modifierFlags.intersection([.option, .shift, .command, .control])
      let context = e.type == .rightMouseDown || flags == [.control]
      guard context || flags == [.option],
        let w = e.window, let root = w.contentView
      else { return e }
      var hit = root.hitTest(
        root.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow)
      while let row = hit {
        if NSStringFromClass(type(of: row)) == "Radian.SidebarTabListView" {
          for (view, id, folder) in items(row)
          where view.bounds.contains(view.convert(e.locationInWindow, from: nil)) {
            if context {
              if !folder {
                contextRow = view
                contextID = id
              }
              return e
            }
            show(view, id, folder)
            return nil
          }
        }
        hit = row.superview
      }
      return e
    }
    timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { _ in refresh() }
  }
  private static func items(_ list: NSView) -> [(NSView, String, Bool)] {
    var result = [(NSView, String, Bool)]()
    for group in ["folderRows", "rows", "tiles"] {
      for (key, v) in pairs(child(list, group)) {
        let folder = group == "folderRows"
        let item: Any? = folder ? key : Mirror(reflecting: key).children.first?.value
        if let id = text(item as? UUID ?? raw(item) as? UUID), let view = v as? NSView {
          result.append((view, id, folder))
        }
      }
    }
    return result
  }
  private static func show(_ row: NSView, _ id: String, _ folder: Bool) {
    pop?.close()
    let v =
      choices[id].flatMap { $0.count == 2 ? $0 : nil } ?? [
        folder ? "folder-default" : "star", "4285F4",
      ]
    let panel = PickerPanel(
      folder: folder,
      save: { result in
        choices[id] = result
        prefs.set(choices, forKey: "dooItems")
        pop?.close()
        refresh()
        row.needsDisplay = true
        DispatchQueue.main.async { refresh() }
      }, name: v[0], tint: Color(nsColor: Art.color(v[1])))
    let p = NSPopover()
    pop = p
    p.behavior = .transient
    p.contentViewController = NSHostingController(rootView: panel)
    p.show(relativeTo: row.bounds, of: row, preferredEdge: .maxX)
  }
  private static func refresh() {
    guard !choices.isEmpty || !decorated.isEmpty else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    var seen = Set<ObjectIdentifier>()
    func visit(_ view: NSView) {
      guard NSStringFromClass(type(of: view)) == "Radian.SidebarTabListView" else {
        view.subviews.forEach(visit)
        return
      }
      for (row, id, folder) in items(view) {
        guard let stored = choices[id], stored.count == 2 else { continue }
        let dark = row.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let v = [stored[0], Art.legible(stored[1], dark: dark)]
        var layers =
          folder
          ? [child(row, "iconLayer") as? CALayer]
          : ["pageFavicon", "savedFavicon", "markFavicon"].map { key -> CALayer? in
            let object = child(row, key)
            if let image = child(object, "image") as? CALayer { return image }
            return child(object, "presence") as? CALayer ?? object as? CALayer
          }
        var placeholderFrames = [ObjectIdentifier: CGRect]()
        // Radian draws loaded favicons and fallback globes in separate planes.
        // Pinned tiles nest these planes inside the glass content view.
        if !folder {
          let roots = ([row] + row.subviews).compactMap { $0.layer }
          for root in roots {
            for plane in root.sublayers ?? [] where plane.bounds.width == row.bounds.width {
              guard let glyph = plane.sublayers?.first,
                glyph.bounds.width == 16, glyph.bounds.height == 16,
                abs(glyph.frame.midY - plane.bounds.midY) < 1,
                glyph.contents != nil || glyph.mask != nil
                  || decorated[ObjectIdentifier(glyph)] != nil
              else { continue }
              // The globe uses its own mask, which Radian updates on selection.
              // Suppress its dedicated plane instead, leaving the symbol untouched.
              if glyph.contents == nil, glyph.mask != nil, plane.sublayers?.count == 1,
                let parent = plane.superlayer
              {
                placeholderFrames[ObjectIdentifier(plane)] = plane.convert(glyph.frame, to: parent)
                layers.append(plane)
              } else {
                layers.append(glyph)
              }
            }
          }
        }
        for case let l? in layers where l.superlayer != nil && l.bounds.width > 0 {
          let k = ObjectIdentifier(l)
          seen.insert(k)
          if decorated[k]?.value != v || decorated[k]?.target !== l
            || decorated[k]?.blank !== l.mask || decorated[k]?.cover.superlayer !== l.superlayer
          {
            decorated[k]?.remove()

            decorated[k] = Decoration(l, v, folder)
          }
          if let d = decorated[k] {
            let frame = placeholderFrames[k] ?? l.frame
            if d.cover.frame != frame { d.cover.frame = frame }
            if d.cover.isHidden != l.isHidden { d.cover.isHidden = l.isHidden }
          }
        }
      }
    }
    for w in NSApp.windows where w.isVisible { if let root = w.contentView { visit(root) } }
    for k in decorated.keys.filter({ !seen.contains($0) }) {
      decorated.removeValue(forKey: k)?.remove()
    }
  }
}
