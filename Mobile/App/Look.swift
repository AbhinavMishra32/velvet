import SwiftUI
import CoreImage.CIFilterBuiltins

/// Sizes and small parts every screen shares.
enum Look {
    static let round: CGFloat = 12, card: CGFloat = 16
    /// A hair of light along the edge, so dark pictures don't sink into a dark page.
    static func hair(_ r: CGFloat) -> some View { RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(.white.opacity(0.13), lineWidth: 0.7).allowsHitTesting(false) }
    static func side(_ wide: Bool) -> CGFloat { wide ? 34 : 20 }
    /// Between two cards of a row.
    static func gap(_ wide: Bool) -> CGFloat { wide ? 20 : 12 }
    /// From clear to solid without an edge anybody could see.
    static func ease(_ c: Color = .black, from: UnitPoint = .top, to: UnitPoint = .bottom) -> LinearGradient { LinearGradient(stops: (0...16).map { let t = Double($0) / 16; return .init(color: c.opacity(t * t * t * (t * (t * 6 - 15) + 10)), location: t) }, startPoint: from, endPoint: to) }
}
/// A card gives way a little under the finger.
struct Touch: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.965 : 1).brightness(c.isPressed ? -0.04 : 0).animation(c.isPressed ? Motion.push : Motion.lift, value: c.isPressed).contentShape(Rectangle()) } }

/// A picture from the net. Until it is here its place is there already.
struct Art: View {
    let url: String?; var px = 700; var fit = ContentMode.fill, anchor = Alignment.center, bare = false
    @StateObject private var box = ImageBox()
    var body: some View {
        ZStack(alignment: anchor) {
            if !bare { Color(white: 0.11) }
            if let i = box.image ?? url.flatMap({ Images.shared.ready($0, px) }) { Image(decorative: i, scale: 1).resizable().aspectRatio(contentMode: fit).transition(.opacity) }
        }.task(id: url) { await box.load(url, px, clear: true) }
    }
}
/// The name of a film as its own lettering, and in plain words where there is none.
struct Sign: View {
    let title: Title; var high: CGFloat = 96, wide: CGFloat = 300, align = Alignment.center; @StateObject private var box = ImageBox(); @Own private var asked = false
    var body: some View {
        ZStack(alignment: align) {
            if let i = box.image { let k = min(wide / CGFloat(i.width), high / CGFloat(i.height)); Image(decorative: i, scale: 1).resizable().renderingMode(i.isDark ? .template : .original).foregroundStyle(.white).frame(width: CGFloat(i.width) * k, height: CGFloat(i.height) * k).shadow(color: .black.opacity(0.35), radius: 12) }
            else if asked { Text(title.name).font(.system(.largeTitle, weight: .bold)).multilineTextAlignment(align == .center ? .center : .leading).lineLimit(3).minimumScaleFactor(0.6) }
        }.frame(maxWidth: wide, minHeight: box.image == nil ? high * 0.5 : 0, alignment:   // as high as the logo itself: room kept free above a flat one would push away what stands there
                 align == .center ? .bottom : .bottomLeading)
            .task(id: title.id) { await box.load(title.sign, 900, clear: true); asked = true }.accessibilityElement().accessibilityLabel(title.name).accessibilityAddTraits(.isHeader)
    }
}
extension Motion { static let focus: Animation? = calm ? nil : .spring(response: 0.62, dampingFraction: 0.94) }
/// The one thing to do on a screen.
struct Main: ButtonStyle { var bare = false; func makeBody(configuration c: Configuration) -> some View { c.label.font(.headline).foregroundStyle(.black).frame(minHeight: 50).background(.white.opacity(bare ? 0 : 1), in: Capsule()).scaleEffect(c.isPressed ? 0.97 : 1).opacity(c.isPressed ? 0.85 : 1).animation(c.isPressed ? Motion.push : Motion.lift, value: c.isPressed) } }
/// A heading that opens everything beneath it on a page of its own.
struct Opening<Page: View>: View { let text: String; @ViewBuilder let page: () -> Page
    var body: some View { NavigationLink { page().navigationTitle(text).navigationBarTitleDisplayMode(.large).background(.black) } label: { HStack(spacing: 6) { Text(text).font(.title2.weight(.semibold)); Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(.secondary) }.frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(Touch()).padding(.vertical, -8).accessibilityAddTraits(.isHeader) } }
struct Head: View { let text: String; var small = ""; var body: some View { VStack(alignment: .leading, spacing: 2) { if !small.isEmpty { Text(small).font(.subheadline).foregroundStyle(.secondary) }; Text(text).font(.title2.weight(.semibold)) }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader) } }
/// The formats worth showing off, as marks. Stereo, surround and 1080p are plain facts and only stand where versions are compared.
struct Marks: View {
    let labels: [String]; var all = false, fine = false, scale: CGFloat = 1; @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 13; private var k: CGFloat { (fine ? size * 0.84 : size) * scale }
    private static var known: [String: UIImage] = [:]
    /// The real logos, in the colour of the words around them.
    private static func logo(_ n: String) -> UIImage? { if let i = known[n] { return i }; let i = Bundle.main.url(forResource: "logo-" + n, withExtension: "png").flatMap { UIImage(contentsOfFile: $0.path) }?.withRenderingMode(.alwaysTemplate); known[n] = i; return i }
    var body: some View {
        let light = labels.first { $0.hasPrefix("HDR") || $0 == "HLG" }, vision = labels.contains("Dolby Vision"), atmos = labels.contains { $0.contains("Atmos") && !$0.contains("TrueHD") }
        HStack(spacing: k * (fine ? 0.8 : 1.05)) {
            if labels.contains("4K") { if fine { solid("4K") } else { frame("4K") } } else if all, let r = labels.first(where: { ["1080p", "720p", "SD"].contains($0) }) { frame(r) }
            if let light { if light == "HDR10+" { mark("hdr10plus", light, 0.74) } else if light == "HDR10" { mark("hdr10", light, 0.74) } else { frame(light) } }
            if vision { mark("vision", "Dolby Vision", fine ? 1.5 : 1.75) }; if atmos { mark("atmos", "Dolby Atmos", fine ? 1.5 : 1.75) } else if all, labels.contains("Surround") { frame("Surround") }
        }.lineLimit(1).fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(labels.joined(separator: ", "))
    }
    @ViewBuilder private func mark(_ n: String, _ word: String, _ high: CGFloat) -> some View { if let i = Self.logo(n) { Image(uiImage: i).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(height: k * high) } else { frame(word) } }
    private func solid(_ t: String) -> some View { Text(t).font(.system(size: k * 0.92, weight: .heavy)).blendMode(.destinationOut).padding(.horizontal, k * 0.4).frame(height: k * 1.3).background(in: RoundedRectangle(cornerRadius: k * 0.28, style: .continuous)).backgroundStyle(.foreground).compositingGroup() }
    private func frame(_ t: String) -> some View { Text(t).font(.system(size: k * 0.8, weight: .bold)).padding(.horizontal, k * 0.36).frame(height: k * 1.25).overlay { RoundedRectangle(cornerRadius: k * 0.28, style: .continuous).strokeBorder(lineWidth: 1.2) } }
}

