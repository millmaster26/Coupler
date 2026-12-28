import SwiftUI
import PlasmaCore

/// Everything about a simulation that is written to disk.
struct Record: Codable {
    var id = UUID()
    var title: String
    // One of these two is set. Kept apart so that files saved before OSIRIS support still open.
    private var deck: Deck?
    private var osiris: OsirisDeck?
    static let thisMac = "This Mac", perlmutter = "Perlmutter"
    var machine = Record.thisMac
    /// Set while a job is on Perlmutter, so that it is found again after a restart.
    var job: RemoteJob?
    var created = Date.now
    var frames: [Frame] = []
    var times: [Double] = []
    var history: [String: [Double]] = [:]
    var plots: [PlotSpec]
    /// What an outside code wrote. Nil for the built-in solvers, which always write the same.
    var available: [PlotSpec]?
    /// Name of the folder with the raw output of the last finished run.
    var output: String?
    var notes: [Note] = []
    var done = false
    var viewed = false
    /// Path of the folder on the home page, such as "SLAC/Water jet". Nil at the top.
    var folder: String?
    var wallTime = 0.0

    init(title: String, input: Input) { self.title = title; plots = input.firstPlots; self.input = input }

    var input: Input {
        get { osiris.map(Input.osiris) ?? .builtIn(deck ?? Deck(.twoStream)) }
        set { switch newValue { case .builtIn(let d): deck = d; osiris = nil; case .osiris(let d): osiris = d; deck = nil } }
    }
}

@MainActor @Observable final class Simulation: Identifiable {
    enum Status: Equatable { case draft, running, done, failed(String) }
    var rec: Record
    var status: Status
    var progress = 0.0
    /// Frame shown in the plots. Nil follows the run.
    var scrub: Int?
    /// Shows the whole box in plots that start out zoomed to the plasma.
    var wholeBox = false
    /// What is wrong with the deck, found by running it for zero steps.
    private(set) var deckProblem: String?
    /// The raw text has a mistake in it, so the run would use older settings than the ones on screen.
    var unreadable = false
    var canRun: Bool { !unreadable && (deckProblem == nil || onlyLocalProblem && onPerlmutter) && status != .running }
    /// The deck may be fine, but this Mac cannot run it.
    private(set) var onlyLocalProblem = false
    var onPerlmutter: Bool { rec.input.code != nil && rec.machine == Record.perlmutter }

    /// Where a job on Perlmutter is. Nil for a run on this Mac.
    enum Stage { case queued, running, copying, signedOut }
    private(set) var stage: Stage?
    /// The settings for sending a job are on screen.
    var asking = false
    private(set) var sending = false
    private(set) var jobProblem: String?
    @ObservationIgnored private var silent = 0
    /// A job is on its way, and its deck can no longer be changed.
    var locked: Bool { rec.job != nil && status == .running || sending }

    /// The last finished run, kept while its deck is being edited.
    private(set) var previous: Record?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var preview: Task<Void, Never>?
    @ObservationIgnored weak var store: Store?
    nonisolated let id: UUID

    init(_ r: Record, store: Store?) {
        rec = r; id = r.id; status = r.done ? .done : .draft; self.store = store
        progress = r.done ? 1 : 0
        if r.job != nil { status = .running; stage = .signedOut } else if r.frames.isEmpty { refreshPreview() }
    }

    var kind: CodeKind { rec.input.kind }
    var codeName: String { rec.input.code ?? kind.short }
    var frame: Frame? { rec.frames.isEmpty ? nil : rec.frames[min(scrub ?? rec.frames.count - 1, rec.frames.count - 1)] }
    var mainMap: String {
        let usual = kind == .pic ? "Phase space" : "Density"
        guard let m = rec.frames.last?.maps, m[usual] == nil else { return usual }
        return m.keys.sorted().first ?? usual
    }
    var plotChoices: [PlotSpec] { rec.input.code == nil ? PlotSpec.all(for: kind) : rec.available ?? [] }
    var runFolder: URL? { rec.output.map { Store.runs.appending(path: "\(id.uuidString)/\($0)") } }

