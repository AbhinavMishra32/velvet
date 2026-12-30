import SwiftUI

/// A card with its words inside: the picture melts into its own soft light at the foot, and there they stand. Episodes, clips and what you go on watching share it.
struct Slab<Menu: View>: View {
    let urls: [String?], wide: Bool; var over = "", title = "", foot = "", share: Double? = nil, dim = false; @ViewBuilder var menu: Menu
    @StateObject private var box = ImageBox()
    static func size(_ wide: Bool) -> CGSize { wide ? CGSize(width: 258, height: 180) : CGSize(width: 252, height: 178) }
    var body: some View { let z = Self.size(wide)
        ZStack(alignment: .bottomLeading) {
            Color(white: 0.11); if let i = box.image { Image(decorative: i, scale: 1).resizable().scaledToFill().frame(width: z.width, height: z.height).transition(.opacity) }
            Look.ease(.black.opacity(0.5)).frame(height: z.height * 0.55)
            VStack(alignment: .leading, spacing: 3) {
                if !over.isEmpty { Text(over.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.65)) }
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                HStack(spacing: 8) { Image(systemName: "play.fill").font(.caption2)
                    if let share { Capsule().fill(.white.opacity(0.3)).frame(width: 52, height: 4).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(4, 52 * min(1, share))) } }
                    if !foot.isEmpty { Text(foot).font(.footnote.weight(.medium)).lineLimit(1) }; Spacer(minLength: 0) }.foregroundStyle(.white.opacity(0.8)).frame(height: 20)
            }.padding(.horizontal, 13).padding(.bottom, 10)
        }.frame(width: z.width, height: z.height).clipShape(.rect(cornerRadius: Look.card, style: .continuous)).overlay { Look.hair(Look.card) }.overlay(alignment: .bottomTrailing) { menu }.opacity(dim ? 0.5 : 1)
            .task(id: urls.compactMap { $0 }.joined()) { for u in urls { if let u, !u.isEmpty { await box.melt(u, z); if box.image != nil { return } } } }
    }
}
extension Slab where Menu == EmptyView { init(urls: [String?], wide: Bool, over: String = "", title: String, foot: String = "", share: Double? = nil, dim: Bool = false) { self.init(urls: urls, wide: wide, over: over, title: title, foot: foot, share: share, dim: dim) { EmptyView() } } }
