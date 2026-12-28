import SwiftUI
import PlasmaCore

struct Home: View {
    @Environment(Store.self) private var store
    @State private var naming = false
    @State private var name = ""
    /// The folder that gets a new name. Nil while making one.
    @State private var old: String?

    private func ask(_ path: String?) { old = path; name = path.map(Store.name) ?? ""; naming = true }

    var body: some View {
        ScrollView {
            if !store.place.isEmpty { FolderPath().padding([.horizontal, .top], 28) }
            if !store.installer.unfinished.isEmpty { InstallList().padding(18).panel().padding([.horizontal, .top], 28) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 24)], alignment: .leading, spacing: 28) {
                NewCard { store.choosingProblem = true }
                if store.search.isEmpty { ForEach(store.subfolders(of: store.place), id: \.self) { f in FolderCard(path: f) { ask(f) } } }
                ForEach(store.filtered) { s in SimCard(sim: s) }
            }
            .padding(28)
        }
        .scrollIndicators(.never)
        .navigationTitle("Simulations")
        .searchable(text: Bindable(store).search, placement: .toolbar, prompt: "Search simulations")
        .alert(old == nil ? "New folder" : "Rename folder", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button(old == nil ? "Create" : "Rename") { if let old { store.renameFolder(old, name) } else { store.addFolder(name, in: store.place) } }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Folder", systemImage: "folder.badge.plus") { ask(nil) }.help(store.place.isEmpty ? "New folder" : "New folder inside \(Store.name(store.place))")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Perlmutter", systemImage: "server.rack") { store.showPerlmutter() }.labelStyle(.titleAndIcon)
                    .help(store.perlmutter.phase == .signedIn ? "Show your allocations" : "Sign in and show your allocations")
            }
        }
    }
}

struct CardLabel: View {
    var title: String
    var detail: String
    var color: Color = Theme.dim
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Theme.title).lineLimit(1)
            Spacer()
            Text(detail).foregroundStyle(color)
        }
    }
}

