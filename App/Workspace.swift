import SwiftUI
import Charts
import UniformTypeIdentifiers
import PlasmaCore

struct Workspace: View {
    enum Focus: Equatable { case both, plots, deck, plot(String) }
    @Bindable var sim: Simulation
    @Environment(Store.self) private var store
    @State private var focus = Focus.both

    var body: some View {
        Tiles(focus: focus) { PlotsPane(sim: sim, focus: $focus) } deck: { DeckPane(sim: sim, focus: $focus) }
            .padding([.horizontal, .bottom], 12)
            .animation(.smooth(duration: 0.3), value: focus)
            .navigationTitle(sim.rec.title)
            .toolbar {
                ToolbarItem(placement: .navigation) { HomeButton() }
                ToolbarItem(placement: .principal) { RunStatus(sim: sim) }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .primaryAction) { HStack(spacing: 8) { if sim.rec.input.code != nil { MachineMenu(sim: sim) }; RunButton(sim: sim) } }.sharedBackgroundVisibility(.hidden)
            }
            .sheet(isPresented: $sim.asking) { JobSheet(sim: sim) }
            .onChange(of: sim.status) { if sim.status == .done { store.show(sim) } }
            .onChange(of: sim.rec.plots) { if sim.rec.done { store.save(sim) } }
            .task {
                // AppKit focuses the first text field on open. Clear that so stray typing can't change the deck.
                try? await Task.sleep(for: .milliseconds(50))
                NSApp.windows.first { $0.isVisible }?.makeFirstResponder(nil)
            }
    }
}

/// The plots and the input deck side by side. Drag a header to swap sides, or the gap to resize.
struct Tiles<Plots: View, Input: View>: View {
    var focus: Workspace.Focus
    @ViewBuilder var plots: Plots
    @ViewBuilder var deck: Input
    @AppStorage("deckFirst") private var deckFirst = false
    @AppStorage("deckWidth") private var deckWidth = 400.0
    @State private var grab: (deck: Bool, from: CGFloat, by: CGFloat)?
    @State private var resizing: Double?
    @State private var overGap = false
    private let gap: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let all = geo.size.width, both = focus == .both
            let dw = both ? min(max(320, deckWidth), max(320, all - gap - 440)) : all, pw = both ? all - gap - dw : all
            let px = both && deckFirst ? dw + gap : 0, dx = both && !deckFirst ? pw + gap : 0
            ZStack(alignment: .topLeading) {
                if focus != .deck {
                    plots.environment(\.grip, both ? grip(false, x: px, width: pw, all: all) : nil)
                        .frame(width: pw, height: geo.size.height).offset(x: grab.map { $0.deck ? px : $0.from + $0.by } ?? px).zIndex(grab?.deck == false ? 1 : 0)
                }
                if both || focus == .deck {
                    deck.environment(\.grip, both ? grip(true, x: dx, width: dw, all: all) : nil)
                        .frame(width: dw, height: geo.size.height).offset(x: grab.map { $0.deck ? $0.from + $0.by : dx } ?? dx).zIndex(grab?.deck == true ? 1 : 0)
                }
                if both && grab == nil {
                    Capsule().fill(.white.opacity(overGap || resizing != nil ? 0.35 : 0)).frame(width: 3, height: 44)
                        .frame(width: gap, height: geo.size.height).contentShape(.rect)
                        .onHover { overGap = $0 }.pointerStyle(.columnResize)
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { d in
                            if resizing == nil { resizing = dw }
                            deckWidth = min(max(320, resizing! + (deckFirst ? 1 : -1) * d.translation.width), all - gap - 440)
                        }.onEnded { _ in resizing = nil })
                        .offset(x: deckFirst ? dw : pw)
                }
            }
        }
    }

    private func grip(_ isDeck: Bool, x: CGFloat, width: CGFloat, all: CGFloat) -> AnyGesture<DragGesture.Value> {
        AnyGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global).onChanged { d in
            if grab == nil { grab = (isDeck, x, 0) }
            grab!.by = d.translation.width
            // The other pane moves over once this one is past the middle.
            let left = grab!.from + grab!.by + width / 2 < all / 2, first = isDeck ? left : !left
            if first != deckFirst { withAnimation(.smooth(duration: 0.28)) { deckFirst = first } }
        }.onEnded { _ in withAnimation(.smooth(duration: 0.28)) { grab = nil } })
    }
}

