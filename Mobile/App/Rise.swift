import SwiftUI

/// The page turns into the player. The picture that stands on the page grows until it is the screen. On a phone it slips out of focus on the way, until only its light is left; in there it turns, and the system with it, and what comes back into focus is the film.
struct Rising<Picture: View>: View, Animatable {
    /// 0 on the page, 1 the whole screen.
    var open: CGFloat; let from: CGRect?, focus: CGFloat?, over: CGFloat, shape: CGSize, side: Double, phone: Bool, soft: Bool, still: Bool; @ViewBuilder let picture: (CGSize, CGSize) -> Picture
    nonisolated var animatableData: CGFloat { get { open } set { open = newValue } }
    static func cover(_ s: CGSize, _ box: CGSize) -> CGSize { let k = max(box.width / max(1, s.width), box.height / max(1, s.height)); return CGSize(width: s.width * k, height: s.height * k) }
    var body: some View { GeometryReader { g in
        let room = g.size, turned = phone && room.height > room.width, end = turned ? CGSize(width: room.height, height: room.width) : room, p = min(1, max(0, open)), o = phone ? Self.ease(p / 0.6) : p, dusk = soft && !Motion.calm ? 1 - Self.ease(p / 0.6) : 0, haze = max(26 * dusk, phone && !Motion.calm ? 74 * Self.ease(p / 0.34) * (1 - Self.ease((p - 0.68) / 0.3)) : 0)   // coming from the choice the picture is dark and out of focus already, and goes on from there
        let home = from ?? CGRect(origin: .zero, size: room), whole = Self.cover(shape, end), small = Self.cover(shape, home.size), k0 = small.width * over / max(1, whole.width)
        let start = focus.map { f -> CGFloat in let w = small.width * over; return w / 2 - min(max(w * (1 - 1 / over) / 2, w * f - home.width / 2), max(0, w - home.width - w * (1 - 1 / over) / 2)) - home.width / 2 } ?? 0
        let at = CGPoint(x: mix(home.midX, room.width / 2, o), y: mix(home.midY, room.height / 2, o)), page = from == nil ? 0 : max(0, 1 - o * 3)
        // While it turns it is as large as it must be to cover the whole screen, so no edge ever comes into sight: a camera that rolls, not a card that spins
        let spin = turned ? Double(Self.ease((p - 0.3) / 0.32)) : 0, a = spin * .pi / 2, off = 2 * hypot(at.x - room.width / 2, at.y - room.height / 2) + haze * 3, need = CGSize(width: room.width * cos(a) + room.height * sin(a) + off, height: room.width * sin(a) + room.height * cos(a) + off)
        let e = min(1, max(0, o / 0.3)), rise = e * e * (3 - 2 * e), plain = CGSize(width: mix(home.width, end.width, o), height: mix(home.height, end.height, o)), box = CGSize(width: mix(plain.width, max(plain.width, need.width), rise), height: mix(plain.height, max(plain.height, need.height), rise))
        let k = max(mix(k0, 1, o), box.width / max(1, whole.width), box.height / max(1, whole.height))
        picture(whole, end).frame(width: whole.width, height: whole.height).scaleEffect(k).offset(x: start * (1 - o)).frame(width: box.width, height: box.height).clipped().blur(radius: haze, opaque: true).overlay { Color.black.opacity(0.5 * dusk) }
            .overlay { LinearGradient(colors: [.black.opacity(0.35 * page), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.22)) }
            .mask { Melt.sharp(box.height, page) }
            .rotationEffect(.degrees(turned ? side * spin : 0)).position(at)
    }.ignoresSafeArea() }
    
    static func ease(_ t: CGFloat) -> CGFloat { let x = min(1, max(0, t)); return x * x * (3 - 2 * x) }
    private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
}

/// The trailer's one and only layer. Whoever shows it takes it over in the middle of a frame, so the picture never stops, blinks or starts again.
struct Reeled: UIViewRepresentable { let trailer: Trailer, here: Bool
    func makeUIView(context: Context) -> Pane { let v = Pane(); v.isUserInteractionEnabled = false; v.clipsToBounds = true; return v }
    func updateUIView(_ v: Pane, context: Context) { guard here else { return }; let s = trailer.sheet; if s.superview !== v { UIView.performWithoutAnimation { s.autoresizingMask = []; v.addSubview(s); v.sheet = s; v.aim = trailer.aim; trailer.aim.view = v; v.setNeedsLayout(); v.layoutIfNeeded() } } }
}
