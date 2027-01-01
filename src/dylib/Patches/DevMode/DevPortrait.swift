import SwiftUI
import UniformTypeIdentifiers

struct DevBackdrop {
    enum Kind: String, CaseIterable { case gradient = "Gradient", solid = "Solid", image = "Photo" }
    var kind = Kind.gradient
    var hue = 0.61
    var solidHue = 0.61
    var customStart: DevTone?
    var customEnd: DevTone?
    var start: DevTone {
        get { customStart ?? DevTone(hue:hue,saturation:0.30,brightness:1) }
        set { customStart = newValue }
    }
    var end: DevTone {
        get { customEnd ?? DevTone(hue:(hue+0.115).truncatingRemainder(dividingBy:1),saturation:0.76,brightness:0.61) }
        set { customEnd = newValue }
    }
    var isPreset: Bool { customStart == nil && customEnd == nil }
    var gradientColors: [Color] {
        // Preserve the original three-stop presets until an endpoint is edited.
        isPreset ? [start.color,Color(hue:hue,saturation:0.72,brightness:0.94),end.color] : [start.color,end.color]
    }
    var photo: NSImage?
    var inset = 0.075
    var radius = 16.0
    var shadow = 0.32

    @ViewBuilder var paint: some View {
        switch kind {
        case .image:
            if let photo { Image(nsImage: photo).resizable().scaledToFill() }
        case .solid: Color(hue: solidHue, saturation: 0.32, brightness: 0.98)
        case .gradient:
            LinearGradient(colors:gradientColors,
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    @MainActor static func chooseImage() -> NSImage? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url),
              image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        return image
    }
}

/// Share AppKit's pointer tracking between the floating tools and inspectors.
/// SwiftUI owns the actual value, including cancellation of the photo picker.
struct DevOptions<Value: RawRepresentable & Equatable>: View where Value.RawValue == String {
    let title: String
    let values: [Value]
    let symbols: [String]
    @Binding var selection: Value

    init(_ title:String, values:[Value], symbols:[String] = [], selection:Binding<Value>) {
        self.title = title
        self.values = values
        self.symbols = symbols
        _selection = selection
    }

    var body: some View {
        Strip(options:self)
            .frame(maxWidth:.infinity).frame(height:26).padding(3)
            .background(.primary.opacity(0.036),in:RoundedRectangle(cornerRadius:11))
    }

    private struct Strip: NSViewRepresentable {
        let options: DevOptions
        func makeNSView(context:Context) -> DevChoice {
            let view = DevChoice(options.values.map(\.rawValue),symbols:options.symbols,equalWidths:true) { _ in }
            view.setAccessibilityLabel(options.title)
            return view
        }
        func updateNSView(_ view:DevChoice, context:Context) {
            view.changed = { [weak view, options] index in
                let value = options.values[index]
                options.selection = value
                if options.selection != value { view?.restoreSelection() }
            }
            if let index = options.values.firstIndex(of:options.selection) { view.select(index) }
        }
        func sizeThatFits(_ proposal:ProposedViewSize, nsView:DevChoice, context:Context) -> CGSize? {
            CGSize(width:proposal.width ?? nsView.intrinsicContentSize.width,height:DevStrip.side)
        }
    }
}

/// Keep the hue when a color is temporarily grey or black.
struct DevTone: Equatable {
    var hue: Double
    var saturation: Double
    var brightness: Double
    var color: Color { Color(hue:hue, saturation:saturation, brightness:brightness) }