extension EnvironmentValues { @Entry var grip: AnyGesture<DragGesture.Value>? }

/// Title and buttons of a pane. The empty part is the handle for moving it.
struct PaneHeader<Buttons: View>: View {
    var title: String
    @ViewBuilder var buttons: Buttons
    @Environment(\.grip) private var grip
    var body: some View {
        HStack {
            Text(title).font(Theme.title)
            Spacer()
            buttons
        }
        .frame(height: 30)
        .padding([.horizontal, .top], 16).contentShape(.rect)
        .pointerStyle(grip == nil ? .default : .grabIdle)
        .gesture(grip ?? AnyGesture(DragGesture(minimumDistance: .infinity)))
        .padding([.horizontal, .top], -16)
    }
}

struct RunButton: View {
    var sim: Simulation
    var body: some View {
        // Both states have the same size, so nothing moves when a run starts.
        Group {
            if sim.status == .running { Button { sim.cancel() } label: { Text("Stop run").frame(width: 100) }.buttonStyle(PrimaryButton(large: false)) }
            else {
                Button { sim.start() } label: { Text("Run simulation").frame(width: 100) }.buttonStyle(PrimaryButton(color: sim.kind.color, large: false))
                    .disabled(!sim.canRun).opacity(sim.canRun ? 1 : 0.4).help(sim.canRun ? "Run simulation (Command-R)" : "Fix the input deck first")
            }
        }
        .padding(.trailing, 4)
    }
}

extension Simulation {
    var runningText: String {
        let p = "\(Int(progress * 100))%"
        return switch stage { case nil, .running: "Running, \(p)"; case .queued: "In the queue"; case .copying: "Copying, \(p)"; case .signedOut: "Sign in to check" }
    }
}

struct RunStatus: View {
    var sim: Simulation
    @Environment(Store.self) private var store
    var body: some View {
        HStack(spacing: 10) {
            if case .failed = sim.status { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20)).foregroundStyle(.red) }
            else { Flask(level: sim.status == .draft ? 0 : sim.progress, color: sim.kind.color, bubbling: sim.status == .running && sim.stage != .queued && sim.stage != .signedOut).frame(height: 34) }
            Group {
                switch sim.status {
                case .running where sim.stage == .signedOut: Button(sim.runningText) { store.showPerlmutter() }.buttonStyle(.glass)
                case .running: Text(sim.runningText).monospacedDigit()
                case .done: Text("Finished in \(Simulation.duration(sim.rec.wallTime))").foregroundStyle(Theme.dim)
                case .draft: if sim.previous != nil { Button("Restore last run") { sim.restore() }.buttonStyle(.glass) } else { Text("Not run yet").foregroundStyle(Theme.dim) }
                case .failed: Text("Run failed").foregroundStyle(.red)
                }
            }
            .frame(width: 130, alignment: .leading)
        }
        .frame(height: 38)
    }
}

struct IconButton: View {
    var name: String
    var symbol: String
    var on = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? .black : Theme.ink)
                .frame(width: 30, height: 30)
                .background(on ? Theme.ink : .clear, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
        .help(name).accessibilityLabel(name)
    }
}

// MARK: Plots

struct PlotsPane: View {
    @Bindable var sim: Simulation
    @Binding var focus: Workspace.Focus
    @State private var adding = false
    @State private var playing = false

