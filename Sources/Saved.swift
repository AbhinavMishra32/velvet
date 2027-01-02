import SwiftUI

/// The plus beside Play. It becomes a tick, and the film is in the library.
struct Plus: View {
    let title: Title; @ObservedObject private var l = Library.shared
    var body: some View { let on = l.has(title)
        Button { l.toggle(title) } label: { Image(systemName: on ? "checkmark" : "plus").font(.system(size: 15, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(width: 36, height: 36).contentShape(Circle()) }
            .modifier(Smoke(shape: Circle())).buttonStyle(Press()).help(on ? "Remove from Library" : "Add to Library").accessibilityLabel(on ? "Remove from Library" : "Add to Library")
    }
}

/// Everything you put aside, as posters.
struct Saved: View {
    let size: CGSize, side: CGFloat, show: (Title) -> Void; @ObservedObject private var l = Library.shared; @ObservedObject private var own = Own.shared
    private func grid(_ a: [Title]) -> some View { LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 20)], alignment: .leading, spacing: 24) { ForEach(a) { t in Cover(t: t) { show(t) }.transition(.scale(scale: 0.9).combined(with: .opacity)) } } }
    var body: some View { let here = own.titles, wide = max(300, size.width - side - 2 * Page.side)
        ZStack(alignment: .topLeading) {
            Paper.ground
            if l.titles.isEmpty, here.isEmpty { VStack(alignment: .leading, spacing: 6) { Text("Your library is empty").font(.system(size: 28, weight: .bold)); Text(own.looking ? "Looking through your films" : "Click the plus beside Play to keep a film or series here.").font(.system(size: 15)).foregroundStyle(Paper.soft); if !own.looking { Button { own.choose?() } label: { Text("Open Your Films").font(.system(size: 15, weight: .semibold)).frame(height: 36).contentShape(Rectangle()) }.buttonStyle(Press()).padding(.top, 8) } }.offset(x: side + Page.side, y: size.height * 0.42) }
            else { ScrollView { VStack(alignment: .leading, spacing: 22) {
                Text("Library").font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                if !l.titles.isEmpty { grid(l.titles) }
                if !here.isEmpty { Text("On This Mac").font(.system(size: 20, weight: .bold)).padding(.top, l.titles.isEmpty ? 0 : 18).accessibilityAddTraits(.isHeader); grid(here) }
            }.frame(width: wide, alignment: .leading).padding(.top, 58).padding(.bottom, 40).padding(.leading, side + Page.side).frame(maxWidth: .infinity, alignment: .leading) }.scrollIndicators(.never) }
        }.foregroundStyle(Paper.ink).frame(width: size.width, height: size.height).clipped()
    }
    private struct Cover: View {
        let t: Title, open: () -> Void; @StateObject private var box = ImageBox(); @StateObject private var hand = Hand()
        var body: some View { let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            Button(action: open) { VStack(alignment: .leading, spacing: 8) {
                Paper.empty.aspectRatio(2 / 3, contentMode: .fit).overlay { if let i = box.image { Image(decorative: i, scale: 2).resizable().scaledToFill() } else { Text(t.name).font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center).padding(12) } }.clipShape(shape).overlay(alignment: .topTrailing) { LaterSign(id: t.id).shadow(color: .black.opacity(0.5), radius: 4).padding(10) }.overlay { shape.strokeBorder(Paper.edge, lineWidth: 0.5) }.shadow(color: Paper.fall.opacity(hand.on ? 0.8 : 0), radius: 14, y: 8).scaleEffect(hand.on && !Motion.calm ? 1.03 : 1)
                VStack(alignment: .leading, spacing: 2) { Text(t.name).font(.system(size: 13, weight: .medium)).lineLimit(1); Text(t.kind).font(.system(size: 11)).foregroundStyle(Paper.soft).lineLimit(1) }
            }.contentShape(Rectangle()) }.buttonStyle(Press(deep: 0.98)).onHover { h in withAnimation(Motion.reach) { hand.on = h } }
                .contextMenu { Button(t.type == "series" ? "Go to Show" : "Go to Film", action: open); Divider(); Button("Remove from Library") { Library.shared.toggle(t) } }.accessibilityElement(children: .ignore).accessibilityLabel(t.name).accessibilityAddTraits(.isButton).accessibilityAction { open() }.accessibilityAction(named: "Remove from Library") { Library.shared.toggle(t) }
                .task(id: t.poster) { await box.load(t.poster ?? t.background, 520, clear: false) }
        }
    }
}
