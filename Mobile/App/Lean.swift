import UIKit
import os

/// A film in pieces takes room, and a phone has little: this is how much of it may be used, in memory and on the disk.
/// In memory: the piece of the film around you. On the disk: what comes next, and what you just saw. Watched parts go first, of every film but the last only its start and the place where you go on stay, and 1 GB of the phone is always left free (`Engine/vault.hpp`).
enum Lean {
    /// The first limits, to measure against.
    static let old = Bench.e["OLD"] != nil
    /// Gigabytes of film that may stay on the phone.
    static let sizes = [(0, "Off"), (1, "1 GB"), (4, "4 GB"), (10, "10 GB")]
    /// A little more than 100 MB of the film in memory: from there on the engine reads ahead onto the disk instead.
    static func setup() { UserDefaults.standard.register(defaults: ["kept": old ? 4 : 1, "memory": old ? 192 : 104]); URLCache.shared = URLCache(memoryCapacity: 4 << 20, diskCapacity: 60 << 20); vault_lean(1 << 30); Task.detached(priority: .utility) { Vault.setup() }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in tight = true; Images.shared.empty(); Relief.empty(); NotificationCenter.default.post(name: narrow, object: nil) } }
    /// Pictures in memory: enough that every row you have seen is there at once when you scroll back. While a film runs they step back.
    static let pictures = min(200, max(80, Int(ProcessInfo.processInfo.physicalMemory >> 20) / 40)) << 20
    /// iOS asked for memory back. The film running now holds less from here on.
    static let narrow = Notification.Name("velvet.narrow"); static var tight = false
    static var engine: Int { old ? 96 << 20 : tight ? 24 << 20 : 48 << 20 }
    static var torrent: Int { old ? 48 << 20 : tight ? 16 << 20 : 32 << 20 }

    /// What iOS counts against the app, in MB, and how much more it would allow.
    static var used: (now: Int, peak: Int, left: Int) { var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let k = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; guard k == KERN_SUCCESS else { return (0, 0, 0) }
        #if targetEnvironment(macCatalyst)
        let left = 0
        #else
        let left = os_proc_available_memory() >> 20
        #endif
        return (Int(i.phys_footprint >> 20), Int(i.ledger_phys_footprint_peak >> 20), left) }
    static var line: String { let u = used; return "MEM \(u.now) MB, peak \(u.peak), iOS allows \(u.left) more | disk \(vault_held() >> 20) MB | heat \(ProcessInfo.processInfo.thermalState.rawValue)" }
}
