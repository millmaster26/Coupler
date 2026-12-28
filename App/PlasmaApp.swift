import SwiftUI
import PlasmaCore

@main struct PlasmaApp: App {
    @State private var store = Store()
    @AppStorage(ChatShare.key) private var sharing = false
    @AppStorage("deckFirst") private var deckFirst = false

    init() {
        // Curly quotes and long dashes would break a deck typed in the raw editor.
        UserDefaults.standard.register(defaults: ["NSAutomaticQuoteSubstitutionEnabled": false, "NSAutomaticDashSubstitutionEnabled": false, "NSAutomaticTextReplacementEnabled": false])
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in OsirisRun.stopAll(); CodeSetup.stopAll() }
    }

    var body: some Scene {
        Window(Theme.appName, id: "main") {
            Root().environment(store)
                .frame(minWidth: 1040, minHeight: 680)
                .preferredColorScheme(.dark)
                .foregroundStyle(Theme.ink)
                .font(Theme.body)
        }
        .defaultSize(width: 1320, height: 840)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Simulation") { store.choosingProblem = true }.keyboardShortcut("n").disabled(!store.onboarded)
                Button("Open OSIRIS Deck…") { _ = store.openDeck() }.keyboardShortcut("o").disabled(!store.onboarded)
            }
            CommandGroup(before: .toolbar) {
                Button("Swap Plots and Input Deck") { withAnimation(.smooth(duration: 0.3)) { deckFirst.toggle() } }.keyboardShortcut("s", modifiers: [.command, .option]).disabled(store.current == nil)
                Divider()
            }
            CommandMenu("Simulation") {
                Button("Run") { store.current?.start() }.keyboardShortcut("r").disabled(store.current?.canRun != true)
                Button("Stop") { store.current?.cancel() }.keyboardShortcut(".").disabled(store.current?.status != .running)
                Menu("Run On") {
                    ForEach([Record.thisMac, Record.perlmutter], id: \.self) { m in
                        Toggle(m, isOn: Binding(get: { store.current?.rec.machine == m }, set: { if $0 { store.current?.rec.machine = m } }))
                    }
                }
                .disabled(store.current.map { $0.rec.input.code == nil || $0.status == .running } ?? true)
                Button("Show Run Folder in Finder") { if let f = store.current?.runFolder { NSWorkspace.shared.activateFileViewerSelecting([f]) } }.disabled(store.current?.runFolder == nil)
                Toggle("Share Plots with AI Chats", isOn: $sharing)
                    .onChange(of: sharing) { if sharing { store.sims.forEach(ChatShare.write) } else { ChatShare.remove() } }
                Divider()
                Button("Show Home") { store.showHome() }.keyboardShortcut("0").disabled(store.current == nil && !store.atPerlmutter)
                Button("Show Perlmutter") { store.showPerlmutter() }.disabled(!store.onboarded || store.atPerlmutter)
                Button("Show Welcome") { store.showHome(); store.onboarded = false }
            }
        }
    }
}

struct Root: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        ZStack {
            if store.onboarded {
                NavigationStack {
                    ZStack {
                        Theme.back.ignoresSafeArea()
                        if let s = store.current { Workspace(sim: s).id(s.id).transition(.opacity) }
                        else if store.atPerlmutter { PerlmutterPage().transition(.opacity) }
                        else { Home().transition(.opacity) }
                    }
                    .animation(.smooth(duration: 0.25), value: store.open)
                    .animation(.smooth(duration: 0.25), value: store.atPerlmutter)
                }
                .sheet(isPresented: $store.choosingProblem) { ProblemChooser() }
            } else {
                Onboarding().transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.6), value: store.onboarded)
        .background(Theme.back)
    }
}