    func setInput(_ d: Input) {
        guard !locked else { return }
        // Rounding or a comment in the raw deck does not count as a change, so the results stay.
        guard d.signature != rec.input.signature else {
            if case .osiris = d, d.text != rec.input.text { rec.input = d; if rec.done { store?.save(self) } }
            return
        }
        if rec.done { previous = rec }
        stop()
        if d.title != rec.input.title {
            if let old = rec.input.title, let new = d.title, rec.title == old { rec.title = new }
            rec.plots = d.firstPlots; rec.notes = []
        }
        rec.input = d; rec.done = false; status = .draft; progress = 0; scrub = nil
        rec.frames = Array(rec.frames.prefix(1))
        rec.times = []; rec.history = [:]
        refreshPreview()
    }

    /// Shows the initial condition straight away, before anything is run.
    private func refreshPreview() {
        preview?.cancel()
        let input = rec.input
        preview = Task {
            switch input {
            case .builtIn(let deck):
                try? await Task.sleep(for: .milliseconds(60))
                if Task.isCancelled { return }
                let f = await Task.detached(priority: .userInitiated) { deck.makeSolver().frame() }.value
                if !Task.isCancelled, status == .draft { rec.frames = [f] }
            case .osiris(let deck):
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
                let b = await OsirisRun.preview(deck, builds: Computer.osirisBuilds())
                guard !Task.isCancelled, status == .draft else { return }
                deckProblem = b.failure; onlyLocalProblem = b.localFailure
                if b.failure == nil { rec.frames = b.frames; take(b.plots) }
            }
        }
    }

    private func take(_ plots: [PlotSpec]) {
        guard rec.input.code != nil, !plots.isEmpty else { return }
        rec.available = plots
        if rec.plots.isEmpty {
            // The density if the deck writes it, or else the nearest thing.
            if let p = plots.first(where: { $0.name == "Electron density" }) ?? plots.first(where: { $0.name.hasPrefix("Charge density") }) ?? plots.first(where: { $0.form != .history }) ?? plots.first { rec.plots = [p] }
        }
    }

    func setNotes(_ new: [Note], undo: UndoManager?) {
        let old = rec.notes
        rec.notes = new
        undo?.registerUndo(withTarget: self) { s in MainActor.assumeIsolated { s.setNotes(old, undo: undo) } }
        if rec.done { store?.save(self) }
    }

    func restore() {
        guard let p = previous else { return }
        stop(); preview?.cancel()
        rec = p; previous = nil; status = .done; progress = 1; scrub = nil; deckProblem = nil
        store?.save(self)
    }

    func stop() {
        guard rec.job == nil else { return }
        task?.cancel(); task = nil
        if status == .running { status = .draft }
    }

    /// What the Run button does: starts here, or asks for the job settings first.
    func start() {
        Notifier.shared.ask()
        if onPerlmutter { jobProblem = nil; asking = true } else { run() }
    }

    /// What the Stop button does.
    func cancel() {
        guard let job = rec.job, let remote = store?.perlmutter.remote else { stop(); return }
        Task {
            do { try await remote.cancel(job) } catch { await store?.perlmutter.checkConnection(); if store?.perlmutter.phase != .signedIn { stage = .signedOut }; return }
            guard rec.job == job else { return }
            task?.cancel(); rec.job = nil; stage = nil; status = .draft; progress = 0
            store?.save(self)
        }
    }

    func submit(_ deck: OsirisDeck, program: String, request: JobRequest) async -> Bool {
        guard let store, !sending, status != .running else { return false }
        sending = true; jobProblem = nil; defer { sending = false }
        do {
            let job = try await store.perlmutter.remote.submit(deck, program: program, request: request, name: "\(id.uuidString.prefix(8))-\(Int(Date.now.timeIntervalSince1970))")
            preview?.cancel()
            if rec.done { previous = rec }
            rec.job = job; rec.done = false; rec.viewed = false; scrub = nil; progress = 0
            rec.frames = Array(rec.frames.prefix(1)); rec.times = []; rec.history = [:]
            status = .running; stage = .queued; silent = 0
            store.save(self); store.watchJobs()
            return true
        } catch {
            jobProblem = (error as? Remote.Failure)?.message ?? error.localizedDescription
            await store.perlmutter.checkConnection()
            return false
        }
    }

