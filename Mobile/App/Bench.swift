import SwiftUI
/// For trying things out, and only when started with these words: opens the app in the size of a phone or a tablet, at one place, and saves pictures of its own window.
/// SIZE=393x852 PLACE=home|history|settings|search QUERY=… FILM=tt… TYPE=series PLAY=1 SCROLL=600 SNAP=/folder/name AFTER=8
enum Bench {
    static let e = ProcessInfo.processInfo.environment
    static var go = false
    static var size: CGSize { let p = (e["SIZE"] ?? "393x852").split(separator: "x").compactMap { Double($0) }; return p.count == 2 ? CGSize(width: p[0], height: p[1]) : CGSize(width: 393, height: 852) }
    /// A phone, or its likeness on the Mac.
    @MainActor static var phone: Bool {
        #if targetEnvironment(macCatalyst)
        size.width < 600
        #else
        UIDevice.current.userInterfaceIdiom == .phone
        #endif
    }
    @MainActor static func begin(_ theatre: Theatre) async {
        #if targetEnvironment(macCatalyst)
        guard let s = UIApplication.shared.connectedScenes.first as? UIWindowScene, let w = s.windows.first else { return }
        s.sizeRestrictions?.minimumSize = size; s.sizeRestrictions?.maximumSize = size; s.titlebar?.titleVisibility = .hidden; s.titlebar?.toolbar = nil
        let slim = size.width < 600; w.traitOverrides.horizontalSizeClass = slim ? .compact : .regular; w.traitOverrides.userInterfaceIdiom = slim ? .phone : .pad
        guard let to = e["SNAP"] else { return }; let after = Double(e["AFTER"] ?? "") ?? 8; try? await Task.sleep(for: .seconds(after * 0.6))
        if let n = e["FRAMES"].flatMap(Int.init) { for _ in 0..<8000 where e["BACK"] == nil ? theatre.show == nil : !theatre.going { try? await Task.sleep(for: .milliseconds(5)) }; var l: [(Double, UIImage)] = []; let t0 = CACurrentMediaTime(), f = UIGraphicsImageRendererFormat(); f.scale = 1
            for _ in 0..<n { l.append((CACurrentMediaTime() - t0, UIGraphicsImageRenderer(size: w.bounds.size, format: f).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: false) })); try? await Task.sleep(for: .milliseconds(40)) }
            for (i, x) in l.enumerated() { try? x.1.pngData()?.write(to: URL(fileURLWithPath: to + String(format: "-f%02d.png", i))); print(String(format: "frame %d at %.3f", i, x.0), x.1.size) }; exit(0) }
        if let n = e["REEL"].flatMap(Int.init) { let f = UIGraphicsImageRendererFormat(); f.scale = 0.6; let gap = Int(e["EVERY"] ?? "") ?? 1000; for i in 0..<n { if i == 2 { go = true }; let g = UIGraphicsImageRenderer(size: w.bounds.size, format: f).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: false) }; try? g.pngData()?.write(to: URL(fileURLWithPath: to + String(format: "-r%02d.png", i))); if let a = theatre.trailer?.aim { print(String(format: "AIM %d x %.2f part %.2f cuts %d looked %.0f ms", i, a.x, a.part, a.cuts, a.cost * 1000)) }; try? await Task.sleep(for: .milliseconds(gap)) }; exit(0) }
        if e["PLAY"] != nil, let id = e["FILM"] { let t = await Catalog.details(Title(id: id, type: e["TYPE"] ?? "movie", name: "")); if let r = await Shorts.of(t).first { theatre.watch(r, t) } }
        if let y = e["SCROLL"].flatMap(Double.init), let v = tall(w) { v.setContentOffset(CGPoint(x: 0, y: y), animated: false) }
        if let x = e["SWIPE"].flatMap(Double.init), let v = flat(w) { v.setContentOffset(CGPoint(x: x * v.bounds.width, y: 0), animated: false); try? await Task.sleep(for: .seconds(1)) }
        try? await Task.sleep(for: .seconds(e["SWIPE"] == nil ? after * 0.4 : 0.1)); let top = s.windows.count > 1 && e["VERSIONS"] != nil ? s.windows.last { $0.rootViewController?.presentedViewController != nil } ?? w : w
        if e["VERSIONS"] != nil, let v = w.rootViewController.flatMap(shown)?.view { let i = UIGraphicsImageRenderer(bounds: v.bounds).image { _ in v.drawHierarchy(in: v.bounds, afterScreenUpdates: true) }; try? i.pngData()?.write(to: URL(fileURLWithPath: to + ".png")); print("saved sheet", v.bounds.size); exit(0) }
        let i = UIGraphicsImageRenderer(bounds: top.bounds).image { _ in top.drawHierarchy(in: top.bounds, afterScreenUpdates: false) }; try? i.pngData()?.write(to: URL(fileURLWithPath: to + ".png")); print("saved", top.bounds.size); exit(0)
        #endif
    }
    @MainActor private static func shown(_ c: UIViewController) -> UIViewController? { if let p = c.presentedViewController { return p }; for x in c.children { if let p = shown(x) { return p } }; return nil }
    @MainActor private static func flat(_ v: UIView) -> UIScrollView? { if let s = v as? UIScrollView, s.contentSize.width > s.bounds.width * 3, s.bounds.height > 300 { return s }; for x in v.subviews { if let s = flat(x) { return s } }; return nil }
    @MainActor private static func tall(_ v: UIView) -> UIScrollView? { if let s = v as? UIScrollView, s.contentSize.height > s.bounds.height + 50 { return s }; for x in v.subviews { if let s = tall(x) { return s } }; return nil }
}
struct Bed: View { @EnvironmentObject private var theatre: Theatre
    var body: some View { Group { if let id = Bench.e["FILM"] { Floor { TitleView(title: Title(id: id, type: Bench.e["TYPE"] ?? "movie", name: "")) }.fullScreenCover(item: $theatre.show) { PlayerView(show: $0, theatre: theatre) } } else { Root() } }.task { await Bench.begin(theatre) } }
}

/// Counts the frames of a movement on the real screen and names the longest gap between two of them.
@MainActor final class Beat: NSObject { private var link: CADisplayLink?, at: [Double] = []; private let name: String
    init(_ n: String, _ s: Double) { name = n; super.init(); guard Bench.e["REAL"] != nil else { return }; let l = CADisplayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l
        Task { try? await Task.sleep(for: .seconds(s)); l.invalidate(); let g = zip(at.dropFirst(), at).map { $0 - $1 }; let far = g.enumerated().sorted { $0.element > $1.element }.prefix(4).map { String(format: "%.0f ms at %.2f", $0.element * 1000, at[$0.offset] - (at.first ?? 0)) }; print("BEAT", name, "frames", at.count, "longest", far) } }
    @objc private func tick(_ l: CADisplayLink) { at.append(l.timestamp) }
}
