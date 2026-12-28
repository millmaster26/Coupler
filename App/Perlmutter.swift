import SwiftUI
import PlasmaCore

/// The sign-in and what NERSC reports about it.
@MainActor @Observable final class Perlmutter {
    enum Phase { case signedOut, signingIn, signedIn }
    private(set) var phase = Phase.signedOut
    private(set) var problem: String?
    /// Nil until NERSC has answered.
    private(set) var projects: [Allocation]?
    /// What NERSC sent, when it was not the expected table.
    private(set) var unread: String?
    private(set) var loading = false
    var user = UserDefaults.standard.string(forKey: "nerscUser") ?? ""

    /// OSIRIS programs there, by number of dimensions. Nil until they have been looked for.
    private(set) var builds: [Int: String]?
    private(set) var building = false
    private(set) var buildProblem: String?

    @ObservationIgnored private(set) var remote = Remote.perlmutter
    /// Called after every sign-in, to catch up with jobs.
    @ObservationIgnored var signedIn: () -> Void = {}
    @ObservationIgnored private var triedKey = false
    @ObservationIgnored private var work: Task<Void, Never>?

    init() {
        // Lets the test copy of the app use a stand-in server. The real app ignores this.
        let env = ProcessInfo.processInfo.environment
        if Bundle.main.bundleIdentifier?.hasSuffix(".test") == true, let config = env["PLASMA_SSH_CONFIG"], let host = env["PLASMA_SSH_HOST"] {
            remote = Remote(host: host, hostKey: env["PLASMA_SSH_KEY"], folder: URL(filePath: config).deletingLastPathComponent().appending(path: "c"), config: config)
        }
        Task {
            // Asks the background ssh on this Mac. No connection is made.
            if await remote.isConnected() { phase = .signedIn; load(); signedIn() }
            if user.isEmpty, let u = await remote.configuredUser(), u != NSUserName() || Bundle.main.bundleIdentifier?.hasSuffix(".test") == true { user = u }
        }
    }

    /// Called when the page opens. A key that sshproxy made today signs in without a password.
    func useKeyIfPossible() {
        guard phase == .signedOut, !triedKey else { return }
        triedKey = true
        work = Task {
            guard !user.isEmpty, await remote.hasValidKey(), phase == .signedOut else { return }
            await connect(secret: nil)
        }
    }

    func signIn(password: String, code: String) {
        work?.cancel()
        work = Task { await connect(secret: password + code) }
    }

    func cancel() { work?.cancel(); phase = .signedOut }

    private func connect(secret: String?) async {
        phase = .signingIn; problem = nil
        do {
            try await remote.connect(user: user, secret: secret)
            if Task.isCancelled { return }
            UserDefaults.standard.set(user, forKey: "nerscUser")
            phase = .signedIn
            load(); signedIn()
        } catch {
            if Task.isCancelled || error is CancellationError { return }
            phase = .signedOut
            // A key that fails is no news: the form is there anyway.
            if secret != nil { problem = (error as? Remote.Failure)?.message ?? error.localizedDescription }
        }
    }

    func load() {
        guard phase == .signedIn, !loading else { return }
        loading = true; problem = nil
        Task {
            defer { loading = false }
            do {
                let text = try await remote.run(Allocation.command)
                projects = Allocation.parse(text)?.sorted { $0.usable > $1.usable }
                unread = projects == nil ? text.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            } catch {
                problem = (error as? Remote.Failure)?.message ?? error.localizedDescription
                await checkConnection()
            }
        }
    }

    func checkConnection() async { if await !remote.isConnected(), phase == .signedIn { phase = .signedOut; projects = nil; builds = nil; building = false } }

    func findOsiris() {
        buildProblem = nil; builds = nil
        Task {
            do {
                let found = try await remote.osirisBuilds()
                // A build that was started earlier may still be going.
                if found.isEmpty, (try? await remote.build()) == .running { builds = found; follow() } else { builds = found }
            } catch { buildProblem = (error as? Remote.Failure)?.message ?? error.localizedDescription; await checkConnection() }
        }
    }

    func buildOsiris(_ source: URL, dimensions: Int) {
        guard !building else { return }
        building = true; buildProblem = nil
        Task {
            do { try await remote.startBuild(source: source, dimensions: dimensions); building = false; follow() }
            catch { building = false; buildProblem = (error as? Remote.Failure)?.message ?? error.localizedDescription }
        }
    }

    private func follow() {
        guard !building else { return }
        building = true
        Task {
            defer { building = false }
            while phase == .signedIn {
                try? await Task.sleep(for: .seconds(15))
                switch try? await remote.build() {
                case .done: builds = (try? await remote.osirisBuilds()) ?? builds; return
                case .failed(let why): buildProblem = why; return
                case .running: continue
                case nil: await checkConnection()
                }
            }
        }
    }

    func signOut() {
        builds = nil; buildProblem = nil; phase = .signedOut; projects = nil; unread = nil; problem = nil
        Task { await remote.disconnect() }
    }
}

struct PerlmutterPage: View {
    @Environment(Store.self) private var store

