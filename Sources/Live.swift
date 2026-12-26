#if LIVE
import SwiftUI
import MachO

/// Swaps the code of the running app for what was just saved, without stopping it. Only in builds made for working on the app: it loads whatever `live.sh` puts into its own folder.
final class Live: ObservableObject {
    static let shared = Live(); @Published var turn = 0; private var eye: DispatchSourceFileSystemObject?, last = 0
    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("local.atmoscinema.live")
    /// Waits for changes. Each comes as a numbered file, and gets an answer beside it.
    @MainActor static func start(_ b: Browser) {
        let me = shared; try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil ? changes(after: 0) : [] { me.last = n; if let no = take(folder.appendingPathComponent("\(n).dylib").path) { print("change \(n):", no) } }   // what was changed since this app was built is in it from the start, also when it was closed in between
        guard ProcessInfo.processInfo.environment["SNAPSHOTS"] == nil else { return }; place(b); let f = open(folder.path, O_EVTONLY); guard f >= 0 else { return }
        let e = DispatchSource.makeFileSystemObjectSource(fileDescriptor: f, eventMask: .write, queue: .main); me.eye = e
        e.setEventHandler { MainActor.assumeIsolated { for n in changes(after: me.last) { me.last = n; let said = take(folder.appendingPathComponent("\(n).dylib").path); if said == nil { me.turn += 1 }; try? (said ?? "in").write(to: folder.appendingPathComponent("\(n).said"), atomically: true, encoding: .utf8) } } }; e.resume()
    }
    private static func changes(after k: Int) -> [Int] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".dylib") }.compactMap { Int($0.dropLast(6)) }.filter { $0 > k }.sorted() }
    /// Opened again after a change that needed a new build, the app stands where it stood.
    private struct Spot: Codable { let y: Double, open: Title? }
    @MainActor private static func place(_ b: Browser) {
        let file = folder.appendingPathComponent("place.json"), age = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date).map { -$0.timeIntervalSinceNow } ?? 999
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { try? JSONEncoder().encode(Spot(y: Hall.shared.y, open: b.place == .home && !b.searching ? b.open : nil)).write(to: file) } }
        guard age < 40, let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Spot.self, from: d) else { return }
        Task { @MainActor in for _ in 0..<200 where !b.arrived { try? await Task.sleep(for: .milliseconds(50)) }; try? await Task.sleep(for: .milliseconds(700)); if s.y > 4 { Hall.shared.at.scrollTo(y: s.y) }; if let t = s.open { try? await Task.sleep(for: .milliseconds(300)); b.raise(t, from: nil) } }
    }
    /// Names and places in one loaded program, private ones too.
    struct Code {
        var at: [String: UInt] = [:], ends: [UInt] = [], text: Range<UInt> = 0..<1
        init?(_ i: UInt32) {
            guard let h = _dyld_get_image_header(i) else { return nil }; let slide = UInt(bitPattern: _dyld_get_image_vmaddr_slide(i)), raw = UnsafeRawPointer(h); var p = raw + MemoryLayout<mach_header_64>.size, link: UInt = 0, tab: symtab_command?
            for _ in 0..<raw.assumingMemoryBound(to: mach_header_64.self).pointee.ncmds { let c = p.assumingMemoryBound(to: load_command.self).pointee
                if c.cmd == UInt32(LC_SEGMENT_64) { let s = p.assumingMemoryBound(to: segment_command_64.self).pointee, n = withUnsafeBytes(of: s.segname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, a = UInt(s.vmaddr) &+ slide; if n == "__LINKEDIT" { link = a - UInt(s.fileoff) } else if n == "__TEXT" { text = a..<(a + UInt(s.vmsize)) } }
                if c.cmd == UInt32(LC_SYMTAB) { tab = p.assumingMemoryBound(to: symtab_command.self).pointee }; p += Int(c.cmdsize) }
            guard link != 0, let t = tab, let names = UnsafePointer<CChar>(bitPattern: link + UInt(t.stroff)), let list = UnsafePointer<nlist_64>(bitPattern: link + UInt(t.symoff)) else { return nil }
            for k in 0..<Int(t.nsyms) { let n = list[k]; guard n.n_type & UInt8(N_STAB) == 0, n.n_type & UInt8(N_TYPE) == UInt8(N_SECT) else { continue }; let a = UInt(n.n_value) + slide, s = names + Int(n.n_un.n_strx); ends.append(a); guard s[0] == 95, s[1] == 36 else { continue }; at[String(cString: s)] = a }
            ends = Array(Set(ends)).sorted()
        }
        func room(_ a: UInt) -> Int { var lo = 0, hi = ends.count; while lo < hi { let m = (lo + hi) / 2; if ends[m] <= a { lo = m + 1 } else { hi = m } }; return lo < ends.count ? Int(ends[lo] - a) : 0 }
    }
    private static let own = Code(0)
    private static func put(_ to: UInt, _ from: UInt, _ n: Int) -> Bool {
        if own?.text.contains(to) == true { return false }   // code is never written to
        let page = UInt(vm_page_size), a = to & ~(page - 1), size = vm_size_t((to + UInt(n) + page - 1) & ~(page - 1)) - vm_size_t(a)
        guard vm_protect(mach_task_self_, vm_address_t(a), size, 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) == KERN_SUCCESS else { return false }; memcpy(UnsafeMutableRawPointer(bitPattern: to)!, UnsafeRawPointer(bitPattern: from)!, n); return true
    }
    /// The names of what a type stores. Its shape has to stay the same, or values made before the change would be misread.
    private static func fields(_ a: UInt) -> [String] {
        let p = UnsafeRawPointer(bitPattern: a)!, size = Int(p.loadUnaligned(fromByteOffset: 10, as: UInt16.self)), n = Int(p.loadUnaligned(fromByteOffset: 12, as: UInt32.self)); guard n < 400, size == 12 else { return [] }
        return (0..<n).map { i in let r = p + 16 + i * size, o = Int(r.loadUnaligned(fromByteOffset: 8, as: Int32.self)); return o == 0 ? "" : String(cString: (r + 8 + o).assumingMemoryBound(to: CChar.self)) }
    }
    private static func isObject(_ a: UInt) -> Bool { let v = UnsafePointer<UInt>(bitPattern: a)!.pointee; guard v > 0x1000, v & 7 == 0 else { return false }; var d = Dl_info(); return malloc_size(UnsafeRawPointer(bitPattern: v)) > 0 || dladdr(UnsafeRawPointer(bitPattern: v), &d) != 0 }
    /// Loads one change. Says what stands in its way, or nil when the app is up to date.
    static func take(_ file: String) -> String? {
        guard let own else { return "this build carries no names" }; guard dlopen(file, RTLD_NOW | RTLD_LOCAL) != nil else { return String(cString: dlerror()) }
        guard let i = (0..<_dyld_image_count()).reversed().first(where: { _dyld_get_image_name($0).map { String(cString: $0) } == file }), let new = Code(i) else { return "not found again" }
        for (n, a) in new.at where n.hasSuffix("MF") { if let o = own.at[n], fields(o) != fields(a) { return "a type changed its shape: \(n)" } }
        // objects that everybody shares stay the ones they are; numbers and sizes take their new value
        for (n, a) in new.at where n.hasSuffix("vpZ") { guard let o = own.at[n] else { continue }; let size = min(own.room(o), new.room(a), 256), stem = n.dropLast(3)
            let token = own.at.keys.isEmpty ? nil : new.at.first { $0.key.hasSuffix("_Wz") && stem.hasPrefix($0.key.dropLast(3)) }; let started = token.map { t in own.at[t.key].map { UnsafePointer<Int>(bitPattern: $0)!.pointee != 0 } ?? true } ?? true, variable = own.at[stem + "vsZ"] != nil
            if size == 8 && isObject(o) || variable { guard started, size == 8 || !(0..<size / 8).contains(where: { isObject(o + UInt($0) * 8) }) else { continue }; if size == 8, isObject(o) { _ = Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(bitPattern: UnsafePointer<UInt>(bitPattern: o)!.pointee)!).retain() }; _ = put(a, o, size); if let t = token { var done = -1; withUnsafePointer(to: &done) { _ = put(t.value, UInt(bitPattern: $0), 8) } } } else if token == nil { _ = put(o, a, size) } }
        var n = 0; for (name, a) in new.at where name.hasSuffix("TX") { if let o = own.at[name], put(o, a, 8) { n += 1 } }
        return n == 0 ? "nothing in it belongs to this app" : nil
    }
}
/// Draws everything anew with the changed code. What the app is doing lives outside its views, so the page, the place on it and a running film stay.
struct Fresh: ViewModifier { @ObservedObject var o = Live.shared; func body(content: Content) -> some View { content.id(o.turn) } }
#else
import SwiftUI
struct Fresh: ViewModifier { func body(content: Content) -> some View { content } }
#endif