    var hex: String {
        let rgb = NSColor(color).usingColorSpace(.sRGB) ?? .black
        return String(format:"#%02X%02X%02X", Int((rgb.redComponent*255).rounded()),
                      Int((rgb.greenComponent*255).rounded()), Int((rgb.blueComponent*255).rounded()))
    }
    mutating func apply(_ text: String) {
        var input = text.trimmingCharacters(in:.whitespacesAndNewlines)
        if input.first == "#" { input.removeFirst() }
        guard input.count == 6, input.allSatisfy(\.isHexDigit), let value = Int(input,radix:16) else { return }
        let rgb = NSColor(srgbRed:Double(value>>16)/255, green:Double((value>>8)&255)/255, blue:Double(value&255)/255, alpha:1)
        if rgb.saturationComponent > 0 { hue = rgb.hueComponent }
        saturation = rgb.saturationComponent
        brightness = rgb.brightnessComponent
    }
}

private struct DevHueRail: View {
    @Binding var hue: Double
    @GestureState private var dragging = false
    @DevState private var grabOffset: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        GeometryReader { geometry in
            let span = max(1,geometry.size.width - 26)
            let lifted = dragging && !reduced
            let knob = RoundedRectangle(cornerRadius:8,style:.continuous)
            ZStack(alignment:.leading) {
                Capsule().fill(LinearGradient(colors:(0...24).map {
                    Color(hue:Double($0)/24,saturation:0.68,brightness:0.98)
                },startPoint:.leading,endPoint:.trailing))
                .frame(height:lifted ? 19 : 15)
                .overlay(Capsule().strokeBorder(.black.opacity(0.08),lineWidth:0.5))
                .padding(.horizontal,3)
                .animation(reduced ? nil : .easeOut(duration:0.14),value:dragging)
                knob.fill(Color(hue:hue,saturation:0.74,brightness:0.96))
                    .frame(width:26,height:21)
                    .overlay(knob.strokeBorder(.white,lineWidth:2.5))
                    .shadow(color:.black.opacity(0.24),radius:lifted ? 3 : 1.5,y:1)
                    .scaleEffect(lifted ? 1.13 : 1)
                    .animation(reduced ? nil : .easeOut(duration:0.14),value:dragging)
                    .offset(x:hue*span)
            }
            .frame(height:26).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { drag in
                    if grabOffset == nil {
                        let distance = drag.startLocation.x - (13 + hue * span)
                        grabOffset = abs(distance) <= 13 ? distance : 0
                    }
                    hue = min(1,max(0,(drag.location.x-13-(grabOffset ?? 0))/span))
                })
            .onChange(of:dragging) { if !dragging { grabOffset = nil } }
        }.frame(height:26)
        .accessibilityElement().accessibilityLabel("Hue")
        .accessibilityValue(String(Int((hue*360).rounded()))+"°")
        .accessibilityAdjustableAction { direction in
            hue = min(1,max(0,hue+(direction == .increment ? 1 : -1)/36))
        }
    }
}

private struct DevStop: View {
    @Binding var tone: DevTone
    let name: String
    let active: Bool
    let select: () -> Void
    @DevState private var editing = false
    @DevState private var hex = ""
    var body: some View {
        Button {
            if active { hex = tone.hex; editing = true }
            else { select() }
        } label: {
            RoundedRectangle(cornerRadius:6).fill(tone.color)
                .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.primary.opacity(0.15),lineWidth:0.5))
                .frame(width:19,height:19).padding(2)
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(active ? Color.accentColor : .clear,lineWidth:1.5))
                .frame(width:25,height:26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name).accessibilityValue(tone.hex)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(active ? "Edit "+name.lowercased()+" brightness, saturation or hex" : "Select "+name.lowercased()+" for the hue slider")
        .popover(isPresented:$editing) {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text(name).fontWeight(.medium)
                    Spacer()
                    TextField("Hex",text:$hex).monospaced().textFieldStyle(.plain)
                        .frame(width:72).padding(.vertical,4).padding(.horizontal,6)
                        .background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:7))
                        .onSubmit {
                            if hex != tone.hex { tone.apply(hex) }
                            hex = tone.hex
                        }
                }
                DevHueRail(hue:$tone.hue)
                Grid(horizontalSpacing:10,verticalSpacing:9) {
                    GridRow {
                        Text("Saturation").gridColumnAlignment(.leading)
                        Slider(value:$tone.saturation).accessibilityLabel("Saturation")
                    }
                    GridRow {
                        Text("Brightness")
                        Slider(value:$tone.brightness).accessibilityLabel("Brightness")
                    }
                }.controlSize(.small)
            }
            .onChange(of:tone) { hex = tone.hex }
            .onDisappear { if hex != tone.hex { tone.apply(hex) } }
            .padding(14).frame(width:230)
            .background(Color(nsColor:.windowBackgroundColor).opacity(0.75))
        }
    }
}