    private var shown: [PlotSpec] {
        if case .plot(let id) = focus { return sim.rec.plots.filter { $0.id == id } }
        return sim.rec.plots
    }
    private var single: Bool { if case .plot = focus { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PaneHeader(title: "Plots") {
                IconButton(name: "Export plots and data", symbol: "square.and.arrow.up") { Exporter.save(sim) }.disabled(sim.rec.times.isEmpty)
                IconButton(name: focus == .both ? "Maximize plots" : "Show input deck", symbol: focus == .both ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                    focus = focus == .both ? .plots : .both
                }
            }
            if case .failed(let why) = sim.status {
                Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            if sim.rec.input.code == nil || sim.frame?.scalars.isEmpty != true { Readouts(sim: sim) }
            if single, let s = shown.first {
                PlotCard(sim: sim, spec: s, focus: $focus).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(shown) { s in PlotCard(sim: sim, spec: s, focus: $focus).frame(height: s.form == .map || shown.count == 1 ? 380 : 270) }
                        Button("New plot", systemImage: "plus") { adding = true }
                            .buttonStyle(.glass).controlSize(.large)
                            .popover(isPresented: $adding, arrowEdge: .trailing) { PlotChooser(sim: sim) }
                            .padding(.vertical, 8)
                            // Otherwise the first setting gets the focus, and an arrow key would change it.
                            .onChange(of: adding) { if !adding { Task { try? await Task.sleep(for: .milliseconds(300)); NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeFirstResponder(nil) } } }
                    }
                }
                .scrollIndicators(.never)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
            if sim.rec.frames.count > 1 { scrubber }
        }
        .padding(16)
        .panel()
    }

    private var scrubber: some View {
        let last = sim.rec.frames.count - 1
        return HStack(spacing: 12) {
            Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") { playing.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).disabled(sim.status == .running)
            Slider(value: Binding(get: { Double(sim.scrub ?? last) }, set: { sim.scrub = Int($0) == last ? nil : Int($0) }), in: 0...Double(last))
                .tint(sim.kind.color).accessibilityLabel("Time")
            Text("t = " + String(format: "%.2f", sim.frame?.time ?? 0)).monospacedDigit().frame(width: 74, alignment: .trailing)
        }
        .task(id: playing) {
            guard playing else { return }
            if sim.scrub == nil { sim.scrub = 0 }
            while !Task.isCancelled, let i = sim.scrub {
                try? await Task.sleep(for: .milliseconds(42))
                if Task.isCancelled { return }
                sim.scrub = i + 1 >= last ? nil : i + 1
            }
            playing = false
        }
    }
}

struct Readouts: View {
    var sim: Simulation
    private var names: [String] {
        sim.rec.input.code != nil ? ["Field energy", "Kinetic energy", "Total energy"] : sim.kind == .pic ? ["Field energy", "Kinetic energy", "Total energy", "Momentum"] : ["Mass", "Kinetic energy", "Vertical kinetic energy", "Total energy"]
    }
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(names, id: \.self) { n in
                VStack(alignment: .leading, spacing: 4) {
                    Text(n).font(Theme.label).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.8)
                    Text(sim.frame?.scalars[n].map(Self.number) ?? " ").font(Theme.title).lineLimit(1).minimumScaleFactor(0.7)
                        .contentTransition(.identity)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(Theme.raised, in: .rect(cornerRadius: 14, style: .continuous))
    }

    static func number(_ v: Double) -> String {
        if abs(v) < 1e-12 { return "0" }
        let e = Int(floor(log10(abs(v))))
        if (-2...3).contains(e) { return String(format: "%.4g", v).replacingOccurrences(of: "-", with: "−") }
        let sup = String(e).map { ["-": "⁻", "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹"][$0] ?? "" }.joined()
        let m = v / pow(10, Double(e))
        if abs(m - 1) < 1e-6 { return "10" + sup }
        return String(format: "%.2f", m).replacingOccurrences(of: "-", with: "−") + " × 10" + sup
    }
}

struct PlotCard: View {
    @Bindable var sim: Simulation
    var spec: PlotSpec
    @Binding var focus: Workspace.Focus
    /// Drawn once into a picture: no buttons, no animation.
    var still = false
    @State private var tools = MarkTools()
    @State private var reveal: Float = 0
    @State private var changing = false
    @Environment(Store.self) private var store: Store?

