import Foundation

/// Where films are read and taken apart. Reading a film makes its thread wait, and all `async` work of an app shares only as many threads as the device has cores. Eight readings at once and nothing moves any more, not even a time limit. So this work has threads of its own.
enum Bench {
    /// Says to work that is running that nobody wants it any more.
    final class Flag: @unchecked Sendable { private let lock = NSLock(); private var on = false; var up: Bool { lock.withLock { on } }; func raise() { lock.withLock { on = true } } }
    private static func queue(_ n: Int) -> OperationQueue { let q = OperationQueue(); q.maxConcurrentOperationCount = n; q.qualityOfService = .userInitiated; return q }
    private static let reads = queue(3), works = queue(2), shorts = queue(3)
    private static func on<T>(_ q: OperationQueue, _ f: @escaping (Flag) -> T) async -> T { let flag = Flag(), calm = Task.currentPriority <= .utility; return await withTaskCancellationHandler { await withCheckedContinuation { (k: CheckedContinuation<T, Never>) in let o = BlockOperation { k.resume(returning: autoreleasepool { f(flag) }) }; o.qualityOfService = calm ? .utility : .userInitiated; q.addOperation(o) } } onCancel: { flag.raise() } }
    /// Something that waits for a file.
    static func read<T>(_ f: @escaping (Flag) -> T) async -> T { await on(reads, f) }
    /// A few seconds of sound. It never stands in line behind whole films.
    static func quick<T>(_ f: @escaping (Flag) -> T) async -> T { await on(shorts, f) }
    /// Something that keeps the device busy for a while.
    static func work<T>(_ f: @escaping () -> T) async -> T { await on(works) { _ in f() } }
}