// MARK: the lens. Whatever leaves goes out of focus, whatever comes is pulled into focus. Only for the eye: nothing waits for it
extension View {
    /// The parts of a page settle one after another.
    func arrives(_ i: Int) -> some View { modifier(Arrive(place: i)) }
    /// A large picture you scroll away from: it stays behind a little, goes out of focus and gets darker. Pulled down, it grows.
    func recedes() -> some View { visualEffect { c, g in let y = g.frame(in: .scrollView(axis: .vertical)).minY, h = max(1, g.size.height), p = min(1, max(0, -y / h)), calm = Motion.calm
        return c.scaleEffect(y > 0 ? 1 + y / h : 1, anchor: .bottom).blur(radius: calm ? 0 : p * p * 34).brightness(-0.22 * p).offset(y: y < 0 && !calm ? -y * 0.28 : 0) } }
    /// Pages side by side, or one above the other: between two of them the focus passes from one to the next.
    func focuses(_ axis: Axis) -> some View { visualEffect { c, g in let f = g.frame(in: .scrollView(axis: axis)), p = axis == .horizontal ? f.minX / max(1, f.width) : f.minY / max(1, f.height), a = min(1, abs(p)), calm = Motion.calm
        return c.blur(radius: calm ? 0 : sin(a * .pi / 2) * 22).scaleEffect(calm ? 1 : 1 + 0.10 * a) } }
    /// Rows come up out of the depth of the page.
    func rises() -> some View { scrollTransition(.interactive(timingCurve: .easeOut), axis: .vertical) { c, p in let a = Motion.calm ? 0 : max(0, p.value); return c.opacity(1 - 0.75 * a).scaleEffect(1 - 0.07 * a, anchor: .top).offset(y: 26 * a) } }
}
private struct Arrive: ViewModifier { let place: Int; @Own private var on = false
    func body(content: Content) -> some View { let off = !on && !Motion.calm
        content.opacity(on ? 1 : 0).offset(y: off ? 8 : 0).onAppear { withAnimation(.easeOut(duration: 0.5).delay(0.05 + 0.05 * Double(place))) { on = true } } } }

extension CGImage {
    private static let kit = CIContext(options: [.cacheIntermediates: false])
    /// The picture at the top of a taller card. From its middle on it goes softer and softer, and what is left of it runs on, darker, under the words.
    func sinking(_ w: CGFloat, _ h: CGFloat, _ all: CGFloat) -> CGImage? { let s: CGFloat = 2, k = max(w * s / CGFloat(width), h * s / CGFloat(height)), H = all * s, top = h * s
        var i = CIImage(cgImage: self).transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true); i = i.transformed(by: .init(translationX: (w * s - i.extent.width) / 2 - i.extent.minX, y: H - top - (i.extent.height - top) / 2 - i.extent.minY)).cropped(to: CGRect(x: 0, y: H - top, width: w * s, height: top)).clampedToExtent()
        func ramp(_ from: CGFloat, _ to: CGFloat, _ a: CIColor, _ b: CIColor) -> CIImage? { let g = CIFilter.smoothLinearGradient(); g.point0 = CGPoint(x: 0, y: from); g.point1 = CGPoint(x: 0, y: to); g.color0 = a; g.color1 = b; return g.outputImage }
        let f = CIFilter.maskedVariableBlur(); f.inputImage = i; f.mask = ramp(H - top * 0.5, H - top * 1.12, .black, .white); f.radius = Float(w * 0.16); guard let b = f.outputImage else { return nil }
        let m = CIFilter.multiplyBlendMode(); m.inputImage = ramp(H - top * 0.55, H - top * 1.1, .white, CIColor(red: 0.36, green: 0.36, blue: 0.36)); m.backgroundImage = b; let r = CGRect(x: 0, y: 0, width: w * s, height: H); return m.outputImage.flatMap { Self.kit.createCGImage($0.cropped(to: r), from: r) } }
}
