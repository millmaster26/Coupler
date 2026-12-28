import SwiftUI
import PlasmaCore

/// Gets the chosen codes ready in the background, one after the other, so that each build has the whole Mac.
@MainActor @Observable final class CodeInstaller {
    enum State: Equatable { case waiting, needsTools, working(CodeSetup.Stage), ready, failed(String), approval(URL) }
    struct Job: Identifiable { var id: String; var state: State }
    private(set) var jobs: [Job] = []
    private(set) var installing = false
    private(set) var toolProblem: String?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Codes that were not finished when the app quit.
    private static let key = "settingUp"

    init() { let left = UserDefaults.standard.stringArray(forKey: Self.key) ?? []; if !left.isEmpty { begin(left) } }

    /// Homebrew packages that are not here yet.
    var tools: [String] {
        jobs.filter { $0.state == .needsTools }.flatMap { CodeSetup.missing(for: $0.id) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    var hasBrew: Bool { CodeSetup.brew != nil }
    var busy: Bool { installing || jobs.contains { if case .working = $0.state { true } else { $0.state == .waiting } } }
    /// Something is going on, or needs an answer.
    var unfinished: [Job] { jobs.filter { $0.state != .ready } }

    /// Starts with every code that is not on this Mac yet.
    func begin(_ codes: [String]) {
        for id in codes {
            guard let c = Computer.codes.first(where: { $0.id == id }), Computer.find(c.binaries) == nil else { continue }
            let state: State = CodeSetup.approval[id].map { .approval($0) } ?? (CodeSetup.missing(for: id).isEmpty ? .waiting : .needsTools)
            if let i = jobs.firstIndex(where: { $0.id == id }) {
                if case .working = jobs[i].state { continue }
                jobs[i].state = state
            } else { jobs.append(Job(id: id, state: state)) }
        }
        next()
    }

    func retry(_ id: String) { begin([id]) }
    func dismiss(_ id: String) {
        guard let j = jobs.first(where: { $0.id == id }) else { return }
        if case .working = j.state { work?.cancel() }
        jobs.removeAll { $0.id == id }; remember()
    }

    func installTools() {
        guard !installing, !tools.isEmpty else { return }
        installing = true; toolProblem = nil
        let list = tools
        Task {
            do { try await CodeSetup.install(list) } catch { toolProblem = (error as? CodeSetup.Failure)?.message ?? error.localizedDescription }
            installing = false
            begin(jobs.filter { $0.state == .needsTools }.map(\.id))
        }
    }

    private func set(_ id: String, _ s: State) { if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].state = s } }
    private func remember() {
        UserDefaults.standard.set(jobs.filter { switch $0.state { case .waiting, .needsTools, .working: true; default: false } }.map(\.id), forKey: Self.key)
    }

    private func next() {
        remember()
        guard work == nil, let id = jobs.first(where: { $0.state == .waiting })?.id else { return }
        set(id, .working(.source))
        work = Task {
            do {
                try await CodeSetup.build(id) { s in Task { @MainActor in if case .working = self.jobs.first(where: { $0.id == id })?.state { self.set(id, .working(s)) } } }
                set(id, .ready)
            } catch is CancellationError {
            } catch { set(id, .failed((error as? CodeSetup.Failure)?.message ?? error.localizedDescription)) }
            work = nil
            next()
        }
    }
}

/// One line for each code, with what is happening or what it needs.
struct InstallList: View {
    @Environment(Store.self) private var store
    var all = false

    var body: some View {
        let installer = store.installer, jobs = all ? installer.jobs : installer.unfinished
        if !jobs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(jobs) { j in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(j.id).font(Theme.title).frame(width: 90, alignment: .leading)
                        Text(text(j.state)).foregroundStyle(color(j.state)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        if case .working = j.state { ProgressView().controlSize(.small) }
                        if case .failed = j.state { Button("Try again") { installer.retry(j.id) }.buttonStyle(.glass) }
                        if case .approval(let url) = j.state { Link("Request access", destination: url) }
                        if j.state != .ready { Button("Skip \(j.id)", systemImage: "xmark") { installer.dismiss(j.id) }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Theme.dim).help("Skip \(j.id)") }
                    }
                }
                if !installer.tools.isEmpty {
                    if installer.hasBrew {
                        Button(installer.installing ? "Installing" : "Install \(installer.tools.joined(separator: ", "))") { installer.installTools() }
                            .buttonStyle(PrimaryButton(large: false)).disabled(installer.installing).help("Installs these with Homebrew, then compiles the codes that need them")
                    } else { Link("These need Homebrew. Get it from brew.sh", destination: URL(string: "https://brew.sh")!) }
                }
                if let why = installer.toolProblem { Text(why).foregroundStyle(.red).textSelection(.enabled) }
            }
        }
    }

    private func text(_ s: CodeInstaller.State) -> String {
        switch s {
        case .waiting: "Waiting for its turn"
        case .needsTools: "Needs a compiler or library first"
        case .working(.source): "Downloading the source"
        case .working(.compile): "Compiling. This can take several minutes"
        case .working(.test): "Running a small test"
        case .ready: "Compiled and tested"
        case .failed(let why): why
        case .approval: "Its owners approve each user before they can download it"
        }
    }
    private func color(_ s: CodeInstaller.State) -> Color { if case .failed = s { .red } else { Theme.dim } }
}
