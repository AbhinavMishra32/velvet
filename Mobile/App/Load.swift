import Foundation
import UIKit

/// What the app costs, and who in it: started with LOAD=5 it says every five seconds how busy each thread was, how much power the processor drew for the app, and how warm the device is.
enum Load {
    private typealias Ask = @convention(c) (Int32, Int32, UnsafeMutableRawPointer) -> Int32
    private static let ask: Ask? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pid_rusage").map { unsafeBitCast($0, to: Ask.self) }
    private static func usage() -> rusage_info_v6? { var r = rusage_info_v6(); return ask.map { f in withUnsafeMutablePointer(to: &r) { f(getpid(), 6, $0) } } == 0 ? r : nil }
    /// Seconds each thread has worked so far.
    private static func threads() -> [UInt64: (String, Double)] {
        var l: thread_act_array_t?, n = mach_msg_type_number_t(0), out: [UInt64: (String, Double)] = [:]; guard task_threads(mach_task_self_, &l, &n) == KERN_SUCCESS, let l else { return [:] }
        for k in 0..<Int(n) { var x = thread_extended_info(), c = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / 4), i = thread_identifier_info(), d = mach_msg_type_number_t(MemoryLayout<thread_identifier_info>.size / 4)
            let a = withUnsafeMutablePointer(to: &x) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { thread_info(l[k], thread_flavor_t(THREAD_EXTENDED_INFO), $0, &c) } }, b = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(d)) { thread_info(l[k], thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &d) } }
            if a == KERN_SUCCESS, b == KERN_SUCCESS { let name = withUnsafeBytes(of: x.pth_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }; out[i.thread_id] = (k == 0 ? "main" : name.isEmpty ? "queue" : name, Double(x.pth_user_time + x.pth_system_time) / 1e9) }
            mach_port_deallocate(mach_task_self_, l[k]) }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: l)), vm_size_t(Int(n) * MemoryLayout<thread_act_t>.stride)); return out
    }
    static func watch() {
        guard let every = Bench.e["LOAD"].flatMap(Double.init) else { return }; setvbuf(stdout, nil, _IOLBF, 0)
        Thread.detachNewThread { Thread.current.name = "meter"; var a = threads(), u = usage(), t = Date(); let born = t
            while true { Thread.sleep(forTimeInterval: every); let b = threads(), v = usage(), s = -t.timeIntervalSinceNow; t = Date(); var by: [String: Double] = [:]
                for (id, x) in b { let d = x.1 - (a[id]?.1 ?? 0); if d > 0 { by[x.0, default: 0] += d / s * 100 } }
                let power = u.flatMap { u in v.map { v in String(format: "cpu %.0f%% power %.0f mW wakeups %.0f/s disk %.1f MB/s", Double(v.ri_user_time + v.ri_system_time - u.ri_user_time - u.ri_system_time) * ticks / 1e9 / s * 100, Double(v.ri_energy_nj &- u.ri_energy_nj) / 1e6 / s, Double(v.ri_interrupt_wkups + v.ri_pkg_idle_wkups - u.ri_interrupt_wkups - u.ri_pkg_idle_wkups) / s, Double(v.ri_diskio_byteswritten - u.ri_diskio_byteswritten) / 1e6 / s) } } ?? "no power figures"
                print(String(format: "LOAD %3.0f s ", -born.timeIntervalSinceNow) + power + " heat \(ProcessInfo.processInfo.thermalState.rawValue) threads \(b.count) | " + by.sorted { $0.value > $1.value }.prefix(9).map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: ", ")); a = b; u = v } }
    }
    private static let ticks: Double = { var i = mach_timebase_info_data_t(); mach_timebase_info(&i); return Double(i.numer) / Double(i.denom) }()
}