    func lostTouch() { if rec.job != nil, stage != nil { stage = .signedOut } }

    /// What Slurm says about the job.
    func update(_ s: RemoteJob.Status) {
        guard let job = rec.job, status == .running, stage != .copying else { return }
        if s.state != .unknown { silent = 0 }
        switch s.state {
        case .waiting: stage = .queued
        case .running: stage = .running; if let t = s.time { progress = min(1, t / max(rec.input.endTime, 1e-300)) }
        case .failed(let why): fail(why)
        case .finished(let seconds): fetch(job, seconds)
        case .unknown:
            silent += 1
            if silent > 15 { fail("Perlmutter no longer lists this job. Its files are in \(job.folder).") }
        }
    }

    private func fail(_ why: String) {
        rec.job = nil; stage = nil; status = .failed(why)
        store?.save(self); Notifier.shared.finished(self, why)
    }

    private func fetch(_ job: RemoteJob, _ seconds: Double) {
        guard case .osiris(let deck) = rec.input, let remote = store?.perlmutter.remote else { return }
        stage = .copying; progress = 0
        let name = Self.folderName(), folder = Store.runs.appending(path: "\(id.uuidString)/\(name)")
        task = Task {
            do {
                try await remote.fetch(job, to: folder) { p in Task { @MainActor in if self.stage == .copying { self.progress = p } } }
                let b = await OsirisRun.load(folder, deck: deck)
                guard rec.job == job else { return }
                guard !b.frames.isEmpty || !b.times.isEmpty else { fail("The job finished, but it wrote no output that can be plotted. Its files are in \(job.folder)."); return }
                take(b.plots)
                rec.frames = b.frames; rec.times = b.times; rec.history = b.history
                stage = nil; rec.job = nil
                finish(name, seconds)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                guard rec.job == job else { return }
                await store?.perlmutter.checkConnection()
                // After signing in again the copy starts over.
                if store?.perlmutter.phase != .signedIn { stage = .signedOut } else { fail((error as? Remote.Failure)?.message ?? error.localizedDescription) }
            }
        }
    }

    private func finish(_ output: String?, _ seconds: Double) {
        rec.wallTime = seconds
        if let output {
            // The new results replace the old ones, so the old raw output goes to the Trash.
            if let old = runFolder, rec.output != output { try? FileManager.default.trashItem(at: old, resultingItemURL: nil) }
            rec.output = output
        }
        rec.done = true; status = .done; progress = 1; previous = nil
        store?.save(self)
        Notifier.shared.finished(self, "Finished in \(Self.duration(seconds))")
    }

