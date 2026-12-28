#if os(macOS)
import Foundation

/// Runs OSIRIS on this Mac and reads its output while it goes.
public enum OsirisRun {
    /// Programs to run, by number of dimensions.
    public typealias Builds = [Int: URL]

    /// The state at t = 0. OSIRIS checks the whole deck to get there, so this also finds mistakes.
    public static func preview(_ deck: OsirisDeck, builds: Builds) async -> RunBatch {
        let folder = FileManager.default.temporaryDirectory.appending(path: "osiris-preview-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var all = RunBatch()
        for await b in stream(deck, builds: builds, folder: folder, firstFrameOnly: true) {
            all.frames += b.frames; all.plots = b.plots; all.failure = b.failure; all.localFailure = b.localFailure
        }
        return all
    }

    /// Creates `folder` and leaves the raw OSIRIS output in it. A run that fails or is stopped removes it again.
    public static func stream(_ deck: OsirisDeck, builds: Builds, folder: URL, firstFrameOnly: Bool = false) -> AsyncStream<RunBatch> {
        AsyncStream { out in
            let job = Job()
            let work = Task.detached(priority: .userInitiated) {
                var last = RunBatch()
                do { try await run(deck, builds, folder, firstFrameOnly, job) { last = $0; out.yield($0) } }
                catch { last = RunBatch(); last.failure = (error as? Failure)?.message ?? error.localizedDescription; last.localFailure = error is Failure; out.yield(last) }
                if last.failure != nil || Task.isCancelled { try? FileManager.default.removeItem(at: folder) }
                out.finish()
            }
            out.onTermination = { _ in work.cancel(); job.stop() }
        }
    }

    /// Reads a finished run from its folder.
    public static func load(_ folder: URL, deck: OsirisDeck) async -> RunBatch {
        await Task.detached(priority: .userInitiated) { OsirisOutput(folder: folder, deck: deck).read(before: .max) }.value
    }

    /// Stops every run. Called when the app quits.
    public static func stopAll() { Job.all.withLock { $0.values.forEach { $0.terminate() } } }

    struct Failure: Error { var message: String }

    private final class Job: @unchecked Sendable {
        static let all = Lock<[ObjectIdentifier: Process]>([:])
        private let state = Lock<(process: Process?, stopped: Bool)>((nil, false))

        func start(_ p: Process) throws {
            try state.withLock { s in
                if s.stopped { throw CancellationError() }
                try p.run()
                s.process = p
            }
            Self.all.withLock { $0[ObjectIdentifier(p)] = p }
        }
        func finished(_ p: Process) { Self.all.withLock { $0[ObjectIdentifier(p)] = nil }; state.withLock { $0.process = nil } }
        func stop() { state.withLock { $0.stopped = true; $0.process?.terminate() } }
    }

    final class Lock<T>: @unchecked Sendable {
        private var value: T
        private let lock = NSLock()
        init(_ v: T) { value = v }
        func withLock<R>(_ f: (inout T) throws -> R) rethrows -> R { lock.lock(); defer { lock.unlock() }; return try f(&value) }
    }

    private static func run(_ deck: OsirisDeck, _ builds: Builds, _ folder: URL, _ first: Bool, _ job: Job, _ send: (RunBatch) -> Void) async throws {
        guard let program = builds[deck.dimensions] else {
            let have = builds.keys.sorted().map { "\($0)D" }.joined(separator: " and ")
            throw Failure(message: have.isEmpty ? "OSIRIS was not found on this Mac." : "This is a \(deck.dimensions)D deck, and only the \(have) build of OSIRIS was found on this Mac.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount), wanted = deck.processes
        guard wanted <= cores || deck.dimensions == 1 else { throw Failure(message: "This deck asks for \(wanted) processes, and this Mac has \(cores) cores. Lower node_number or run it on Perlmutter.") }
        // Decks written for a supercomputer ask for hundreds. In 1D the split does not change the physics.
        let processes = wanted <= cores ? wanted : 1
        try deck.prepared(firstFrameOnly: first, processes: processes).write(to: folder.appending(path: "os-stdin"), atomically: true, encoding: .utf8)
        let log = folder.appending(path: "osiris.log")
        fm.createFile(atPath: log.path, contents: nil)
        let sink = try FileHandle(forWritingTo: log)
        defer { try? sink.close() }

        let p = Process()
        if processes > 1 {
            guard let mpi = ["/opt/homebrew/bin/mpirun", "/usr/local/bin/mpirun"].first(where: fm.isExecutableFile) else {
                throw Failure(message: "This deck asks for \(processes) processes, and mpirun was not found.")
            }
            p.executableURL = URL(filePath: mpi)
            p.arguments = ["-n", String(processes), program.path, "os-stdin"]
        } else { p.executableURL = program; p.arguments = ["os-stdin"] }
        p.currentDirectoryURL = folder
        // Without this, messages are lost when OSIRIS stops early.
        p.environment = ProcessInfo.processInfo.environment.merging(["GFORTRAN_UNBUFFERED_ALL": "y"]) { $1 }
        p.standardInput = FileHandle.nullDevice; p.standardOutput = sink; p.standardError = sink
        try job.start(p)
        defer { job.finished(p) }

        let output = OsirisOutput(folder: folder, deck: deck), end = max(deck.endTime, 1e-300)
        var frames = 0
        while p.isRunning {
            try? await Task.sleep(for: .milliseconds(first ? 15 : 120))
            if Task.isCancelled { await p.stop(); throw CancellationError() }
            if first { continue }
            guard let now = position(log) else { continue }
            var b = output.read(before: now.step)
            b.progress = min(1, now.time / end); frames += b.frames.count
            send(b)
        }
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        var b = output.read(before: .max)
        frames += b.frames.count; b.progress = 1
        if !text.contains("run completed normally") || p.terminationStatus != 0 { b.failure = reason(text) }
        else if b.plots.isEmpty { b.failure = "This deck does not ask for any output. Add reports and ndump_fac to diag_emf or diag_species." }
        send(b)
    }

    /// The latest "n = 25, t = 0.5" line in the log.
    private static func position(_ log: URL) -> (step: Int, time: Double)? {
        guard let h = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 600 ? size - 600 : 0)
        let tail = String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
        return position(in: tail)
    }
    static func position(in tail: String) -> (step: Int, time: Double)? {
        for line in tail.components(separatedBy: "\n").dropLast().reversed() {
            let w = line.replacingOccurrences(of: ",", with: " ").split(separator: " ")
            if w.count == 6, w[0] == "n", w[3] == "t", let n = Int(w[2]), let t = Double(w[5]) { return (n, t) }
        }
        return nil
    }

    /// Finds the useful line in the log of a run that stopped early.
    static func reason(_ log: String) -> String {
        let lines = log.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if log.contains("stability condition violated"), let l = lines.first(where: { $0.contains("max(dt)") }),
           let v = l.components(separatedBy: "max(dt) =").last.flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) }) {
            return "The time step is too large for this grid. Set it below \(Deck.format(v))."
        }
        let noise = ["error code", "shutting down", "floating-point"]
        let bad = lines.filter { l in l.localizedCaseInsensitiveContains("error") && !noise.contains { l.contains($0) } }
        if let f = bad.first(where: { $0.contains("Invalid function supplied") })?.components(separatedBy: "supplied :").last { return "OSIRIS cannot read this function: \(f.trimmingCharacters(in: CharacterSet(charactersIn: "' ")))" }
        guard let l = bad.first(where: { !$0.hasSuffix(":") }) ?? bad.first else { return "OSIRIS stopped before the end of the run." }
        let clean = l.replacingOccurrences(of: "(*error*)", with: "").replacingOccurrences(of: ", aborting", with: "").trimmingCharacters(in: .whitespaces)
        return "OSIRIS stopped: \(clean)"
    }
}
#endif
