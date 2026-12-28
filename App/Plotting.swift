import SwiftUI
import PlasmaCore

/// The points of a line plot, ready to draw.
struct Line {
    struct Point: Identifiable { var id: Int; var x: Double; var y: Double; var part: Int }
    var points: [Point] = []
    var x: ClosedRange<Double> = 0...1
    var y: ClosedRange<Double> = 0...1
    /// Why there is nothing to draw.
    var problem: String?
}

/// One line of a plot with its colour and its name in the legend.
struct Series: Identifiable { var id: Int; var name: String; var color: Color; var line: Line }

extension Color {
    /// From #RRGGBB.
    init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xEDEBE6
        self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#EDEBE6" }
        func b(_ x: CGFloat) -> Int { Int((max(0, min(1, x)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.redComponent), b(c.greenComponent), b(c.blueComponent))
    }
}

extension PlotSpec {
    /// Says what the plot shows when its name alone does not.
    var meaning: String? {
        switch name {
        case "Electron density": "Electrons per volume, in units of the reference density n0 in the deck."
        case "Proton cutoff energy": "The highest 0.47 MeV wide bin that still holds at least 5 proton macro-particles."
        case "Proton energy spectrum": "How many proton macro-particles are in each 0.47 MeV wide bin."
        case "Field energy": "Energy in the electric and magnetic fields together."
        default: name.hasPrefix("Kinetic energy, ") ? "Kinetic energy of one species, added up over all its particles, in deck units." : nil
        }
    }
    /// The same plot with only one of its lines.
    func only(_ l: PlotLine) -> PlotSpec { .init(name: l.name, form: form, xLabel: xLabel, yLabel: yLabel, log: log, formula: l.formula) }
}

extension Simulation {
    /// The simulation a line takes its numbers from. Nil when it was deleted.
    func source(_ l: PlotLine) -> Simulation? { l.run == nil || l.run == id ? self : store?.sims.first { $0.id == l.run } }

    /// Every line of a plot. A plot without its own lines has one, in the colour of the code.
    func series(_ spec: PlotSpec, whole: Bool = true) -> [Series] {
        guard let lines = spec.lines, !lines.isEmpty else { return [Series(id: 0, name: spec.name, color: kind.color, line: line(spec, whole: whole))] }
        return lines.enumerated().map { i, l in
            guard let s = source(l) else { return Series(id: i, name: l.name, color: Color(hex: l.color), line: Line(problem: "The simulation for \(l.name) was deleted.")) }
            // Other runs are shown at the moment closest to the one on screen here.
            let t = frame?.time ?? 0
            let f = s === self ? frame : s.rec.frames.min { abs($0.time - t) < abs($1.time - t) }
            return Series(id: i, name: l.name, color: Color(hex: l.color), line: s.line(spec.only(l), whole: whole, at: f))
        }
    }