    static func duration(_ s: Double) -> String {
        s < 100 ? String(format: "%.1f s", s) : s < 6000 ? "\(Int((s / 60).rounded())) min" : String(format: "%.1f h", s / 3600)
    }
    private static func folderName() -> String {
        Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .init(identifier: .gregorian)))
    }

    func run() {
        if rec.done { previous = rec }
        stop(); preview?.cancel()
        status = .running; progress = 0; scrub = nil
        // The starting state stays on screen until the first results arrive.
        rec.frames = Array(rec.frames.prefix(1)); rec.times = []; rec.history = [:]; rec.done = false; rec.viewed = false
        let batches: AsyncStream<RunBatch>, output: String?
        switch rec.input {
        case .builtIn(let deck): batches = Self.stream(deck); output = nil
        case .osiris(let deck):
            let name = Self.folderName()
            output = name
            batches = OsirisRun.stream(deck, builds: Computer.osirisBuilds(), folder: Store.runs.appending(path: "\(id.uuidString)/\(name)"))
        }
        task = Task {
            let began = Date.now
            var first = true
            for await batch in batches {
                if Task.isCancelled { return }
                if let why = batch.failure { status = .failed(why); Notifier.shared.finished(self, why); return }
                take(batch.plots)
                if first, !batch.frames.isEmpty { rec.frames = []; first = false }
                rec.frames += batch.frames; rec.times += batch.times
                for (k, v) in batch.history { rec.history[k, default: []] += v }
                progress = batch.progress
            }
            if Task.isCancelled { return }
            finish(output, Date.now.timeIntervalSince(began))
        }
    }

    nonisolated static func stream(_ deck: Deck) -> AsyncStream<RunBatch> {
        AsyncStream { out in
            let work = Task.detached(priority: .userInitiated) {
                let s = deck.makeSolver()
                let nFrames = 120.0, nSamples = 600.0
                func unstable() -> String { "The run became unstable at t = \(Deck.format(s.time)). Lower the \(deck.kind == .pic ? "time step" : "Courant number") and run it again." }
                var batch = RunBatch(), nextFrame = 0.0, nextSample = 0.0, sent = Date.now
                func record() {
                    if s.time >= nextSample - 1e-12 {
                        batch.times.append(s.time)
                        for (k, v) in s.scalars() { batch.history[k, default: []].append(v) }
                        nextSample = s.time + s.endTime / nSamples
                    }
                    if s.time >= nextFrame - 1e-12 { batch.frames.append(s.frame()); nextFrame = s.time + s.endTime / nFrames }
                }
                record()
                while s.time < s.endTime - 1e-9 {
                    if Task.isCancelled { break }
                    s.step()
                    record()
                    if Date.now.timeIntervalSince(sent) > 0.04 {
                        if !(s.scalars()["Total energy"] ?? 0).isFinite { batch.failure = unstable(); out.yield(batch); out.finish(); return }
                        batch.progress = min(1, s.time / s.endTime)
                        out.yield(batch); batch = RunBatch(); sent = .now
                    }
                }
                if !(s.scalars()["Total energy"] ?? 0).isFinite { batch.failure = unstable() } else { batch.frames.append(s.frame()) }
                batch.progress = 1
                out.yield(batch); out.finish()
            }
            out.onTermination = { _ in work.cancel() }
        }
    }
}

@MainActor @Observable final class Store {
    /// Raw output of outside codes, one folder per simulation.
    nonisolated static let runs = data.appending(path: "Runs")
    /// PLASMA_DATA points a test copy at its own folder.
    nonisolated static let data = ProcessInfo.processInfo.environment["PLASMA_DATA"].map { URL(filePath: $0) } ?? URL.applicationSupportDirectory.appending(path: "T3ForPlasmaCodes")

    var sims: [Simulation] = []
    var open: UUID? { didSet { if open != nil { atPerlmutter = false } } }
    private(set) var atPerlmutter = false
    let perlmutter = Perlmutter()
    let installer = CodeInstaller()
    var choosingProblem = false
    var search = ""
    /// All folders on the home page, and the one that is open.
    var folders = Store.readFolders()
    var place = ""
    var onboarded: Bool { didSet { UserDefaults.standard.set(onboarded, forKey: "onboarded") } }