    var body: some View {
        let p = store.perlmutter
        Group {
            if p.phase == .signedIn { AllocationList(perlmutter: p).transition(.opacity) } else { SignInForm(perlmutter: p).transition(.opacity) }
        }
        .animation(.smooth(duration: 0.3), value: p.phase)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Perlmutter")
        .toolbar {
            ToolbarItem(placement: .navigation) { HomeButton() }
        }
        .onAppear { p.useKeyIfPossible() }
    }
}

struct SignInForm: View {
    @Bindable var perlmutter: Perlmutter
    @State private var password = ""
    @State private var code = ""
    @FocusState private var focus: Field?
    private enum Field { case user, password, code }

    private var busy: Bool { perlmutter.phase == .signingIn }
    private var ready: Bool { !perlmutter.user.isEmpty && !password.isEmpty && code.count == 6 }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Sign in to Perlmutter").font(Theme.display).padding(.bottom, 8)
            field("NERSC user name") { TextField("", text: $perlmutter.user).textContentType(.username).focused($focus, equals: .user) }
            field("Password") { SecureField("", text: $password).textContentType(.password).focused($focus, equals: .password) }
                .help("Sent only to NERSC, and not saved")
            field("One-time code") {
                TextField("", text: $code).textContentType(.oneTimeCode).monospacedDigit().focused($focus, equals: .code)
                    .onChange(of: code) { let d = String(code.filter(\.isNumber).prefix(6)); if d != code { code = d } }
            }
            HStack(alignment: .top, spacing: 16) {
                Button(busy ? "Signing in" : "Sign in", action: submit).buttonStyle(PrimaryButton())
                    .keyboardShortcut(.defaultAction).disabled(!ready || busy).opacity(ready && !busy ? 1 : 0.4)
                if busy { Button("Cancel") { perlmutter.cancel() }.buttonStyle(.glass).controlSize(.extraLarge).keyboardShortcut(.cancelAction) }
            }
            .padding(.top, 8)
            // Two lines are always reserved, so the form does not move when an error appears.
            Text(perlmutter.problem ?? " ").foregroundStyle(.red).lineLimit(2, reservesSpace: true)
        }
        .frame(width: 380)
        .onAppear { focus = perlmutter.user.isEmpty ? .user : .password }
        .onChange(of: perlmutter.problem) { if perlmutter.problem != nil { focus = .code } }
    }

    private func submit() {
        guard ready, !busy else { return }
        perlmutter.signIn(password: password, code: code)
        // A code works once.
        code = ""
    }

    private func field(_ label: String, @ViewBuilder _ input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).foregroundStyle(Theme.dim)
            input().textFieldStyle(.plain).font(.system(size: 13)).labelsHidden().accessibilityLabel(label)
                .padding(.horizontal, 14).frame(height: 40)
                .background(.white.opacity(0.07), in: .rect(cornerRadius: 12, style: .continuous))
        }
        .disabled(busy)
    }
}

struct AllocationList: View {
    var perlmutter: Perlmutter

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    Text("Allocations").font(Theme.display)
                    Spacer()
                    if perlmutter.loading { ProgressView().controlSize(.small) }
                    IconButton(name: "Refresh", symbol: "arrow.clockwise") { perlmutter.load() }.disabled(perlmutter.loading)
                    Button("Sign out") { perlmutter.signOut() }.buttonStyle(.glass).controlSize(.large)
                        .help("Signed in as \(perlmutter.user). You stay signed in until 8 hours after the last use.")
                }
                if let problem = perlmutter.problem { Text(problem).foregroundStyle(.red) }
                if let list = perlmutter.projects {
                    if list.isEmpty { Text("NERSC lists no projects for this account.").foregroundStyle(Theme.dim) } else { table(list) }
                } else if let text = perlmutter.unread {
                    Text("This is what NERSC sent. It is not the usual list of projects.").foregroundStyle(Theme.dim)
                    Text(text.isEmpty ? "(nothing)" : text).font(Theme.deck).textSelection(.enabled).padding(18).frame(maxWidth: .infinity, alignment: .leading).panel()
                }
            }
            .padding(28)
        }
        .scrollIndicators(.never)
    }

    private func table(_ list: [Allocation]) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 40, verticalSpacing: 22) {
            GridRow {
                Text("Project").gridColumnAlignment(.leading)
                Text("Node hours you can use").frame(maxWidth: .infinity, alignment: .trailing)
                Text("Left in your share")
                Text("Left in the project")
            }
            .foregroundStyle(Theme.dim)
            ForEach(list) { a in
                GridRow(alignment: .firstTextBaseline) {
                    Text(a.project).font(Theme.title)
                    hours(max(0, a.usable)).font(Theme.display)
                    hours(a.myLeft).font(Theme.title)
                    hours(a.left).font(Theme.title)
                }
                .textSelection(.enabled)
            }
        }
        .padding(24).panel()
    }

    private func hours(_ v: Double) -> Text {
        Text(v, format: .number.precision(.fractionLength(abs(v) < 100 && v != v.rounded() ? 1 : 0))).foregroundStyle(v < 0 ? .red : Theme.ink)
    }
}