    func line(_ spec: PlotSpec, whole: Bool = true, at other: Frame? = nil) -> Line {
        let profile = spec.form == .profile, f = other ?? frame
        var xs: [Double] = [], ys: [Double] = [], out = Line()
        do {
            let formula = try spec.formula.map { try Formula($0) }
            let names = formula?.quantities ?? [spec.name]
            // Some numbers, such as the proton cutoff, are only known at the times of some frames.
            let sparse = profile || names.allSatisfy { rec.history[$0] != nil } ? [] : rec.frames.filter { f in names.allSatisfy { f.scalars[$0] != nil } }
            func values(_ n: String) -> [Double]? { profile ? f?.profiles[n]?.y : sparse.isEmpty ? rec.history[n] : sparse.map { $0.scalars[n] ?? .nan } }
            if profile {
                // A formula without a quantity, such as x ^ 2, borrows the axis of any profile along x.
                let lead = formula == nil ? spec.name : formula!.quantities.first ?? plotChoices.first { $0.form == .profile && $0.xLabel == "x" }?.name ?? ""
                guard let p = f?.profiles[lead] else {
                    if formula != nil, let f, !f.profiles.isEmpty { out.problem = "There is no \(lead) here." }
                    return out
                }
                xs = p.y.indices.map { p.x0 + (Double($0) + 0.5) / Double(p.y.count) * (p.x1 - p.x0) }
                out.x = p.x0 < p.x1 ? p.x0...p.x1 : 0...1
                if !whole, spec.xLabel == "x", let r = plasmaRange, r.lowerBound >= p.x0, r.upperBound <= p.x1 { out.x = r }
            } else {
                xs = sparse.isEmpty ? rec.times : sparse.map(\.time)
                out.x = 0...max(rec.input.endTime, 1e-6)
            }
            ys = try formula?.values(axis: xs, values) ?? values(spec.name) ?? []
        } catch { out.problem = ((error as? Formula.Problem)?.message ?? "The formula does not work") + "."; return out }

        // Points that cannot be drawn leave a gap in the line.
        let n = min(xs.count, ys.count)
        var kept: [Line.Point] = [], part = 0
        for i in 0..<n where out.x.contains(xs[i]) {
            if ys[i].isFinite, !spec.log || ys[i] > 0 { kept.append(.init(id: i, x: xs[i], y: ys[i], part: part)) } else if kept.last?.part == part { part += 1 }
        }
        guard !kept.isEmpty else { if n > 1, xs.count > 1 { out.problem = spec.log ? "Nothing here is above zero, so a log scale has nothing to show." : "This formula gives no numbers here." }; return out }
        // More points than pixels: the highest and lowest of each group look the same as all of them.
        if kept.count > 1200 {
            let k = kept.count / 500
            out.points = stride(from: 0, to: kept.count, by: k).flatMap { a -> [Line.Point] in
                let g = kept[a..<min(a + k, kept.count)], l = g.min { $0.y < $1.y }!, h = g.max { $0.y < $1.y }!
                return l.id == h.id ? [l] : l.id < h.id ? [l, h] : [h, l]
            }
        } else { out.points = kept }

        let lo = kept.lazy.map(\.y).min()!, hi = kept.lazy.map(\.y).max()!
        if spec.log { out.y = max(lo * 0.7, hi * 1e-12)...hi * 1.5 } else {
            // Conserved quantities would otherwise be drawn as magnified rounding noise.
            let pad = lo == 0 && hi == 0 ? 1 : max((hi - lo) * 0.08, abs(hi) * 0.005, 1e-9)
            out.y = (lo - pad)...(hi + pad)
        }
        return out
    }

    /// Where the plasma is, when it fills only a small part of the box. The same for every frame, so playback stays still.
    var plasmaRange: ClosedRange<Double>? {
        var a = Double.infinity, b = -Double.infinity, box = 0.0...1.0
        for f in [rec.frames.first, rec.frames.last] {
            guard let p = f?.profiles["Electron density"], p.y.count > 1, p.x1 > p.x0, let top = p.y.max(), top > 0,
                  let i = p.y.firstIndex(where: { $0 > top * 1e-3 }), let j = p.y.lastIndex(where: { $0 > top * 1e-3 }) else { continue }
            let d = (p.x1 - p.x0) / Double(p.y.count)
            box = p.x0...p.x1
            a = min(a, p.x0 + Double(i) * d); b = max(b, p.x0 + Double(j + 1) * d)
        }
        guard b > a, b - a < 0.4 * (box.upperBound - box.lowerBound) else { return nil }
        let m = (b - a) * 0.6
        return max(box.lowerBound, a - m)...min(box.upperBound, b + m)
    }

    /// The picture on a card. For a 1D run of an outside code that is its density, filled in with digits.
    func cardMap(_ f: Frame) -> ByteMap? {
        guard rec.input.code != nil, let p = f.profiles["Electron density"], p.y.count > 1, p.x1 > p.x0 else { return f.maps[mainMap] }
        let r = plasmaRange ?? p.x0...p.x1, w = 128, h = 64, n = Double(p.y.count)
        func cell(_ i: Int) -> Int { min(p.y.count - 1, max(0, Int((r.lowerBound + Double(i) / Double(w) * (r.upperBound - r.lowerBound) - p.x0) / (p.x1 - p.x0) * n))) }
        let tops = (0..<w).map { i in p.y[cell(i)...max(cell(i), cell(i + 1))].max() ?? 0 }
        // One scale for the whole run, so playback shows real changes. The first and last frames set it.
        let all = [rec.frames.first, rec.frames.last].compactMap { $0?.profiles["Electron density"]?.y.max() }.max() ?? 1
        guard all > 0 else { return nil }
        var v = [Double](repeating: 0, count: w * h)
        for i in 0..<w { let t = Int(min(1, tops[i] / all) * Double(h) * 0.8); for j in 0..<max(0, t) { v[j * w + i] = 0.25 + 0.75 * Double(j) / Double(h) } }
        v[0] = max(v[0], 0); v[w * h - 1] = 1
        return ByteMap(nx: w, ny: h, x: (0, 1), y: (0, 1), values: v)
    }

