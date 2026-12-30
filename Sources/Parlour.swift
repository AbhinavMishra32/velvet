import SwiftUI

/// Talking with Velvet, on the Mac.
struct Parlour: View {
    private static let ready: Void = Splice.warm()
    @ObservedObject var b: Browser; let size: CGSize, on: Bool; @ObservedObject private var u = Usher.shared; @ObservedObject private var evening = Screening.shared; @ObservedObject private var album = Album.shared
    var body: some View {
        Salon(size: size, top: b.strip ? 44 : 62, on: on && !evening.on && !album.on, wide: true) { x, w in Threshold(x: x, size: w, last: x.id == u.turns.last?.id) }
            .overlay(alignment: .topTrailing) { HStack(spacing: 10) { if Pass.shared.state == .on { Fashion() }; if !u.turns.isEmpty { Button { u.fresh() } label: { Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36).contentShape(Circle()) }.modifier(Smoke(shape: Circle())).buttonStyle(Press()).help("New Conversation").accessibilityLabel("New Conversation").transition(.focus) } }.padding(.top, b.strip ? 10 : 8).padding(.trailing, 16).modifier(Dims(out: evening.on || album.on)) }
            .foregroundStyle(.white).background(.black).onAppear { Lantern.shared.begin(); Wire.early(); if ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil || ProcessInfo.processInfo.environment["TEST_ASK"] != nil { Self.ready } }
    }
}

/// The way from a film's page into a conversation about it.
struct Talk: View { let title: Title, go: () -> Void
    var body: some View { Button(action: go) { Image(systemName: "sparkles.tv").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36).contentShape(Circle()) }.modifier(Smoke(shape: Circle())).buttonStyle(Press()).help("Ask About This (⌘J)").accessibilityLabel("Ask Velvet about \(title.name)") } }