struct NewCard: View {
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(hover ? Theme.raised : Theme.panel).stroke(Theme.edge)
                    .aspectRatio(1.5, contentMode: .fit)
                    .overlay { Image(systemName: "plus").font(.system(size: 34, weight: .light)).foregroundStyle(hover ? Theme.ink : Theme.dim) }
                CardLabel(title: "New simulation", detail: "⌘N")
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct SimCard: View {
    var sim: Simulation
    @Environment(Store.self) private var store
    @State private var hoverX: Double?

    /// Moving the pointer across a finished card plays the run back.
    private var map: ByteMap? {
        let f = sim.rec.frames
        guard !f.isEmpty else { return nil }
        let i = hoverX.map { Int($0 * Double(f.count - 1)) } ?? f.count - 1
        return sim.cardMap(f[max(0, min(f.count - 1, i))])
    }

    var body: some View {
        Button { store.show(sim) } label: {
            VStack(spacing: 10) {
                ZStack {
                    Color(white: 0.02)
                    GlyphImage(map: map, kind: sim.kind, small: true, brightness: sim.status == .running ? 0.6 : 0.85)
                    switch sim.status {
                    case .running: 
                        VStack(spacing: 8) {
                            Flask(level: sim.progress, color: sim.kind.color, bubbling: sim.stage != .queued && sim.stage != .signedOut).frame(height: 64)
                            Text(sim.runningText).monospacedDigit()
                        }
                        .padding(16).background(.black.opacity(0.7), in: .rect(cornerRadius: 18, style: .continuous))
                        .accessibilityElement(children: .ignore).accessibilityLabel("Progress").accessibilityValue(sim.runningText)
                    case .done where hoverX == nil: DoneMark(kind: sim.kind, pulsing: !sim.rec.viewed)
                    case .failed: Label("Run failed", systemImage: "exclamationmark.triangle.fill").padding(12).glassEffect()
                    default: EmptyView()
                    }
                }
                .aspectRatio(1.5, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 22, style: .continuous))
                .overlay { GeometryReader { g in
                    Color.clear.contentShape(.rect).onContinuousHover { p in
                        if case .active(let l) = p, sim.status == .done { hoverX = l.x / g.size.width } else { hoverX = nil }
                    }
                } }
                CardLabel(title: sim.rec.title, detail: sim.codeName, color: sim.kind.color)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu { SimMenu(sim: sim) }
    }
}

/// Unopened results pulse until they are looked at: PIC throws off particles, hydro sends out ripples.
struct DoneMark: View {
    var kind: CodeKind
    var pulsing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if pulsing && !reduceMotion {
                TimelineView(.animation) { ctx in
                    Canvas { g, size in
                        let t = ctx.date.timeIntervalSinceReferenceDate, c = CGPoint(x: size.width / 2, y: size.height / 2)
                        if kind == .pic {
                            for i in 0..<28 {
                                let h = Double(hash(i, 7)), u = (t / 2.2 + h).truncatingRemainder(dividingBy: 1)
                                let a = Double(i) / 28 * 2 * .pi + h, r = 30 + 48 * u, s = 3.2 * (1 - u) + 0.8
                                g.fill(Path(ellipseIn: CGRect(x: c.x + r * cos(a) - s / 2, y: c.y + r * sin(a) - s / 2, width: s, height: s)), with: .color(kind.color.opacity(1 - u)))
                            }
                        } else {
                            for i in 0..<3 {
                                let u = (t / 3 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                                var p = Path()
                                for k in 0...90 {
                                    let a = Double(k) / 90 * 2 * .pi, r = 30 + 46 * u + 3 * u * sin(6 * a + 2 * t)
                                    let q = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
                                    if k == 0 { p.move(to: q) } else { p.addLine(to: q) }
                                }
                                g.stroke(p, with: .color(kind.color.opacity(0.9 * (1 - u))), lineWidth: 1.5)
                            }
                        }
                    }
                }
                .frame(width: 170, height: 170)
            }
            Image(systemName: "checkmark").font(.system(size: 20, weight: .semibold))
                .frame(width: 54, height: 54).glassEffect(.regular.tint(.black.opacity(0.4)), in: .circle)
        }
        .accessibilityElement().accessibilityLabel(pulsing ? "Done, not opened yet" : "Done")
    }
}

struct ProblemChooser: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useOsiris") private var osiris = true
    @State private var found = false

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("New simulation").font(Theme.display)
            HStack(alignment: .top, spacing: 24) {
                ForEach(CodeKind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(kind.name).foregroundStyle(kind.color)
                            Spacer()
                            if kind == .pic && found {
                                Segments(items: [(false, "Built-in"), (true, "OSIRIS")], selection: $osiris)
                            }
                        }
                        .frame(height: 28)
                        if kind == .pic && found && osiris {
                            ForEach(OsirisDeck.Template.allCases, id: \.self) { t in ProblemRow(title: t.title) { open(.osiris(OsirisDeck(t))) } }
                            ProblemRow(title: "Open input deck", symbol: "folder") { if store.openDeck() { dismiss() } }
                        } else {
                            ForEach(Problem.all(kind), id: \.self) { p in ProblemRow(title: p.title) { open(.builtIn(Deck(p))) } }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass).controlSize(.large) }
        }
        .padding(32).frame(width: 720)
        .onAppear { found = !Computer.osirisBuilds().isEmpty }
    }

    private func open(_ i: Input) { store.show(store.create(i)); dismiss() }
}

struct ProblemRow: View {
    var title: String
    var symbol = "chevron.right"
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack { Text(title).font(Theme.title); Spacer(); Image(systemName: symbol).foregroundStyle(Theme.dim) }
                .padding(.horizontal, 14).frame(height: 46)
                .background(.white.opacity(hover ? 0.10 : 0.05), in: .rect(cornerRadius: 13, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct SimMenu: View {
    var sim: Simulation
    @Environment(Store.self) private var store
    var body: some View {
        if let f = sim.runFolder { Button("Show Run Folder in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f]) } }
        MoveMenu(sim: sim)
        Button("Move to Trash", role: .destructive) { store.delete(sim) }.disabled(sim.locked)
    }
}