    /// An outside code only writes what its deck asks for.
    func writes(_ spec: PlotSpec) -> Bool {
        if let lines = spec.lines, !lines.isEmpty { return lines.contains { l in source(l)?.writes(spec.only(l)) ?? false } }
        guard let have = rec.available, !have.isEmpty else { return true }
        let need = spec.formula.map { (try? Formula($0))?.quantities ?? [] } ?? [spec.name]
        return need.allSatisfy { n in have.contains { $0.name == n && $0.form == spec.form } }
    }
}

// MARK: New plot

struct PlotChooser: View {
    enum Group: Hashable { case fundamental, community, yours }
    @Bindable var sim: Simulation
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var group = Group.fundamental
    @State private var search = ""
    @State private var making = false

    private var list: [PlotSpec] {
        switch group {
        case .fundamental: sim.plotChoices.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        case .community: PlotSpec.community(for: sim.plotChoices)
        case .yours: store.myPlots.filter { sim.writes($0) }
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            if making { PlotMaker(sim: sim, back: { making = false }, add: { store.myPlots.append($0); add($0) }) } else {
                Segments(items: [(.fundamental, "Fundamental"), (.community, "Community"), (.yours, "Yours")], selection: $group)
                if group == .fundamental, sim.plotChoices.count > 12 { TextField("Search plots", text: $search).textFieldStyle(.roundedBorder).controlSize(.large) }
                if sim.plotChoices.isEmpty && group != .yours { Text("Run the simulation to see which plots it has.").foregroundStyle(Theme.dim).padding(20) }
                else if group == .fundamental && list.isEmpty { Text("No plot matches \(search).").foregroundStyle(Theme.dim).padding(20) }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(list) { s in
                            let on = sim.rec.plots.contains { $0.id == s.id }
                            Tile(name: s.name, symbol: s.form == .map ? "circle.grid.3x3.fill" : s.form == .history ? "chart.line.uptrend.xyaxis" : "waveform.path", color: sim.kind.color, shown: on) { add(s) }
                                .help(on ? "Already shown" : s.formula ?? s.name)
                                .contextMenu { if group == .yours { Button("Delete Plot", role: .destructive) { store.myPlots.removeAll { $0.id == s.id } } } }
                        }
                        if group == .yours { Tile(name: "Make a plot", symbol: "plus", color: Theme.ink) { making = true }.disabled(sim.plotChoices.isEmpty) }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        // One size for every tab, so the tabs stay under the pointer. Making a plot needs more room.
        .padding(16).frame(width: 420, height: making ? 660 : 470, alignment: .top)
    }

    private func add(_ s: PlotSpec) {
        if !sim.rec.plots.contains(where: { $0.id == s.id }) { sim.rec.plots.append(s); if sim.rec.done { store.save(sim) } }
        dismiss()
    }

    private struct Tile: View {
        var name: String, symbol: String, color: Color
        var shown = false
        var action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                VStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(color).frame(height: 22)
                    Text(name).font(Theme.label).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                }
                .frame(maxWidth: .infinity).padding(.top, 14).padding(.bottom, 8).padding(.horizontal, 6)
                .background(.white.opacity(hover && !shown ? 0.12 : 0.06), in: .rect(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topTrailing) { if shown { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).padding(8) } }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(shown).opacity(shown ? 0.5 : 1).onHover { hover = $0 }
        }
    }
}

/// Makes a plot from formulas, with the result drawn while typing. Each line has its own colour and its own name in the legend.
struct PlotMaker: View {
    var sim: Simulation
    var changing: PlotSpec?
    var back: () -> Void
    var add: (PlotSpec) -> Void
    @Environment(Store.self) private var store
    @State private var name: String
    @State private var form: PlotSpec.Form
    @State private var lines: [PlotLine]
    @State private var log: Bool
    @State private var note: String
    @State private var active: UUID?

