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

extension Simulation {
    func line(_ spec: PlotSpec, whole: Bool = true) -> Line {
        let profile = spec.form == .profile, f = frame
        var xs: [Double] = [], ys: [Double] = [], out = Line()
        func values(_ n: String) -> [Double]? { profile ? f?.profiles[n]?.y : rec.history[n] }
        do {
            let formula = try spec.formula.map { try Formula($0) }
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
                xs = rec.times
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
        // One size for every tab, so the tabs stay under the pointer.
        .padding(16).frame(width: 400, height: 470, alignment: .top)
    }

    private func add(_ s: PlotSpec) {
        if !sim.rec.plots.contains(where: { $0.id == s.id }) { sim.rec.plots.append(s) }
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

/// Makes a plot from a formula, with the result drawn while typing.
struct PlotMaker: View {
    var sim: Simulation
    var back: () -> Void
    var add: (PlotSpec) -> Void
    @State private var name = ""
    @State private var form = PlotSpec.Form.profile
    @State private var formula = ""
    @State private var log = false
    @State private var cursor: TextSelection?

    private var spec: PlotSpec { .init(name: name.trimmingCharacters(in: .whitespaces), form: form, xLabel: form == .history ? "t" : "x", yLabel: "", log: log, formula: formula) }
    private var quantities: [String] { sim.plotChoices.filter { $0.form == form && (form == .history || $0.xLabel == "x") }.map(\.name) }

    var body: some View {
        let line = formula.isEmpty ? Line() : sim.line(spec, whole: false)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                IconButton(name: "Back", symbol: "chevron.left", action: back)
                Text("Make a plot").font(Theme.title)
                Spacer()
                Segments(items: [(.profile, "Across x"), (.history, "Over time")], selection: $form)
            }
            field("Name") { TextField("", text: $name) }
            field("Formula") { TextField("", text: $formula, selection: $cursor, axis: .vertical).lineLimit(1...4).font(Theme.deck).autocorrectionDisabled() }
                .help("Use + - * / ^ and " + Formula.functions.joined(separator: ", "))
            ScrollView {
                FlowRow(spacing: 6) {
                    ForEach(quantities, id: \.self) { q in
                        Button(q) { insert("[\(q)]") }.buttonStyle(.plain).font(Theme.label)
                            .padding(.horizontal, 9).frame(height: 24).background(.white.opacity(0.09), in: .capsule).help("Add \(q) to the formula")
                    }
                }
            }
            .scrollIndicators(.never).frame(maxHeight: 88).fixedSize(horizontal: false, vertical: true)
            LineChart(line: line, spec: spec, color: sim.kind.color, time: nil)
                .overlay { if line.points.count < 2 { Text(formula.isEmpty ? "" : line.problem ?? (form == .history ? "Run the simulation to see this plot." : "")).foregroundStyle(Theme.dim).multilineTextAlignment(.center).padding() } }
                .frame(height: 150).padding(10).background(.black, in: .rect(cornerRadius: 12, style: .continuous))
            HStack {
                Toggle("Log scale", isOn: $log).toggleStyle(.checkbox)
                Spacer()
                Button("Add plot") { add(spec) }.buttonStyle(PrimaryButton(color: sim.kind.color, large: false))
                    .disabled(!ready).opacity(ready ? 1 : 0.4)
            }
        }
    }

    private var ready: Bool { !spec.name.isEmpty && (try? Formula(formula)).map { $0.quantities.allSatisfy(quantities.contains) } == true }

    private func insert(_ s: String) {
        if case .selection(let r)? = cursor?.indices, r.lowerBound >= formula.startIndex, r.upperBound <= formula.endIndex { formula.replaceSubrange(r, with: s) } else { formula += s }
        cursor = nil
    }

    private func field(_ label: String, @ViewBuilder _ input: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Theme.dim).frame(width: 60, alignment: .leading)
            input().textFieldStyle(.plain).labelsHidden().accessibilityLabel(label)
                .padding(.horizontal, 10).padding(.vertical, 8).background(.white.opacity(0.09), in: .rect(cornerRadius: 7, style: .continuous))
        }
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
