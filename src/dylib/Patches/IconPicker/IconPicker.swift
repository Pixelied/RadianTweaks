import AppKit
import CoreImage
import SwiftUI

private let prefs = RTDefaults()!
private enum Art {
  private static let pages: [Data] = {
    let data = RTIconData()
    return (try? PropertyListDecoder().decode([Data].self, from: data)) ?? []
  }()
  private static func unpack<T: Decodable>(_ index: Int) -> T? {
    guard pages.indices.contains(index),
      let data = try? (pages[index] as NSData).decompressed(using: .zlib)
    else { return nil }
    return try? JSONDecoder().decode(T.self, from: data as Data)
  }
  static let categories: [String: Int] = unpack(0) ?? [:]
  static let names = categories.keys.sorted()
  private static var pageIndex = -1
  private static var page = [String]()
  private static let cache: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 96
    return cache
  }()
  private static let faviconColors: NSCache<AnyObject, NSColor> = {
    let cache = NSCache<AnyObject, NSColor>()
    cache.countLimit = 128
    return cache
  }()
  private static let noColor = NSColor.clear
  static func trim() {
    cache.removeAllObjects()
    faviconColors.removeAllObjects()
    pageIndex = -1
    page = []
  }
  static func cgImage(from contents: Any?) -> CGImage? {
    guard let contents else { return nil }
    let obj = contents as AnyObject
    if CFGetTypeID(obj) == CGImage.typeID { return (obj as! CGImage) }
    if let img = obj as? NSImage {
      return img.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    return nil
  }
  static func dominantColor(of image: CGImage) -> NSColor? {
    if let hit = faviconColors.object(forKey: image) {
      return hit === noColor ? nil : hit
    }
    let size = 16
    guard
      let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ),
      let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    ctx.interpolationQuality = .medium
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

    let buckets = 12
    var weights = [Double](repeating: 0, count: buckets)
    var rSum = [Double](repeating: 0, count: buckets)
    var gSum = [Double](repeating: 0, count: buckets)
    var bSum = [Double](repeating: 0, count: buckets)
    var totalWeight = 0.0

    for i in 0..<(size * size) {
      let o = i * 4
      let a = Double(ptr[o + 3]) / 255.0
      guard a > 0.25 else { continue }
      let r = min(1, Double(ptr[o]) / 255.0 / a)
      let g = min(1, Double(ptr[o + 1]) / 255.0 / a)
      let b = min(1, Double(ptr[o + 2]) / 255.0 / a)
      let hi = max(r, g, b), lo = min(r, g, b)
      let delta = hi - lo
      let s = hi > 0 ? delta / hi : 0
      let v = hi
      // Skip near-white, near-black, and neutral grayscale pixels.
      guard s > 0.18, v > 0.12 else { continue }
      var h: Double
      if hi == r {
        h = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
        if h < 0 { h += 6 }
      } else if hi == g {
        h = (b - r) / delta + 2
      } else {
        h = (r - g) / delta + 4
      }
      let bucket = min(buckets - 1, max(0, Int((h / 6.0) * Double(buckets))))
      let w = a * (s * s) * (0.4 + 0.6 * min(1, v / 0.85))
      weights[bucket] += w
      rSum[bucket] += r * w
      gSum[bucket] += g * w
      bSum[bucket] += b * w
      totalWeight += w
    }

    guard totalWeight > 0.35,
      let best = weights.indices.max(by: { weights[$0] < weights[$1] }),
      weights[best] > 0
    else {
      faviconColors.setObject(noColor, forKey: image)
      return nil
    }
    let w = weights[best]
    let color = NSColor(
      srgbRed: rSum[best] / w, green: gSum[best] / w, blue: bSum[best] / w, alpha: 1)
    faviconColors.setObject(color, forKey: image)
    return color
  }
  static func chromatic(_ raw: NSColor?) -> NSColor? {
    guard let srgb = raw?.usingColorSpace(.sRGB), srgb.saturationComponent >= 0.12 else {
      return nil
    }
    return srgb
  }
  static func tileTintColor(_ base: NSColor, dark: Bool, selected: Bool, glass: Bool) -> NSColor {
    let h = base.hueComponent
    let s = min(0.85, max(0.32, base.saturationComponent))
    let b = dark ? max(0.62, min(0.95, base.brightnessComponent)) : max(0.55, min(0.94, base.brightnessComponent))
    let alpha: CGFloat
    if glass {
      alpha = dark ? (selected ? 0.30 : 0.22) : (selected ? 0.26 : 0.19)
    } else {
      alpha = dark ? (selected ? 0.22 : 0.16) : (selected ? 0.18 : 0.13)
    }
    return NSColor(hue: h, saturation: s, brightness: b, alpha: alpha)
  }
  private static func svg(_ key: String) -> String {
    var index = 0
    var end = names.count
    while index < end {
      let mid = (index + end) / 2
      if names[mid] < key { index = mid + 1 } else { end = mid }
    }
    guard index < names.count, names[index] == key else { return "" }
    if pageIndex != index / 64 {
      pageIndex = index / 64
      page = unpack(pageIndex + 1) ?? []
    }
    return page.indices.contains(index % 64) ? page[index % 64] : ""
  }
  static func image(_ name: String) -> NSImage {
    if let hit = cache.object(forKey: name as NSString) { return hit }
    let img =
      NSImage(data: Data(svg(name).utf8)) ?? NSImage(size: NSSize(width: 24, height: 24))
    img.isTemplate = true
    cache.setObject(img, forKey: name as NSString)
    return img
  }
  static let savedStar: NSImage = {
    let svg =
      Art.svg("star").replacingOccurrences(of: "fill=\"none\"", with: "fill=\"#000000\"")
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
  static func hsvToRGB(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
    let h6 = (h.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
    let i = Int(h6)
    let f = h6 - Double(i)
    let p = v * (1 - s)
    let q = v * (1 - s * f)
    let t = v * (1 - s * (1 - f))
    switch i % 6 {
    case 0: return (v, t, p)
    case 1: return (q, v, p)
    case 2: return (p, v, t)
    case 3: return (p, q, v)
    case 4: return (t, p, v)
    default: return (v, p, q)
    }
  }
  static func rgbToHSV(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
    let hi = max(r, g, b), lo = min(r, g, b)
    let d = hi - lo
    let s = hi > 0 ? d / hi : 0
    var h = 0.0
    if d > 0 {
      if hi == r {
        h = ((g - b) / d).truncatingRemainder(dividingBy: 6)
        if h < 0 { h += 6 }
      } else if hi == g {
        h = (b - r) / d + 2
      } else {
        h = (r - g) / d + 4
      }
      h /= 6
    }
    return (h, s, hi)
  }
  static func srgbColor(hue: Double, saturation: Double, brightness: Double) -> NSColor {
    let (r, g, b) = hsvToRGB(hue, saturation, brightness)
    return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
  }
  // Keep the chosen color faithful; only nudge colors that would disappear on the surface.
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
      if dark ? luminance(rgb) >= 0.06 : luminance(rgb) <= 0.72 {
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
  static func render(_ value: [String]) -> CGImage? {
    let size = NSSize(width: 72, height: 72)
    let canvas = NSImage(size: size, flipped: false) { rect in
      func draw(_ key: String, _ box: NSRect, _ color: NSColor) {
        image(key).draw(in: box)
        color.setFill()
        box.fill(using: .sourceAtop)
      }
      let tint = color(value[1])
      draw(value[0], rect, tint)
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
    let (h, s, v) = Art.rgbToHSV(
      Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
    _hue = State(initialValue: h)
    _saturation = State(initialValue: s)
    _brightness = State(initialValue: v)
  }
  func update() {
    tint = Color(nsColor: Art.srgbColor(hue: hue, saturation: saturation, brightness: brightness))
  }
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @GestureState private var draggingColor = false
  @GestureState private var draggingHue = false

  private static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
  private static var cachedHue = -1.0
  private static var cachedSB: CGImage?
  private static let hueImage: CGImage? = {
    let w = 256
    var pixels = [UInt8](repeating: 255, count: w * 4)
    for x in 0..<w {
      let (r, g, b) = Art.hsvToRGB(Double(x) / Double(w - 1), 1, 1)
      let i = x * 4
      pixels[i] = UInt8((r * 255).rounded())
      pixels[i + 1] = UInt8((g * 255).rounded())
      pixels[i + 2] = UInt8((b * 255).rounded())
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
    return CGImage(
      width: w, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
      space: srgbSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }()
  private func sbImage(hue: Double) -> CGImage? {
    if abs(hue - Self.cachedHue) < 0.0001, let hit = Self.cachedSB { return hit }
    let size = 96
    var pixels = [UInt8](repeating: 255, count: size * size * 4)
    for y in 0..<size {
      let v = 1 - Double(y) / Double(size - 1)
      for x in 0..<size {
        let s = Double(x) / Double(size - 1)
        let (r, g, b) = Art.hsvToRGB(hue, s, v)
        let i = (y * size + x) * 4
        pixels[i] = UInt8((r * 255).rounded())
        pixels[i + 1] = UInt8((g * 255).rounded())
        pixels[i + 2] = UInt8((b * 255).rounded())
      }
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
    let img = CGImage(
      width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
      space: Self.srgbSpace,
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    Self.cachedHue = hue
    Self.cachedSB = img
    return img
  }

  private func marker(_ fill: Color, _ dragging: Bool) -> some View {
    Circle().fill(fill)
      .overlay(Circle().strokeBorder(.white.opacity(0.95), lineWidth: 2))
      .frame(width: 22, height: 22)
      .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
      .scaleEffect(dragging && !reduceMotion ? 1.22 : 1)
      .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: dragging)
      .allowsHitTesting(false)
  }
  var body: some View {
    let selected = Color(
      nsColor: Art.srgbColor(hue: hue, saturation: saturation, brightness: brightness))
    let pureHue = Color(nsColor: Art.srgbColor(hue: hue, saturation: 1, brightness: 1))
    VStack(spacing: 16) {
      GeometryReader { g in
        Group {
          if let img = sbImage(hue: hue) {
            Image(decorative: img, scale: 1).resizable()
          } else {
            Rectangle().fill(selected)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(.white.opacity(0.22), lineWidth: 1)
        )
        .overlay(
          marker(selected, draggingColor).position(
            x: saturation * g.size.width, y: (1 - brightness) * g.size.height)
        )
        .contentShape(Rectangle()).gesture(
          DragGesture(minimumDistance: 0)
            .updating($draggingColor) { _, active, _ in active = true }
            .onChanged { e in
              saturation = min(1, max(0, e.location.x / g.size.width))
              brightness = 1 - min(1, max(0, e.location.y / g.size.height))
              update()
            })
      }
      GeometryReader { g in
        Group {
          if let img = Self.hueImage {
            Image(decorative: img, scale: 1).resizable()
          } else {
            Rectangle().fill(pureHue)
          }
        }
        .clipShape(Capsule())
        .overlay(marker(pureHue, draggingHue).position(x: hue * g.size.width, y: 8))
        .contentShape(Rectangle()).gesture(
          DragGesture(minimumDistance: 0)
            .updating($draggingHue) { _, active, _ in active = true }
            .onChanged { e in
              hue = min(1, max(0, e.location.x / g.size.width))
              update()
            })
      }.frame(height: 16)
    }
  }
}
// Keep Radian's contents, geometry, mask and animations. Only the chromatic
// part of the blue artwork is tinted. Neutral paper and highlights stay intact.
private final class FolderTint {
  static let nativeBlue = "32AFFF"
  weak var list: NSView?
  weak var target: CALayer?
  let value: [String]
  private let filter: CIFilter?
  private let symbol = CALayer()

  private let preview: Bool
  private weak var host: CALayer?
  private let ink: SIMD3<Double>
  private let highlight: SIMD3<Double>
  private let strength: Double
  private var lastOrigin = CGPoint.zero
  private var frameChange: NSKeyValueObservation?
  private var transitionChange: NSKeyValueObservation?
  private weak var transition: CALayer?
  private var transitionFilter: CIFilter?
  private var expanded: Bool
  private var artworkChange: NSKeyValueObservation?
  private var lastBounds = CGRect.null
  private var lastScale: CGFloat = 0

  // Project the SVG onto the front flap before reducing it to display pixels.
  // Sampling the bevel and the stroke together avoids a second resampling by CA.
  private func relief(pixels: Int, side: Double) -> CGImage? {
    guard let mask = Art.render([value[0], "FFFFFF"]),
      let alpha = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
        bytesPerRow: 128, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
      let out = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: pixels * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let source = alpha.data?.assumingMemoryBound(to: UInt8.self),
      let dest = out.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    alpha.interpolationQuality = .high
    alpha.draw(mask, in: CGRect(x: 0, y: 0, width: 128, height: 128))
    let width = side * (expanded ? 0.35 : 0.32)
    let height = side * (expanded ? 0.267 : 0.32)
    let perspective = expanded ? 0.13 : 0.0
    let center = Double(pixels) / 2
    for py in 0..<pixels {
      for px in 0..<pixels {
        var opacity = 0.0, rim = 0.0
        for sy in 0..<8 {
          let y = (Double(py) + (Double(sy) + 0.5) / 8 - center) / height
          let factor = 1 - perspective * y
          let v = Int((0.5 + (y - perspective * 0.25) / factor) * 128)
          guard v >= 0, v < 128 else { continue }
          for sx in 0..<8 {
            let x = (Double(px) + (Double(sx) + 0.5) / 8 - center) / width
            let u = Int((0.5 + x / factor) * 128)
            guard u >= 0, u < 128 else { continue }
            let a = Double(source[v * 128 + u]) / 255
            let above = v >= 7 ? Double(source[(v - 7) * 128 + u]) / 255 : 0
            let edge = max(0, above - a) * 0.42
            let stroke = a * strength
            opacity += stroke + edge * (1 - stroke)
            rim += edge * (1 - stroke)
          }
        }
        let i = (py * pixels + px) * 4
        let rgb = (ink * (opacity - rim) + highlight * rim) * (255.0 / 64.0)
        dest[i] = UInt8(clamping: Int(rgb.x.rounded()))
        dest[i + 1] = UInt8(clamping: Int(rgb.y.rounded()))
        dest[i + 2] = UInt8(clamping: Int(rgb.z.rounded()))
        dest[i + 3] = UInt8((opacity * 255 / 64).rounded())
      }
    }
    return out.makeImage()
  }

  init(_ layer: CALayer, _ selection: [String], expanded: Bool, preview: Bool = false) {
    self.expanded = expanded
    self.preview = preview
    target = layer
    value = selection
    let color = Art.color(selection[1])
    let matrix = selection[1] == Self.nativeBlue ? nil : CIFilter(name: "CIColorMatrix")
    // Map blue minus red to the new hue, retaining variations in the
    // green channel that distinguish the lip, face and lower edge.
    func channel(_ component: CGFloat) -> CIVector {
      CIVector(x: 0.82 - component, y: 0.65, z: component - 0.47, w: 0)
    }
    matrix?.setValue(channel(color.redComponent), forKey: "inputRVector")
    matrix?.setValue(channel(color.greenComponent), forKey: "inputGVector")
    matrix?.setValue(channel(color.blueComponent), forKey: "inputBVector")
    filter = matrix
    if let matrix { layer.filters = (layer.filters ?? []) + [matrix] }
    // Keep the folder hue in both the recessed stroke and its lower lip.
    // Saturated colors need a colored shadow, even on a light background.
    let h = color.hueComponent, s = color.saturationComponent, v = color.brightnessComponent
    func tone(_ saturation: CGFloat, _ brightness: CGFloat) -> SIMD3<Double> {
      let c = NSColor(hue: h, saturation: saturation, brightness: brightness, alpha: 1)
        .usingColorSpace(.sRGB) ?? color
      return SIMD3(c.redComponent, c.greenComponent, c.blueComponent)
    }
    let lift = v < 0.55 || (color.redComponent * 0.21 + color.greenComponent * 0.72
      + color.blueComponent * 0.07 < 0.23)
    ink = lift ? tone(s * 0.65, min(1, v + 0.44)) : tone(min(1, s * 1.3), v * 0.66)
    highlight = tone(s * 0.42, min(1, v + 0.56))
    strength = 0.94
    if preview { attach(to: layer.superlayer) }
  }

  // Keep the symbol outside both the still artwork and the temporary animation.
  // Neither swapping the image nor hiding that layer should hide the symbol.
  private func attach(to parent: CALayer?) {
    guard value[0] != "folder-default", let parent, symbol.superlayer !== parent else { return }
    host = parent
    symbol.zPosition = 1
    symbol.actions = ["contents": NSNull(), "opacity": NSNull(), "position": NSNull()]
    parent.addSublayer(symbol)
  }

  private func detachTransition() {
    if let layer = transition, let effect = transitionFilter {
      let kept = (layer.filters ?? []).filter { ($0 as? CIFilter) !== effect }
      layer.filters = kept.isEmpty ? nil : kept
    }
    transition = nil
    transitionFilter = nil
  }

  private func syncTransition() {
    guard let host, let target, let filter else { return }
    // Tint the animation before its first visible frame, even if inserted hidden.
    if !(target.filters ?? []).contains(where: { ($0 as? CIFilter) === filter }) {
      target.filters = (target.filters ?? []) + [filter]
    }
    let animated = host.sublayers?.last {
      $0 !== target && $0 !== symbol && !target.frame.isEmpty && $0.frame == target.frame
    }
    if animated === transition, let effect = transitionFilter,
      (animated?.filters ?? []).contains(where: { ($0 as? CIFilter) === effect }) { return }
    if animated == nil && transition == nil { return }
    detachTransition()
    if let animated, let copy = filter.copy() as? CIFilter {
      transition = animated
      transitionFilter = copy
      animated.filters = (animated.filters ?? []) + [copy]
    }
  }

  // Radian can swap folder artwork without laying out the row.
  func followArtwork(in row: NSView) {
    host = row.layer
    attach(to: host)
    syncTransition()
    let changed = { [weak self, weak row] in
      guard let self, let row else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      self.attach(to: row.layer)
      self.syncTransition()
      self.update(open: child(row, "expanded") as? Bool, scale: row.window?.backingScaleFactor)
      CATransaction.commit()
    }
    artworkChange = target?.observe(\.contents, options: []) { _, _ in
      changed()
    }
    frameChange = target?.observe(\.position, options: []) { _, _ in changed() }
    transitionChange = row.layer?.observe(\.sublayers, options: []) { _, _ in
      changed()
    }
  }

  func update(open: Bool? = nil, scale: CGFloat? = nil) {
    guard let layer = target, let host, symbol.superlayer != nil else { return }
    let b = layer.bounds
    let origin = layer.superlayer === host ? layer.frame.origin : lastOrigin
    let density = max(1, scale ?? layer.contentsScale)
    let state = open ?? expanded
    let redraw = state != expanded || b != lastBounds || density != lastScale
    guard !b.isEmpty, redraw || origin != lastOrigin else { return }
    let moving = state != expanded && !lastBounds.isNull && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    lastOrigin = origin
    expanded = state
    lastBounds = b
    lastScale = density
    let side = min(b.width, b.height) * density
    let pixels = max(2, Int(ceil(side * 0.21)) * 2)
    let size = CGFloat(pixels) / density
    let offset = b.height * (expanded ? 0.15 : 0.1125) * (preview ? -1 : 1)
    let x = ((b.midX - size / 2) * density).rounded() / density
    let y = ((b.midY + offset - size / 2) * density).rounded() / density
    symbol.contentsScale = density
    if redraw, let image = relief(pixels: pixels, side: side) { symbol.contents = image }
    let start = symbol.presentation()?.position ?? symbol.position
    symbol.frame = CGRect(x: origin.x + x, y: origin.y + y, width: size, height: size)
    if moving {
      let slide = CABasicAnimation(keyPath: "position")
      slide.fromValue = NSValue(point: start)
      slide.toValue = NSValue(point: symbol.position)
      slide.duration = 0.16
      slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      symbol.add(slide, forKey: "folderPosition")
    }
  }

  func remove() {
    artworkChange?.invalidate()
    frameChange?.invalidate()
    transitionChange?.invalidate()
    detachTransition()
    host = nil
    symbol.removeFromSuperlayer()
    if let layer = target, let filter, let filters = layer.filters {
      let remaining = filters.filter { ($0 as? CIFilter) !== filter }
      layer.filters = remaining.isEmpty ? nil : remaining
    }
  }
}

private struct FolderPreview: NSViewRepresentable {
  let original: CALayer
  let expanded: Bool
  let value: [String]
  final class PreviewView: NSView {
    var tint: FolderTint?
    let artwork = CALayer()
    override func layout() {
      super.layout()
      artwork.frame = bounds
      tint?.update(scale: window?.backingScaleFactor)
    }
  }
  func makeNSView(context: Context) -> PreviewView {
    let view = PreviewView()
    view.wantsLayer = true
    view.artwork.contents = original.contents
    view.artwork.contentsGravity = original.contentsGravity
    view.artwork.contentsScale = original.contentsScale
    view.layer?.addSublayer(view.artwork)
    return view
  }
  func updateNSView(_ view: PreviewView, context: Context) {
    guard view.tint?.value != value else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    view.tint?.remove()
    view.tint = FolderTint(view.artwork, value, expanded: expanded, preview: true)
    view.tint?.update(scale: view.window?.backingScaleFactor)
    CATransaction.commit()
  }
}

private struct PickerPanel: View {
  let folderLayer: CALayer?
  let expanded: Bool
  let folder: Bool
  let save: ([String]?) -> Void
  @State var name: String
  @State var tint: Color
  @State private var query = ""
  @State private var category = 0
  @State private var editing = false
  @State private var revision = 0
  @FocusState private var focused: Bool
  @FocusState private var focusedIcon: String?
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
        ] + Art.names).filter { Art.categories[$0] != nil && used.insert($0).inserted }
    }
    return category == 1 ? Art.names : Art.names.filter { Art.categories[$0] == category }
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
      .glassEffect(.regular, in: Capsule())
      .overlay(
        Capsule().strokeBorder(
          focused ? Color.accentColor.opacity(0.65) : .clear,
          lineWidth: 1.5)
      )
      .padding(.horizontal, 10).padding(.vertical, 10)
  }
  private struct IconCell: View {
    let key: String
    let selected: Bool
    let ink: Color
    @State private var hovered = false
    var body: some View {
      Image(nsImage: Art.image(key)).resizable().renderingMode(.template)
        .frame(width: 27, height: 27).foregroundStyle(selected ? ink : Color.primary)
        .frame(width: 44, height: 40)
        .background(
          selected ? ink.opacity(0.17) : Color.primary.opacity(hovered ? 0.09 : 0),
          in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .contentShape(Rectangle()).onHover { hovered = $0 }
    }
  }

  var grid: some View {
    let keys = matches
    let selectedColor = ink
    return ScrollView {
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 3), count: 6), spacing: 2) {
        ForEach(keys, id: \.self) { key in
          Button {
            name = key
            apply()
          } label: {
            IconCell(key: key, selected: name == key, ink: selectedColor)
          }
          .focused($focusedIcon, equals: key)
          .focusEffectDisabled()
          .overlay {
            if focusedIcon == key {
              RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .allowsHitTesting(false)
            }
          }
          .help(key).accessibilityLabel(key)
        }
      }.padding(.vertical, 4)
      if keys.isEmpty { Text("No icons found").foregroundStyle(.secondary).padding() }
    }.scrollIndicators(.hidden).id("\(category)-\(query)")
  }
  var palette: some View {
    VStack(spacing: 17) {
      HStack {
        Button {
          editing = false
        } label: {
          Image(systemName: "chevron.left").fontWeight(.medium).frame(width: 32, height: 32)
            .glassEffect(.regular.interactive(), in: Circle())
        }.help("Back to icons")
        HStack(spacing: 7) {
          if let folderLayer {
            FolderPreview(original: folderLayer, expanded: expanded, value: [name, hex]).frame(width: 25, height: 25)
          } else if let cg = Art.render([name, displayHex]) {
            Image(decorative: cg, scale: 2).resizable().frame(width: 21, height: 21)
          }
          Text("#" + hex).monospaced().textSelection(.enabled)
        }.padding(.horizontal, 11).frame(height: 32)
          .glassEffect(.regular.tint(ink.opacity(0.12)), in: Capsule())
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
    }.frame(maxWidth: .infinity).frame(height: 42)
      .glassEffect(.regular, in: Capsule())
      .padding(.horizontal, 8).padding(.bottom, 8)
  }
  var body: some View {
    Group {
      if editing {
        palette
      } else {
        VStack(spacing: 0) {
          search
          grid
          footer
        }.onAppear { focused = true }
      }
      // Keep the arrow and outer surface on the same native popover material.
    }.buttonStyle(.plain).frame(width: 320, height: 444)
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
  weak var list: NSView?
  weak var target: CALayer?
  let original: CALayer?
  let cover = CALayer(), blank = CALayer()
  let value: [String]
  init(_ l: CALayer, _ v: [String]) {
    original = l.mask
    target = l
    value = v
    cover.contents = Art.render(v)
    cover.contentsGravity = .resizeAspect
    l.mask = blank
    l.superlayer?.insertSublayer(cover, above: l)
  }
  func remove() {
    if target?.mask === blank { target?.mask = original }
    cover.removeFromSuperlayer()
  }
}

private final class TileTint {
  weak var list: NSView?
  weak var row: NSView?
  private weak var glass: NSGlassEffectView?
  private var savedTint: NSColor?
  private var didTintGlass = false
  private let backdrop = CALayer()
  private var observedIDs: [ObjectIdentifier] = []
  private var faviconChanges: [NSKeyValueObservation] = []
  private var appliedGlassTint: NSColor?
  private var appliedBackdropColor: CGColor?

  init(_ row: NSView) {
    self.row = row
    self.glass = child(row, "tileGlass") as? NSGlassEffectView
    backdrop.actions = [
      "bounds": NSNull(), "position": NSNull(), "frame": NSNull(),
      "backgroundColor": NSNull(), "cornerRadius": NSNull(), "hidden": NSNull(),
      "opacity": NSNull(), "sublayers": NSNull(),
    ]
    backdrop.cornerCurve = .continuous
  }

  private func clearGlassTint() {
    guard didTintGlass else { return }
    if let glass, glass.tintColor != savedTint { glass.tintColor = savedTint }
    didTintGlass = false
    savedTint = nil
    appliedGlassTint = nil
  }

  func observeFavicons(_ layers: [CALayer?], onChange: @escaping () -> Void) {
    var seen = Set<ObjectIdentifier>()
    let unique = layers.compactMap { $0 }.filter { seen.insert(ObjectIdentifier($0)).inserted }
    let ids = unique.map(ObjectIdentifier.init)
    guard ids != observedIDs else { return }
    faviconChanges.forEach { $0.invalidate() }
    faviconChanges.removeAll()
    observedIDs = ids
    for layer in unique {
      faviconChanges.append(layer.observe(\.contents, options: []) { _, _ in onChange() })
      faviconChanges.append(layer.observe(\.isHidden, options: []) { _, _ in onChange() })
    }
  }

  func update(color: NSColor?, dark: Bool, selected: Bool) {
    guard let row else { return }
    guard selected else {
      clearGlassTint()
      backdrop.removeFromSuperlayer()
      appliedBackdropColor = nil
      return
    }
    let base = Art.chromatic(color)
    let useGlass = glass != nil && glass?.isHidden == false && (glass?.alphaValue ?? 0) > 0.01

    if useGlass, let glass {
      backdrop.removeFromSuperlayer()
      appliedBackdropColor = nil
      guard let base else {
        clearGlassTint()
        return
      }
      if !didTintGlass {
        savedTint = glass.tintColor
        didTintGlass = true
      }
      let targetTint = Art.tileTintColor(base, dark: dark, selected: selected, glass: true)
      if appliedGlassTint != targetTint || glass.tintColor != targetTint {
        glass.tintColor = targetTint
        appliedGlassTint = targetTint
      }
      return
    }

    clearGlassTint()

    guard let base else {
      backdrop.removeFromSuperlayer()
      appliedBackdropColor = nil
      return
    }

    let surface = child(row, "surface") as? CALayer
    let selectionFill = child(row, "selectionFill") as? CALayer
    let tileBorder = child(row, "tileBorder") as? CALayer
    let reference = [selectionFill, surface, tileBorder].compactMap { $0 }.first {
      !$0.bounds.isEmpty
    }
    guard let host = reference?.superlayer ?? row.layer else { return }
    let frame = reference?.frame ?? row.bounds
    guard !frame.isEmpty else { return }

    if backdrop.superlayer !== host {
      backdrop.removeFromSuperlayer()
      if let reference, reference !== tileBorder {
        host.insertSublayer(backdrop, above: reference)
      } else if let tileBorder, tileBorder.superlayer === host {
        host.insertSublayer(backdrop, below: tileBorder)
      } else {
        host.insertSublayer(backdrop, at: 0)
      }
    }
    let radius = (reference?.cornerRadius ?? 0) > 0 ? reference!.cornerRadius : 12
    backdrop.frame = frame
    backdrop.cornerRadius = radius
    let cg = Art.tileTintColor(base, dark: dark, selected: selected, glass: false).cgColor
    if appliedBackdropColor != cg {
      backdrop.backgroundColor = cg
      appliedBackdropColor = cg
    }
  }

  func remove() {
    faviconChanges.forEach { $0.invalidate() }
    faviconChanges.removeAll()
    observedIDs.removeAll()
    clearGlassTint()
    appliedBackdropColor = nil
    backdrop.removeFromSuperlayer()
  }
}

private final class LoadingBarStyle {
  weak var list: NSView?
  weak var bar: CALayer?
  private let originalColor: CGColor?
  private let originalShapeColor: CGColor?
  private let originalGradientColors: [Any]?
  private let originalRadius: CGFloat
  private let originalCurve: CALayerCornerCurve
  private let originalMasks: Bool
  private var appliedColor: CGColor?
  private var desiredColor: CGColor?
  private var updating = false
  private var observations: [NSKeyValueObservation] = []

  init(_ bar: CALayer) {
    self.bar = bar
    originalColor = bar.backgroundColor
    originalShapeColor = (bar as? CAShapeLayer)?.fillColor
    originalGradientColors = (bar as? CAGradientLayer)?.colors
    originalRadius = bar.cornerRadius
    originalCurve = bar.cornerCurve
    originalMasks = bar.masksToBounds
    observations.append(bar.observe(\.bounds, options: []) { [weak self] _, _ in self?.reapply() })
    observations.append(
      bar.observe(\.backgroundColor, options: []) { [weak self] _, _ in self?.reapply() })
    if let shape = bar as? CAShapeLayer {
      observations.append(
        shape.observe(\.fillColor, options: []) { [weak self] _, _ in self?.reapply() })
    }
    if let gradient = bar as? CAGradientLayer {
      observations.append(
        gradient.observe(\.colors, options: []) { [weak self] _, _ in self?.reapply() })
    }
  }

  private func reapply() {
    guard !updating, let bar else { return }
    updating = true
    defer { updating = false }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if bar.bounds.height > 0 {
      let radius = bar.bounds.height / 2
      if bar.cornerRadius != radius { bar.cornerRadius = radius }
      if bar.cornerCurve != .circular { bar.cornerCurve = .circular }
      if !bar.masksToBounds { bar.masksToBounds = true }
    }
    if let desiredColor {
      if let gradient = bar as? CAGradientLayer {
        let stops = Array(repeating: desiredColor, count: max(2, gradient.colors?.count ?? 2))
        gradient.colors = stops
      } else if let shape = bar as? CAShapeLayer {
        if shape.fillColor != desiredColor { shape.fillColor = desiredColor }
      } else if bar.backgroundColor != desiredColor {
        bar.backgroundColor = desiredColor
      }
      appliedColor = desiredColor
    } else if appliedColor != nil {
      restoreColor(on: bar)
      appliedColor = nil
    }
    CATransaction.commit()
  }

  private func restoreColor(on bar: CALayer) {
    if let gradient = bar as? CAGradientLayer {
      gradient.colors = originalGradientColors
    } else if let shape = bar as? CAShapeLayer {
      shape.fillColor = originalShapeColor
    } else {
      bar.backgroundColor = originalColor
    }
  }

  func update(color: NSColor?) {
    desiredColor = Art.chromatic(color)?.cgColor
    reapply()
  }

  func remove() {
    observations.forEach { $0.invalidate() }
    observations.removeAll()
    guard let bar else { return }
    updating = true
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if appliedColor != nil { restoreColor(on: bar) }
    bar.cornerRadius = originalRadius
    bar.cornerCurve = originalCurve
    bar.masksToBounds = originalMasks
    CATransaction.commit()
    updating = false
    appliedColor = nil
    desiredColor = nil
  }
}

@objc(RTIconPicker) final class IconPicker: NSObject {
  private static var menuObserver: NSObjectProtocol?
  private static weak var contextRow: NSView?
  private static var contextID: String?
  private static weak var editorPanel: NSView?
  private static weak var editorList: NSView?
  private final class FolderButton: NSButton {
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
  }
  private static weak var editorButton: FolderButton?
  private static var originalName: String?
  private static var editorID: String?
  private static var editorTint: FolderTint?

  private static func clearEditor() {
    editorTint?.remove()
    editorTint = nil
    editorPanel = nil
    editorList = nil
    editorButton?.removeFromSuperview()
    editorButton = nil
    originalName = nil
    editorID = nil
  }

  @objc(editorMoved:) static func editorMoved(_ panel: NSView) {
    if editorPanel === panel { clearEditor() }
    guard panel.window != nil else { return }
    DispatchQueue.main.async { [weak panel] in
      guard monitor != nil, let panel, let window = panel.window,
        let icon = child(panel, "folderIcon") as? CALayer ?? panel.layer?.sublayers?.first(where: {
          $0.frame.size == CGSize(width: 20, height: 20) && $0.frame.minY < 32
        }) else { return }
      let folder = child(panel, "folder")
      func folderID(_ value: Any?) -> String? { text(value as? UUID ?? raw(value) as? UUID) }
      let modelID = folderID(child(folder, "id") ?? folder)
      for list in RTViews(RTRadianTabList) {
        let owner = child(list, "folderEditor")
        let ownsPanel = (child(owner, "view") as? NSView) === panel
        guard ownsPanel || list.window === window.parent || list === editorList,
          let id = (ownsPanel ? folderID(child(owner, "folderID")) : nil)
            ?? modelID ?? (list === editorList ? editorID : nil),
          items(list).contains(where: { $0.2 && $0.1 == id }) else { continue }
        clearEditor()
        editorPanel = panel
        editorList = list
        editorID = id
        originalName = (child(panel, "nameField") as? NSTextField)?.stringValue
        let button = FolderButton(frame: icon.frame.insetBy(dx: -4, dy: -4))
        button.title = ""
        button.isBordered = false
        button.isTransparent = true
        button.toolTip = "Change icon and color"
        button.setAccessibilityLabel(button.toolTip)
        button.target = IconPicker.self
        button.action = #selector(pickFromEditor(_:))
        panel.addSubview(button)
        editorButton = button
        if let value = choices[id], value.count == 2 {
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          let tint = FolderTint(icon, value, expanded: false)
          editorTint = tint
          tint.followArtwork(in: panel)
          tint.update(open: false, scale: window.backingScaleFactor)
          CATransaction.commit()
        }
        return
      }
    }
  }

  @objc private static func pickFromEditor(_ sender: NSButton) {
    guard sender === editorButton, let panel = editorPanel, let window = panel.window,
      let list = editorList, let id = editorID,
      let field = child(panel, "nameField") as? NSTextField else { return }
    if field.currentEditor() == nil { window.makeFirstResponder(field) }
    guard let editor = field.currentEditor() else { return }
    let command = editor.string == originalName ? "cancelOperation:" : "insertNewline:"
    editor.doCommand(by: NSSelectorFromString(command))

    // Return and Escape dismiss asynchronously. Wait for the native panel to leave.
    func present(_ remaining: Int) {
      guard monitor != nil, list.window != nil, editorPanel == nil || editorPanel === panel,
        pop == nil else { return }
      if panel.window === window && window.isVisible {
        if remaining > 0 {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { present(remaining - 1) }
        }
        return
      }
      guard let row = items(list).first(where: { $0.2 && $0.1 == id })?.0,
        row.window != nil else { return }
      show(row, id, true)
    }
    DispatchQueue.main.async { present(40) }
  }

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

  @objc static var refreshLists: (() -> Void)?
  private static var monitor: Any?, pop: NSPopover?
  private final class PopoverDelegate: NSObject, NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
      guard let closed = notification.object as? NSPopover, closed === IconPicker.pop else { return }
      IconPicker.pop = nil
      Art.trim()
    }
  }
  private static let popoverDelegate = PopoverDelegate()
  private static let pending = NSHashTable<NSView>.weakObjects()
  private static var scheduled = false

  // A layout pass can touch dozens of rows. Reconcile each affected list once.
  @objc static func invalidateList(_ list: NSView) {
    guard monitor != nil || tileTintEnabled || !decorated.isEmpty || !tintedFolders.isEmpty
      || !tintedTiles.isEmpty || !tintedBars.isEmpty
    else {
      return
    }
    pending.add(list)
    guard !scheduled else { return }
    scheduled = true
    DispatchQueue.main.async {
      scheduled = false
      let lists = pending.allObjects
      pending.removeAllObjects()
      guard monitor != nil || tileTintEnabled || !decorated.isEmpty || !tintedFolders.isEmpty
        || !tintedTiles.isEmpty || !tintedBars.isEmpty
      else { return }
      refresh(lists)
    }
  }
  private static var tileTintEnabled = false
  private static var syncingRow = false
  private static let tileCache = NSMapTable<NSView, NSString>.weakToStrongObjects()
  private static var choices = prefs.dictionary(forKey: "dooItems") as? [String: [String]] ?? [:]
  private static var tintedFolders = [ObjectIdentifier: FolderTint]()
  private static var tintedTiles = [ObjectIdentifier: TileTint]()
  private static var tintedBars = [ObjectIdentifier: LoadingBarStyle]()
  private static var decorated = [ObjectIdentifier: Decoration]()
  private static func tileID(for row: NSView, in list: NSView) -> String? {
    if let cached = tileCache.object(forKey: row) as String? { return cached }
    for (k, v) in pairs(child(list, "tiles")) where (v as? NSView) === row {
      let item = Mirror(reflecting: k).children.first?.value
      if let id = text(item as? UUID ?? raw(item) as? UUID) {
        tileCache.setObject(id as NSString, forKey: row)
        return id
      }
      break
    }
    return nil
  }
  private static func applyLoadingBar(
    _ row: NSView, stored: [String]?, color: NSColor?, dark: Bool, in view: NSView
  ) -> ObjectIdentifier? {
    guard let bar = child(child(row, "loading"), "bar") as? CALayer else { return nil }
    let barKey = ObjectIdentifier(bar)
    let style = tintedBars[barKey] ?? {
      let created = LoadingBarStyle(bar)
      tintedBars[barKey] = created
      return created
    }()
    style.list = view
    let barColor = stored.map { Art.color(Art.legible($0[1], dark: dark)) } ?? color
    style.update(color: barColor)
    return barKey
  }
  @objc(syncRow:inList:) static func syncRow(_ row: NSView, in list: NSView) {
    guard tileTintEnabled, !syncingRow, row.window != nil else { return }
    syncingRow = true
    defer { syncingRow = false }
    let key = ObjectIdentifier(row)
    guard let id = tileID(for: row, in: list) else { return }
    let dark = row.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let stored = monitor != nil ? choices[id].flatMap { $0.count == 2 ? $0 : nil } : nil
    let (layers, _) = faviconLayers(in: row)
    let color = stored.map { Art.color($0[1]) }
      ?? (activeFavicon(from: layers)?.1 ?? fallbackFaviconImage(in: row)).flatMap {
        Art.dominantColor(of: $0)
      }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    _ = applyLoadingBar(row, stored: stored, color: color, dark: dark, in: list)
    if RTBool(row, "isSelected") {
      applyTileTint(row, stored: stored, layers: layers, color: color, dark: dark, in: list)
    } else if let existing = tintedTiles.removeValue(forKey: key) {
      existing.remove()
    }
    CATransaction.commit()
  }
  private static func applyTileTint(
    _ row: NSView, stored: [String]?, layers: [CALayer?], color: NSColor?, dark: Bool,
    in view: NSView
  ) {
    let rowKey = ObjectIdentifier(row)
    let tint = tintedTiles[rowKey] ?? {
      let created = TileTint(row)
      tintedTiles[rowKey] = created
      return created
    }()
    tint.list = view
    if stored != nil {
      tint.observeFavicons([], onChange: {})
      tint.update(color: color, dark: dark, selected: true)
    } else {
      tint.observeFavicons(layers) { [weak view] in
        if let view { invalidateList(view) }
      }
      tint.update(color: color, dark: dark, selected: true)
    }
  }
  @objc static func setTileTint(_ enabled: Bool) {
    tileTintEnabled = enabled
    if !enabled {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      tintedTiles.values.forEach { $0.remove() }
      tintedTiles.removeAll()
      tintedBars.values.forEach { $0.remove() }
      tintedBars.removeAll()
      CATransaction.commit()
    }
  }
  @objc static func setActive(_ active: Bool) {
    if let monitor {
      NSEvent.removeMonitor(monitor)
      Self.monitor = nil
    }
    if let menuObserver { NotificationCenter.default.removeObserver(menuObserver) }
    menuObserver = nil
    clearEditor()
    contextRow = nil
    contextID = nil
    pending.removeAllObjects()
    pop?.close()
    pop = nil
    Art.trim()
    decorated.values.forEach { $0.remove() }
    decorated.removeAll()
    tintedFolders.values.forEach { $0.remove() }
    tintedFolders.removeAll()
    if !active {
      if tileTintEnabled { refreshLists?() }
      return
    }
    menuObserver = NotificationCenter.default.addObserver(
      forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
    ) { note in
      if let menu = note.object as? NSMenu { addMenuItem(menu) }
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { e in
      contextID = nil
      let flags = e.modifierFlags.intersection([.option, .shift, .command, .control])
      if editorPanel == nil {
        editorList = nil
        editorID = nil
      }
      let context = e.type == .rightMouseDown || flags == [.control]
      guard context || flags == [.option],
        let w = e.window, let root = w.contentView
      else { return e }
      var hit = root.hitTest(
        root.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow)
      while let row = hit {
        if NSStringFromClass(type(of: row)) == "Radian.SidebarTabListView" {
          for (view, id, folder, _) in items(row)
          where view.bounds.contains(view.convert(e.locationInWindow, from: nil)) {
            if context {
              if folder {
                editorList = row
                editorID = id
              } else {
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

  }
  private static func items(_ list: NSView) -> [(NSView, String, Bool, Bool)] {
    var result = [(NSView, String, Bool, Bool)]()
    for group in ["folderRows", "rows", "tiles"] {
      for (key, v) in pairs(child(list, group)) {
        let folder = group == "folderRows"
        let tile = group == "tiles"
        let item: Any? = folder ? key : Mirror(reflecting: key).children.first?.value
        if let id = text(item as? UUID ?? raw(item) as? UUID), let view = v as? NSView {
          result.append((view, id, folder, tile))
        }
      }
    }
    return result
  }
  private static func show(_ row: NSView, _ id: String, _ folder: Bool) {
    pop?.close()
    let v =
      choices[id].flatMap { $0.count == 2 ? $0 : nil }
      ?? (folder ? ["folder-default", FolderTint.nativeBlue] : ["star", "4285F4"])
    let panel = PickerPanel(
      folderLayer: folder ? child(row, "iconLayer") as? CALayer : nil,
      expanded: folder && (child(row, "expanded") as? Bool ?? false),
      folder: folder,
      save: { [weak row] result in
        choices[id] = result
        prefs.set(choices, forKey: "dooItems")
        pop?.close()
        row?.needsDisplay = true
        refreshLists?()
      }, name: v[0], tint: Color(nsColor: Art.color(v[1])))
    let p = NSPopover()
    pop = p
    p.delegate = popoverDelegate
    p.behavior = .transient
    p.contentViewController = NSHostingController(rootView: panel)
    p.show(relativeTo: row.bounds, of: row, preferredEdge: .maxX)
  }
  private static func faviconLayers(in row: NSView) -> (layers: [CALayer?], placeholders: [ObjectIdentifier: CGRect]) {
    var layers =
      ["pageFavicon", "savedFavicon", "markFavicon"].map { key -> CALayer? in
        let object = child(row, key)
        if let image = child(object, "image") as? CALayer { return image }
        return child(object, "presence") as? CALayer ?? object as? CALayer
      }
    var placeholderFrames = [ObjectIdentifier: CGRect]()
    // Radian draws loaded favicons and fallback globes in separate planes.
    // Pinned tiles nest these planes inside the glass content view.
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
    return (layers, placeholderFrames)
  }
  private static func activeFavicon(from layers: [CALayer?]) -> (CALayer, CGImage)? {
    for case let layer? in layers where !layer.isHidden && layer.opacity > 0.01 {
      if let img = Art.cgImage(from: layer.contents) { return (layer, img) }
    }
    return nil
  }
  private static func fallbackFaviconImage(in row: NSView) -> CGImage? {
    if let shown = child(child(row, "pageFavicon"), "shownImage"),
      let img = Art.cgImage(from: shown)
    {
      return img
    }
    if let fav = child(child(row, "tab"), "_favicon"),
      let img = Art.cgImage(from: child(fav, "_image"))
    {
      return img
    }
    return nil
  }
  private static func refresh(_ lists: [NSView]) {
    guard
      tileTintEnabled || !choices.isEmpty || !decorated.isEmpty || !tintedFolders.isEmpty
        || !tintedTiles.isEmpty || !tintedBars.isEmpty
    else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    var seen = Set<ObjectIdentifier>()
    var seenTiles = Set<ObjectIdentifier>()
    var seenBars = Set<ObjectIdentifier>()
    let changed = Set(lists.map(ObjectIdentifier.init))
    let pickerOn = monitor != nil
    for view in lists where view.window != nil {
      for (row, id, folder, tile) in items(view) {
        let stored = pickerOn ? choices[id].flatMap { $0.count == 2 ? $0 : nil } : nil
        if folder {
          guard let stored, let layer = child(row, "iconLayer") as? CALayer else { continue }
          let open = child(row, "expanded") as? Bool ?? false
          let key = ObjectIdentifier(layer)
          seen.insert(key)
          if tintedFolders[key]?.target !== layer || tintedFolders[key]?.value != stored {
            tintedFolders[key]?.remove()
            tintedFolders[key] = FolderTint(layer, stored, expanded: open)
            tintedFolders[key]?.followArtwork(in: row)
          }
          tintedFolders[key]?.list = view
          tintedFolders[key]?.update(open: open, scale: row.window?.backingScaleFactor)
          continue
        }
        guard stored != nil || (tile && tileTintEnabled) else { continue }
        let dark = row.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let (layers, placeholderFrames) = faviconLayers(in: row)
        if tile && tileTintEnabled {
          tileCache.setObject(id as NSString, forKey: row)
          let color = stored.map { Art.color($0[1]) }
            ?? (activeFavicon(from: layers)?.1 ?? fallbackFaviconImage(in: row)).flatMap {
              Art.dominantColor(of: $0)
            }
          if let barKey = applyLoadingBar(
            row, stored: stored, color: color, dark: dark, in: view)
          {
            seenBars.insert(barKey)
          }
          let rowKey = ObjectIdentifier(row)
          if RTBool(row, "isSelected") {
            seenTiles.insert(rowKey)
            applyTileTint(row, stored: stored, layers: layers, color: color, dark: dark, in: view)
          } else if let existing = tintedTiles.removeValue(forKey: rowKey) {
            existing.remove()
          }
        }
        guard let stored else { continue }
        let v = [stored[0], Art.legible(stored[1], dark: dark)]
        for case let l? in layers where l.superlayer != nil && l.bounds.width > 0 {
          let k = ObjectIdentifier(l)
          guard seen.insert(k).inserted else { continue }
          if decorated[k]?.value != v || decorated[k]?.target !== l
            || decorated[k]?.blank !== l.mask || decorated[k]?.cover.superlayer !== l.superlayer
          {
            decorated[k]?.remove()

            decorated[k] = Decoration(l, v)
          }
          if let d = decorated[k] {
            d.list = view
            let frame = placeholderFrames[k] ?? l.frame
            if d.cover.frame != frame { d.cover.frame = frame }
            if d.cover.isHidden != l.isHidden { d.cover.isHidden = l.isHidden }
          }
        }
      }
    }
    func stale(_ list: NSView?) -> Bool {
      guard let list, list.window != nil else { return true }
      return changed.contains(ObjectIdentifier(list))
    }
    for k in tintedFolders.keys.filter({ !seen.contains($0) && stale(tintedFolders[$0]?.list) }) {
      tintedFolders.removeValue(forKey: k)?.remove()
    }
    for k in decorated.keys.filter({ !seen.contains($0) && stale(decorated[$0]?.list) }) {
      decorated.removeValue(forKey: k)?.remove()
    }
    for k in tintedTiles.keys.filter({ !seenTiles.contains($0) && stale(tintedTiles[$0]?.list) }) {
      tintedTiles.removeValue(forKey: k)?.remove()
    }
    for k in tintedBars.keys.filter({ !seenBars.contains($0) && stale(tintedBars[$0]?.list) }) {
      tintedBars.removeValue(forKey: k)?.remove()
    }
  }
}
