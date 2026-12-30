import Foundation

/// The Mac app starts ffmpeg and ffprobe as programs of their own, which iOS doesn't allow. This stands in for them: same name, same use, but the work happens on a thread inside the app (`Engine/remux.c`). So the engine from the Mac runs here unchanged.
final class Process: @unchecked Sendable {
    var executableURL: URL?, arguments: [String]?, standardOutput: Any?, standardError: Any?, terminationHandler: ((Process) -> Void)?
    enum TerminationReason { case exit, uncaughtSignal }; let terminationReason = TerminationReason.exit   // a thread can't crash on its own
    private(set) var terminationStatus: Int32 = 0; private let stop = UnsafeMutablePointer<Int32>.allocate(capacity: 1), over = DispatchGroup()
    init() { stop.initialize(to: 0) }
    deinit { stop.deallocate() }
    func run() throws {
        let args = arguments ?? [], probe = executableURL?.lastPathComponent == "ffprobe", pipe = standardOutput as? Pipe, out = pipe.map { dup($0.fileHandleForWriting.fileDescriptor) } ?? Darwin.open("/dev/null", O_WRONLY)
        guard out >= 0 else { throw CocoaError(.fileWriteUnknown) }; try? pipe?.fileHandleForWriting.close(); over.enter()   // the only open end is the worker's: when it closes, the reader knows it is over
        let t = Thread { [self] in
            if probe { terminationStatus = remux_probe(args.last ?? "", out, stop) } else { let c = args.map { strdup($0) }; defer { c.forEach { free($0) } }; terminationStatus = c.map { UnsafePointer($0) }.withUnsafeBufferPointer { remux_run(Int32($0.count), $0.baseAddress, out, stop) } }
            Darwin.close(out); let done = terminationHandler; terminationHandler = nil; over.leave(); done?(self) }
        t.stackSize = 4 << 20; t.qualityOfService = .userInitiated; t.name = probe ? "probe" : "remux"; t.start()
    }
    func terminate() { stop.pointee = 1 }
    func waitUntilExit() { over.wait() }
}