struct DevBackdropControls: View {
    @DevState private var editingEnd = false
    @Binding var style: DevBackdrop
    private var kind:Binding<DevBackdrop.Kind> {
        Binding(get:{style.kind},set:{ value in
            if value == .image && style.photo == nil {
                guard let photo = DevBackdrop.chooseImage() else { return }
                style.photo = photo
            }
            style.kind = value
        })
    }
    var body:some View {
        VStack(spacing:8) {
            DevOptions("Background",values:[.solid,.gradient,.image],
                       symbols:["circle.fill","circle.lefthalf.filled","photo"],selection:kind)
            if style.kind == .image {
                Button("Choose another image…") {
                    if let photo = DevBackdrop.chooseImage() { style.photo = photo }
                }.buttonStyle(.link).frame(height:26)
            } else {
                HStack(spacing:6) {
                    if style.kind == .gradient {
                        DevStop(tone:$style.start,name:"Start color",active:!editingEnd) { editingEnd = false }
                        DevStop(tone:$style.end,name:"End color",active:editingEnd) { editingEnd = true }
                        DevHueRail(hue:editingEnd ? $style.end.hue : $style.start.hue)
                    } else {
                        DevHueRail(hue:$style.solidHue)
                    }
                }
            }
        }
        Grid(horizontalSpacing:10,verticalSpacing:9) {
            adjust("Padding", $style.inset, 0.03...0.24, String(Int((style.inset*100).rounded()))+"%")
            adjust("Corners", $style.radius, 0...36, String(Int(style.radius.rounded())))
            adjust("Shadow", $style.shadow, 0...0.6, String(Int((style.shadow*100).rounded()))+"%")
        }.controlSize(.small)
    }
    private func adjust(_ name:String, _ value:Binding<Double>, _ range:ClosedRange<Double>, _ label:String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            Slider(value:value,in:range).accessibilityLabel(name)
            Text(label).monospacedDigit().frame(width:27,alignment:.leading)
        }
    }
}

struct DevPortrait: View {
    let page: RTDevPage
    let viewport: CGSize
    let top: CGFloat
    @DevState var style: DevBackdrop
    let capture: (DevBackdrop) -> Void
    @DevState private var preview: NSImage?
    @DevState private var failed = false
    @Environment(\.accessibilityReduceMotion) var reduced
    @MainActor static func controller(page: RTDevPage, viewport: CGSize, top: CGFloat, initial: DevBackdrop, capture: @escaping (DevBackdrop) -> Void) -> NSViewController {
        NSHostingController(rootView: DevPortrait(page: page, viewport: viewport, top:top, style: initial, capture: capture))
    }
    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                if let preview {
                    GeometryReader { g in
                        let pixels = preview.size
                        let inset = min(pixels.width,pixels.height)*style.inset
                        let size = CGSize(width:pixels.width+2*inset,height:pixels.height+2*inset)
                        let k = min(g.size.width/size.width,g.size.height/size.height)
                        let unit = min(4,max(0.25,min(pixels.width,pixels.height)/420))
                        let r = min(inset*0.9,style.radius*unit)*k
                        Image(nsImage:preview).resizable().interpolation(.high)
                            .frame(width:pixels.width*k,height:pixels.height*k)
                            .clipShape(RoundedRectangle(cornerRadius:r))
                            .overlay(RoundedRectangle(cornerRadius:r).strokeBorder(.white.opacity(0.6),lineWidth:unit*k))
                            .shadow(color:.black.opacity(style.shadow),radius:inset*k*0.42,y:inset*k*0.16)
                            .padding(inset*k)
                            .background(style.paint).clipped()
                            .clipShape(RoundedRectangle(cornerRadius:8))
                            .shadow(color:.black.opacity(0.12),radius:5,y:2)
                            .position(x:g.size.width/2,y:g.size.height/2)
                    }.padding(10)
                } else if failed { Text("Preview unavailable") }
                else { ProgressView().controlSize(.small) }
            }.frame(height:162).background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:18))
            DevBackdropControls(style: $style)
            Button { capture(style) } label: {
                Label("Select what to capture", systemImage:"camera").frame(maxWidth:.infinity)
            }.controlSize(.large).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
        }.padding(14).frame(width: 308).background(Color(nsColor:.windowBackgroundColor).opacity(0.67))
            .animation(reduced ? nil : .easeOut(duration: 0.18), value: style.kind)
            .onAppear {
                page.request("Page.captureScreenshot", params:["format":"png","fromSurface":true]) { data in
                    guard let encoded = data?["data"] as? String, let bytes = Data(base64Encoded: encoded),
                          let cg = NSBitmapImageRep(data: bytes)?.cgImage, viewport.width > 0 else { failed = true; return }
                    let height = min(CGFloat(cg.height),round(viewport.height*CGFloat(cg.width)/viewport.width))
                    guard let crop = cg.cropping(to:CGRect(x:0,y:min(round(top*CGFloat(cg.width)/viewport.width),CGFloat(cg.height)-height),width:CGFloat(cg.width),height:height)) else { failed = true;return }
                    withAnimation(reduced ? nil : .easeOut(duration:0.16)) {
                        preview = NSImage(cgImage:crop,size:CGSize(width:crop.width,height:crop.height))
                    }
                }
            }
    }
}