    /// Keeps the place of the plot and the drawings on it.
    private func replace(with new: PlotSpec) {
        guard let i = sim.rec.plots.firstIndex(where: { $0.id == spec.id }), new.id == spec.id || !sim.rec.plots.contains(where: { $0.id == new.id }) else { return }
        let old = spec.id
        if focus == .plot(old) { focus = .plot(new.id) }
        for n in sim.rec.notes.indices { for end in ["", " whole"] where sim.rec.notes[n].plot == old + end { sim.rec.notes[n].plot = new.id + end } }
        sim.rec.plots[i] = new
        // A plot that was made here stays the same in every simulation.
        if let store, let j = store.myPlots.firstIndex(where: { $0.id == old }) { store.myPlots[j] = new }
        if sim.rec.done { store?.save(sim) }
    }

    private var lowerName: String { spec.name.prefix(1).lowercased() + spec.name.dropFirst() }
    /// An outside code only writes what its deck asks for.
    private var notWritten: Bool { !sim.writes(spec) }
    /// Zoomed to the plasma, or the whole box when asked.
    private var canZoom: Bool { spec.form == .profile && spec.xLabel == "x" && sim.plasmaRange != nil }
    private var maximized: Bool { focus == .plot(spec.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if tools.active { MarkBar(tools: tools, sim: sim) } else { Text(spec.name).font(Theme.title) }
                Spacer()
                if !still {
                if spec.form != .map { IconButton(name: "Change lines, colors and legend", symbol: "paintpalette") { changing = true } }
                if canZoom { IconButton(name: sim.wholeBox ? "Zoom to the plasma" : "Show the whole box", symbol: sim.wholeBox ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.line.vertical.and.arrow.right") { sim.wholeBox.toggle() } }
                IconButton(name: tools.active ? "Stop drawing" : "Draw on this plot", symbol: "pencil.and.scribble", on: tools.active) { tools.active.toggle(); tools.editing = nil; tools.selected = nil }
                IconButton(name: maximized ? "Show all plots" : "Maximize plot", symbol: maximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    focus = maximized ? .both : .plot(spec.id)
                }
                }
            }
            .frame(height: 30)
            Group {
                if notWritten { Text("This deck does not write \(lowerName).").foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else if spec.form == .map { mapPlot } else { linePlot }
            }
            .frame(maxHeight: .infinity)
            if !notWritten { PlotKey(spec: spec, map: spec.form == .map ? sim.frame?.maps[spec.name] : nil, kind: sim.kind) }
        }
        .padding(14)
        .popover(isPresented: $changing, arrowEdge: .trailing) {
            PlotMaker(sim: sim, changing: spec, back: { changing = false }, add: { replace(with: $0); changing = false }).padding(16).frame(width: 420, height: 660)
        }
        .background(.black, in: .rect(cornerRadius: 14, style: .continuous))
        .contextMenu {
            if spec.form != .map { Button("Change Lines, Colors and Legend") { changing = true } }
            Button("Copy Image") { Exporter.copy(sim, spec) }
            Button("Remove Plot") { sim.rec.plots.removeAll { $0.id == spec.id } }
        }
        .task {
            // Digits settle into place when a plot opens.
            for i in 1...16 { reveal = Float(i) / 16; try? await Task.sleep(for: .milliseconds(35)) }
        }
    }

    private var mapPlot: some View {
        let m = sim.frame?.maps[spec.name]
        return HStack(spacing: 8) {
            axis(spec.yLabel, m?.y1, m?.y0, vertical: true)
            VStack(spacing: 4) {
                GlyphImage(map: m, kind: sim.kind, small: !maximized, reveal: still ? 1 : reveal)
                    .overlay { GeometryReader { g in marks(in: CGRect(origin: .zero, size: g.size)) } }
                axis(spec.xLabel, m?.x0, m?.x1, vertical: false)
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("\(spec.name) map")
    }

    @ViewBuilder private func axis(_ name: String, _ a: Double?, _ b: Double?, vertical: Bool) -> some View {
        let first = Text(a.map { Deck.format(($0 * 100).rounded() / 100) } ?? ""), last = Text(b.map { Deck.format(($0 * 100).rounded() / 100) } ?? "")
        let label = Text(name).font(.custom("KaTeX_Math-Italic", size: 13))
        Group {
            if vertical { VStack(alignment: .trailing) { first; Spacer(); label; Spacer(); last }.frame(width: 34, alignment: .trailing).padding(.bottom, 18) }
            else { HStack { first; Spacer(); label; Spacer(); last } }
        }
        .font(Theme.label).foregroundStyle(Theme.dim).monospacedDigit()
    }

    @ViewBuilder private var linePlot: some View {
        let all = sim.series(spec, whole: sim.wholeBox)
        if !all.contains(where: { $0.line.points.count > 1 }) {
            Text(all.lazy.compactMap(\.line.problem).first ?? "Run the simulation to plot \(lowerName).").foregroundStyle(Theme.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            LineChart(series: all, spec: spec, time: spec.form == .history && sim.scrub != nil ? sim.frame?.time : nil)
                .chartOverlay { proxy in GeometryReader { g in if let f = proxy.plotFrame { marks(in: g[f]) } } }
        }
    }

    private func marks(in r: CGRect) -> some View { MarkLayer(sim: sim, plot: spec.id + (canZoom && sim.wholeBox ? " whole" : ""), area: r, tools: tools) }
}

struct LineChart: View {
    var series: [Series]
    var spec: PlotSpec
    var time: Double?

    /// Wide enough for every line that has something to show.
    private func range(_ of: (Line) -> ClosedRange<Double>) -> ClosedRange<Double> {
        let r = series.filter { !$0.line.points.isEmpty }.map { of($0.line) }
        guard let lo = r.map(\.lowerBound).min(), let hi = r.map(\.upperBound).max() else { return 0...1 }
        return lo...hi
    }

    var body: some View {
        Chart {
            ForEach(series) { s in
                ForEach(s.line.points) { p in
                    LineMark(x: .value(spec.xLabel, p.x), y: .value(spec.yLabel, p.y), series: .value("part", "\(s.id) \(p.part)"))
                        .lineStyle(.init(lineWidth: 1.5)).foregroundStyle(s.color)
                }
            }
            if let time { RuleMark(x: .value("t", time)).foregroundStyle(Theme.dim).lineStyle(.init(lineWidth: 1)) }
        }
        .chartXScale(domain: range(\.x))
        .chartYScale(domain: range(\.y), type: spec.log ? .log : .linear)
        .chartPlotStyle { $0.clipped() }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { AxisGridLine().foregroundStyle(.white.opacity(0.07)); AxisValueLabel().font(Theme.label).foregroundStyle(Theme.dim) } }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
            AxisGridLine().foregroundStyle(.white.opacity(0.07))
            AxisValueLabel { Text(v.as(Double.self).map(Readouts.number) ?? "").font(Theme.label).foregroundStyle(Theme.dim) }
        } }
        .chartXAxisLabel(position: .bottom, alignment: .center) { Text(spec.xLabel).font(.custom("KaTeX_Math-Italic", size: 13)).foregroundStyle(Theme.dim) }
    }
}

// MARK: Input deck

struct DeckPane: View {
    @Bindable var sim: Simulation
    @Binding var focus: Workspace.Focus
    @AppStorage("rawDeck") private var raw = false
    @State private var text = ""
    @State private var problem: DeckError?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PaneHeader(title: "Input deck") {
                Segments(items: [(false, "Simple"), (true, "Raw")], selection: $raw)
                IconButton(name: focus == .deck ? "Show plots" : "Maximize input deck", symbol: focus == .deck ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    focus = focus == .deck ? .both : .deck
                }
            }
            Group { if raw { rawEditor } else { simple } }.disabled(sim.locked)
                .help(sim.locked ? "The deck can be changed again when the job is over" : "")
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .panel()
        .onAppear { text = sim.rec.input.text }
        .onChange(of: sim.status) { if sim.status == .done, problem == nil, (try? sim.rec.input.replacing(text))?.signature != sim.rec.input.signature { text = sim.rec.input.text } }
        .onChange(of: raw) { text = sim.rec.input.text; problem = nil; sim.unreadable = false }
    }

    private var rawEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $text).font(Theme.deck).scrollContentBackground(.hidden).scrollIndicators(.never)
                .padding(10).background(.black, in: .rect(cornerRadius: 14, style: .continuous))
                .onChange(of: text) {
                    do { sim.setInput(try sim.rec.input.replacing(text)); problem = nil } catch { problem = error as? DeckError }
                    sim.unreadable = problem != nil
                }
            warning ?? Text(" ")
        }
    }

    /// Mistakes in the text first, then what OSIRIS says about the settings.
    private var warning: Text? {
        (problem.map { "Line \($0.line): \($0.message)" } ?? (sim.status == .draft ? sim.deckProblem : nil)).map { Text($0).foregroundStyle(.red) }
    }

    private var simple: some View {
        let params = sim.rec.input.params
        let blocks = params.reduce(into: [String]()) { if !$0.contains($1.block) { $0.append($1.block) } }
        return VStack(alignment: .leading, spacing: 0) {
            if let title = sim.rec.input.title { ProblemMenu(title: title, sim: sim).padding(.bottom, 16) }
            if params.isEmpty { Text("No settings to show here. Use Raw to edit this deck.").foregroundStyle(Theme.dim) }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(blocks, id: \.self) { b in
                        if b != blocks.first { Rectangle().fill(.white.opacity(0.09)).frame(height: 1).padding(.horizontal, -16) }
                        VStack(alignment: .leading, spacing: 10) {
                            Text(b.prefix(1).uppercased() + b.dropFirst()).fontWeight(.semibold)
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(params.filter { $0.block == b }) { p in
                                    NumberField(param: p, value: sim.rec.input[p.key], color: sim.kind.color) { sim.setInput(sim.rec.input.setting(p.key, $0)) }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            if let warning { warning.fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
        }
    }
}

struct ProblemMenu: View {
    var title: String
    var sim: Simulation
    @State private var hover = false
    var body: some View {
        Menu {
            ForEach(sim.rec.input.templates, id: \.title) { t in
                Toggle(t.title ?? "", isOn: Binding(get: { t.title == title }, set: { if $0 { sim.setInput(t) } }))
            }
        } label: {
            HStack { Text(title); Spacer(); Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim) }
                .modifier(FieldBox(hover: hover, color: sim.kind.color)).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).onHover { hover = $0 }
        .accessibilityLabel("Problem").accessibilityValue(title)
    }
}

// MARK: Export

@MainActor enum Exporter {
    /// Writes a folder with the deck, the time history as CSV, and each plot shown as a PNG.
    static func save(_ sim: Simulation) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = sim.rec.title
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try write(sim, to: url) } catch { NSAlert(error: error).runModal() }
    }

    static func write(_ sim: Simulation, to url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try sim.rec.input.text.write(to: url.appending(path: sim.rec.input.code == nil ? "input.deck" : "os-stdin"), atomically: true, encoding: .utf8)
        let keys = sim.rec.history.keys.sorted()
        var csv = (["t"] + keys).joined(separator: ",") + "\n"
        for (i, t) in sim.rec.times.enumerated() {
            csv += ([t] + keys.map { sim.rec.history[$0]![i] }).map { String(format: "%.9g", $0) }.joined(separator: ",") + "\n"
        }
        try csv.write(to: url.appending(path: "history.csv"), atomically: true, encoding: .utf8)
        for spec in sim.rec.plots {
            guard let png = picture(sim, spec) else { continue }
            try png.write(to: url.appending(path: "\(spec.name).png"))
        }
    }

    static func copy(_ sim: Simulation, _ spec: PlotSpec) {
        guard let png = picture(sim, spec) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
    }

    /// The plot as it looks on screen, with its axes and drawings.
    static func picture(_ sim: Simulation, _ spec: PlotSpec) -> Data? {
        let r = ImageRenderer(content: PlotCard(sim: sim, spec: spec, focus: .constant(.plot(spec.id)), still: true)
            .frame(width: 960, height: 600).font(Theme.body).foregroundStyle(Theme.ink).environment(\.colorScheme, .dark))
        r.scale = 2
        return r.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}