    @ObservationIgnored let folder: URL = {
        let u = Store.data.appending(path: "Simulations")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    /// Plots people made themselves, offered in every simulation that has the data.
    var myPlots: [PlotSpec] = [] { didSet { try? JSONEncoder().encode(myPlots).write(to: Self.myPlotsFile, options: .atomic) } }
    private static let myPlotsFile = data.appending(path: "Plots.json")
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// Asks about all jobs at once, and only once a minute, which is what NERSC asks of its users.
    func watchJobs() {
        guard watching == nil else { return }
        let test = Bundle.main.bundleIdentifier?.hasSuffix(".test") == true ? ProcessInfo.processInfo.environment["PLASMA_POLL"].flatMap(Double.init) : nil
        watching = Task {
            defer { watching = nil }
            while true {
                let open = sims.filter { $0.rec.job != nil && $0.stage != .copying && $0.status == .running }
                if !sims.contains(where: { $0.rec.job != nil }) { return }
                guard perlmutter.phase == .signedIn else { open.forEach { $0.lostTouch() }; return }
                if let r = try? await perlmutter.remote.check(open.compactMap(\.rec.job)) {
                    for s in open { if let id = s.rec.job?.id, let state = r[id] { s.update(state) } }
                } else { await perlmutter.checkConnection() }
                try? await Task.sleep(for: .seconds(test ?? 60))
            }
        }
    }

    init() {
        myPlots = (try? JSONDecoder().decode([PlotSpec].self, from: Data(contentsOf: Self.myPlotsFile))) ?? []
        onboarded = UserDefaults.standard.bool(forKey: "onboarded")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        sims = files.filter { $0.pathExtension == "plasma" }
            .compactMap { try? PropertyListDecoder().decode(Record.self, from: Data(contentsOf: $0)) }
            .sorted { $0.created > $1.created }
            .map { Simulation($0, store: self) }
        trashUnfinishedRuns(saved: Set(files.map { $0.deletingPathExtension().lastPathComponent }))
        Notifier.shared.start(self)
        perlmutter.signedIn = { [weak self] in self?.watchJobs() }
    }

    /// Quitting during a run leaves part of its output behind.
    private func trashUnfinishedRuns(saved: Set<String>) {
        let fm = FileManager.default
        for id in (try? fm.contentsOfDirectory(at: Self.runs, includingPropertiesForKeys: nil)) ?? [] where UUID(uuidString: id.lastPathComponent) != nil {
            if !saved.contains(id.lastPathComponent) { try? fm.trashItem(at: id, resultingItemURL: nil); continue }
            guard let s = sims.first(where: { $0.id.uuidString == id.lastPathComponent }) else { continue }
            for run in (try? fm.contentsOfDirectory(at: id, includingPropertiesForKeys: nil)) ?? [] where run.lastPathComponent != s.rec.output {
                try? fm.trashItem(at: run, resultingItemURL: nil)
            }
        }
    }

    func showHome() { open = nil; atPerlmutter = false }
    func showPerlmutter() { open = nil; atPerlmutter = true }

    var current: Simulation? { sims.first { $0.id == open } }
    var filtered: [Simulation] {
        // A search looks in every folder.
        search.isEmpty ? sims.filter { ($0.rec.folder ?? "") == place } : sims.filter { ($0.rec.title + " " + $0.kind.short + " " + $0.kind.name + " " + $0.codeName).localizedCaseInsensitiveContains(search) }
    }

    @discardableResult func create(_ input: Input, title: String? = nil) -> Simulation {
        var r = Record(title: title ?? input.title ?? "Untitled", input: input)
        r.folder = place.isEmpty ? nil : place
        let s = Simulation(r, store: self)
        sims.insert(s, at: 0)
        return s
    }

    /// Opens an OSIRIS deck from a file. The file itself is never changed.
    func openDeck() -> Bool {
        let panel = NSOpenPanel()
        panel.message = "Choose an OSIRIS input deck"
        // A source build keeps its example decks next to its bin folder.
        if let bin = Computer.osirisBuilds().values.first?.deletingLastPathComponent() {
            let decks = bin.deletingLastPathComponent().appending(path: "decks")
            if FileManager.default.fileExists(atPath: decks.path) { panel.directoryURL = decks }
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) < 1_000_000 else { throw DeckError(line: 1, message: "The file is too large to be an input deck") }
            show(create(.osiris(try OsirisDeck(text: String(contentsOf: url, encoding: .utf8))), title: url.lastPathComponent))
            return true
        } catch {
            let a = NSAlert()
            a.messageText = "\(url.lastPathComponent) is not an OSIRIS input deck."
            a.informativeText = (error as? DeckError).map { "Line \($0.line): \($0.message)" } ?? "The file is not text."
            a.runModal()
            return false
        }
    }

    func show(_ s: Simulation) { s.rec.viewed = s.rec.viewed || s.rec.done; open = s.id; if s.rec.done { save(s) } }

    func save(_ s: Simulation) {
        let rec = s.rec, url = folder.appending(path: "\(s.id.uuidString).plasma")
        Task.detached(priority: .utility) {
            let e = PropertyListEncoder(); e.outputFormat = .binary
            try? e.encode(rec).write(to: url, options: .atomic)
        }
        ChatShare.write(s)
    }

    func delete(_ s: Simulation) {
        guard !s.locked else { return }
        s.stop()
        if open == s.id { open = nil }
        sims.removeAll { $0.id == s.id }
        ChatShare.remove(s.id)
        try? FileManager.default.trashItem(at: folder.appending(path: "\(s.id.uuidString).plasma"), resultingItemURL: nil)
        try? FileManager.default.trashItem(at: Self.runs.appending(path: s.id.uuidString), resultingItemURL: nil)
    }
}