    init(sim: Simulation, changing old: PlotSpec? = nil, back: @escaping () -> Void, add: @escaping (PlotSpec) -> Void) {
        self.sim = sim; changing = old; self.back = back; self.add = add
        let first = PlotLine(name: old?.name ?? "", color: old == nil ? PlotLine.palette[0] : sim.kind.color.hex, formula: old.map { $0.formula ?? "[\($0.name)]" } ?? "")
        _name = State(initialValue: old?.name ?? "")
        _form = State(initialValue: old?.form ?? .profile)
        _lines = State(initialValue: old?.lines ?? [first])
        _log = State(initialValue: old?.log ?? false)
        _note = State(initialValue: old?.note ?? "")
    }

    private var spec: PlotSpec {
        let same = changing?.form == form
        var s = PlotSpec(name: name.trimmingCharacters(in: .whitespaces), form: form, xLabel: same ? changing!.xLabel : form == .history ? "t" : "x", yLabel: same ? changing!.yLabel : "", log: log)
        s.lines = lines
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        s.note = n.isEmpty ? nil : n
        return s
    }
    private func quantities(_ s: Simulation?) -> [String] { (s?.plotChoices ?? []).filter { $0.form == form && (form == .history || $0.xLabel == (changing?.xLabel ?? "x")) }.map(\.name) }
    private var current: Int { lines.firstIndex { $0.id == active } ?? 0 }
    /// Other finished runs that can be drawn next to this one.
    private var others: [Simulation] { store.sims.filter { $0.id != sim.id && !$0.rec.frames.isEmpty && $0.rec.input.code == sim.rec.input.code } }

