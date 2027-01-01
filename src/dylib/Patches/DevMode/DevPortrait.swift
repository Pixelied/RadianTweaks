import SwiftUI
import UniformTypeIdentifiers

struct DevBackdrop {
    enum Kind: String, CaseIterable { case gradient = "Gradient", solid = "Solid", image = "Photo" }
    var kind = Kind.gradient
    var hue = 0.61
    var photo: NSImage?
    var inset = 0.075
    var radius = 16.0
    var shadow = 0.32

    @ViewBuilder var paint: some View {
        switch kind {
        case .image:
            if let photo { Image(nsImage: photo).resizable().scaledToFill() }
        case .solid: Color(hue: hue, saturation: 0.32, brightness: 0.98)
        case .gradient:
            LinearGradient(colors: [Color(hue: hue, saturation: 0.30, brightness: 1),
                                    Color(hue: hue, saturation: 0.72, brightness: 0.94),
                                    Color(hue: (hue+0.115).truncatingRemainder(dividingBy: 1), saturation: 0.76, brightness: 0.61)],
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

struct DevBackdropControls: View {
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
                GeometryReader { g in
                    let span = max(1,g.size.width-22)
                    let hue = Color(hue:style.hue,saturation:0.74,brightness:0.96)
                    ZStack(alignment:.leading) {
                        Capsule().fill(LinearGradient(colors:(0...24).map {
                            Color(hue:Double($0)/24,saturation:0.34,brightness:0.90)
                        },startPoint:.leading,endPoint:.trailing))
                        .frame(height:10)
                        .overlay(Capsule().strokeBorder(.black.opacity(0.08),lineWidth:0.5))
                        .padding(.horizontal,3.5)
                        Circle().fill(hue).frame(width:22,height:22)
                            .overlay(Circle().strokeBorder(.white,lineWidth:3))
                            .shadow(color:.black.opacity(0.28),radius:2,y:1)
                            .offset(x:style.hue*span)
                    }
                    .frame(height:26).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged {
                        style.hue = min(1,max(0,($0.location.x-11)/span))
                    })
                }.frame(height:26)
                    .accessibilityElement()
                    .accessibilityLabel("Hue")
                    .accessibilityValue(String(Int(style.hue*360))+"°")
                    .accessibilityAdjustableAction { direction in
                        style.hue = min(1,max(0,style.hue+(direction == .increment ? 1 : -1)/36.0))
                    }
            }
        }
        VStack(spacing:3) {
            adjust("Padding", $style.inset, 0.03...0.24, String(Int((style.inset*100).rounded()))+"%")
            adjust("Corners", $style.radius, 0...36, String(Int(style.radius.rounded())))
            adjust("Shadow", $style.shadow, 0...0.6, String(Int((style.shadow*100).rounded()))+"%")
        }.font(.system(size:12))
    }
    private func adjust(_ name:String, _ value:Binding<Double>, _ range:ClosedRange<Double>, _ label:String) -> some View {
        // Both rails and value origins stay fixed as the number of digits changes.
        HStack(spacing:8) {
            Text(name).foregroundStyle(.secondary).frame(width:47,alignment:.leading)
            DevParameter(value:value,range:range,name:name,display:label)
            Text(label).monospacedDigit().frame(width:27,alignment:.leading)
        }.frame(height:22)
    }
}

/// Fixed-size thumb with a larger pointer target and the same keyboard and
/// accessibility increments as the values printed beside it.
private struct DevParameter: View {
    @Binding var value:Double
    let range:ClosedRange<Double>
    let name:String
    let display:String
    @FocusState private var focused:Bool
    private var span:Double { range.upperBound - range.lowerBound }
    private func step(_ direction:Double) {
        let unit = span > 1 ? 1.0 : 0.01
        value = min(range.upperBound,max(range.lowerBound,((value/unit).rounded()+direction)*unit))
    }
    var body:some View {
        GeometryReader { geo in
            let travel = max(1,geo.size.width-14)
            let x = travel * min(1,max(0,(value-range.lowerBound)/span))
            ZStack(alignment:.leading) {
                Capsule().fill(.primary.opacity(0.14)).frame(height:4)
                Capsule().fill(Color.accentColor).frame(width:x+7,height:4)
                Circle().fill(.white)
                    .overlay(Circle().strokeBorder(focused ? Color.accentColor.opacity(0.55) : .black.opacity(0.14),lineWidth:focused ? 1 : 0.5))
                    .shadow(color:.black.opacity(0.24),radius:1.5,y:1)
                    .frame(width:14,height:14).offset(x:x)
            }.frame(height:22).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged { event in
                focused = true
                value = range.lowerBound + span*min(1,max(0,(event.location.x-7)/travel))
            })
        }.frame(height:22)
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .accessibilityElement().accessibilityLabel(name).accessibilityValue(display)
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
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
            }.frame(height:162)
                // The system popover has a 22 pt radius and a 14 pt content inset.
                .background(.primary.opacity(0.09),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.primary.opacity(0.09),lineWidth:0.5))
            DevBackdropControls(style: $style)
            Button { capture(style) } label: {
                Label("Start capture", systemImage:"camera").frame(maxWidth:.infinity)
            }.controlSize(.large).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
        }.padding(14).frame(width: 308).background(Color(nsColor:.windowBackgroundColor).opacity(0.86))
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