    var body: some View {
        let drawn = sim.series(spec, whole: false), some = drawn.contains { $0.line.points.count > 1 }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                IconButton(name: "Back", symbol: "chevron.left", action: back)
                Text(changing == nil ? "Make a plot" : "Change plot").font(Theme.title)
                Spacer()
                if changing == nil { Segments(items: [(.profile, "Across x"), (.history, "Over time")], selection: $form) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    box("Name") { TextField("", text: $name) }
                    Text("Lines").foregroundStyle(Theme.dim)
                    ForEach($lines) { $l in row($l) }
                    HStack(spacing: 8) {
                        Button("Add line", systemImage: "plus") { append(name: "", formula: "", run: nil) }
                        Menu("Compare with a run", systemImage: "square.on.square") {
                            ForEach(others) { o in Button(o.rec.title) { compare(o) } }
                        }
                        .disabled(others.isEmpty || lines[current].formula.isEmpty).fixedSize()
                    }
                    .buttonStyle(.glass)
                    FlowRow(spacing: 6) {
                        ForEach(quantities(sim.source(lines[current])), id: \.self) { q in
                            Button(q) { lines[current].formula += "[\(q)]" }.buttonStyle(.plain).font(Theme.label)
                                .padding(.horizontal, 9).frame(height: 24).background(.white.opacity(0.09), in: .capsule).help("Add \(q) to the formula of the chosen line")
                        }
                    }
                    Text("What the colors mean").foregroundStyle(Theme.dim)
                    TextField("Each color is one delay between the two lasers", text: $note, axis: .vertical).lineLimit(2...4).textFieldStyle(.plain)
                        .padding(10).background(.white.opacity(0.09), in: .rect(cornerRadius: 7, style: .continuous)).accessibilityLabel("What the colors mean")
                }
            }
            .scrollIndicators(.never)
            LineChart(series: drawn, spec: spec, time: nil)
                .overlay { if !some { Text(drawn.lazy.compactMap(\.line.problem).first ?? (form == .history && lines.contains { !$0.formula.isEmpty } ? "Run the simulation to see this plot." : "")).foregroundStyle(Theme.dim).multilineTextAlignment(.center).padding() } }
                .frame(height: 150).padding(10).background(.black, in: .rect(cornerRadius: 12, style: .continuous))
            HStack {
                Toggle("Log scale", isOn: $log).toggleStyle(.checkbox)
                Spacer()
                Button(changing == nil ? "Add plot" : "Save changes") { add(spec) }.buttonStyle(PrimaryButton(color: sim.kind.color, large: false))
                    .disabled(!ready).opacity(ready ? 1 : 0.4)
            }
        }
    }

    private func row(_ l: Binding<PlotLine>) -> some View {
        let v = l.wrappedValue
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                ColorPicker("Color of \(v.name)", selection: Binding(get: { Color(hex: v.color) }, set: { l.wrappedValue.color = $0.hex }), supportsOpacity: false).labelsHidden()
                input { TextField("Name in the legend", text: l.name) }
                if v.run != nil { Text(sim.source(v)?.rec.title ?? "Deleted").font(Theme.label).foregroundStyle(Theme.dim).lineLimit(1).frame(maxWidth: 90) }
                Button("Remove line", systemImage: "minus.circle") { lines.removeAll { $0.id == v.id } }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Theme.dim)
                    .disabled(lines.count < 2).opacity(lines.count < 2 ? 0 : 1)
            }
            input { TextField("Formula", text: l.formula, axis: .vertical).lineLimit(1...4).font(Theme.deck).autocorrectionDisabled() }
                .help("Use + - * / ^ and " + Formula.functions.joined(separator: ", "))
        }
        .padding(8)
        .overlay { if lines.count > 1, lines[current].id == v.id { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.25)) } }
        .contentShape(.rect)
        .simultaneousGesture(TapGesture().onEnded { active = v.id })
    }

    private func append(name: String, formula: String, run: UUID?) {
        let color = PlotLine.palette.first { c in !lines.contains { $0.color == c } } ?? PlotLine.palette[lines.count % PlotLine.palette.count]
        let l = PlotLine(name: name, color: color, formula: formula, run: run)
        lines.append(l); active = l.id
    }

    /// The same quantity from another run, named after that run.
    private func compare(_ o: Simulation) {
        let formula = lines[current].formula
        if lines.count == 1, lines[0].run == nil, lines[0].name.isEmpty || lines[0].name == name { lines[0].name = sim.rec.title }
        append(name: o.rec.title, formula: formula, run: o.id)
    }

    private var ready: Bool {
        !spec.name.isEmpty && lines.allSatisfy { l in
            let have = quantities(sim.source(l))
            return (lines.count == 1 || !l.name.trimmingCharacters(in: .whitespaces).isEmpty) && (try? Formula(l.formula)).map { $0.quantities.allSatisfy(have.contains) } == true
        }
    }

    private func input(@ViewBuilder _ field: () -> some View) -> some View {
        field().textFieldStyle(.plain).padding(.horizontal, 10).padding(.vertical, 8).background(.white.opacity(0.09), in: .rect(cornerRadius: 7, style: .continuous))
    }
    private func box(_ label: String, @ViewBuilder _ field: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(label).foregroundStyle(Theme.dim); input(field).labelsHidden().accessibilityLabel(label) }
    }
}

/// The legend, and a sentence on what the colours and the numbers mean.
struct PlotKey: View {
    var spec: PlotSpec
    var map: ByteMap?
    var kind: CodeKind

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let lines = spec.lines, lines.count > 1 {
                FlowRow(spacing: 14) {
                    ForEach(lines) { l in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: l.color)).frame(width: 16, height: 3)
                            Text(l.name).font(Theme.label)
                        }
                    }
                }
            }
            if spec.form == .map, let map {
                HStack(spacing: 8) {
                    let phase = spec.name.hasPrefix("Phase space")
                    Text(phase ? "Few particles" : Readouts.number(map.lo))
                    LinearGradient(colors: kind.ramp.map { Color(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) }, startPoint: .leading, endPoint: .trailing)
                        .frame(width: 120, height: 6).clipShape(.capsule)
                    Text(phase ? "Many particles" : Readouts.number(map.hi))
                }
                .font(Theme.label).foregroundStyle(Theme.dim)
            }
            if let text = spec.note ?? spec.meaning { Text(text).font(Theme.label).foregroundStyle(Theme.dim).lineLimit(2).help(text) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lays small buttons out in rows, like words.
struct FlowRow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(proposal.width ?? 300, subviews) { _, _ in }
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = place(b.width, subviews) { v, p in v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
    private func place(_ width: CGFloat, _ views: Subviews, _ put: (LayoutSubview, CGPoint) -> Void) -> CGSize {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            put(v, CGPoint(x: x, y: y)); x += s.width + spacing; row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }
}
