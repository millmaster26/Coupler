import SwiftUI
import PlasmaCore

/// Something drawn on a plot. Positions are fractions of the plot area, so marks survive resizing.
struct Note: Codable, Identifiable, Hashable {
    enum Shape: String, Codable, CaseIterable { case arrow, line, box, oval, pen, text }
    var id = UUID()
    var plot: String
    var x: Double, y: Double
    var text: String
    // Nil in files saved when notes could only be typed.
    var shape: Shape?
    var points: [CGPoint]?
    var color: Int?

    static let colors: [(name: String, color: Color)] = [
        ("White", Theme.ink), ("Red", Color(red: 1, green: 0.27, blue: 0.23)), ("Yellow", Color(red: 1, green: 0.84, blue: 0.04)), ("Blue", Color(red: 0.25, green: 0.6, blue: 1)),
    ]
    var tint: Color { Self.colors[min(max(color ?? 0, 0), Self.colors.count - 1)].color }

    mutating func move(by d: CGSize) {
        x += d.width; y += d.height
        points = points?.map { CGPoint(x: $0.x + d.width, y: $0.y + d.height) }
    }

    /// The outline to stroke, or the filled shape for an arrow.
    func path(in r: CGRect) -> Path {
        let p = (points ?? []).map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) }
        guard let a = p.first, let b = p.last, p.count > 1 else { return Path() }
        let frame = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        switch shape {
        case .box: return Path(roundedRect: frame, cornerRadius: 3)
        case .oval: return Path(ellipseIn: frame)
        case .line: return Path { $0.move(to: a); $0.addLine(to: b) }
        case .pen:
            return Path { s in
                s.move(to: a)
                for i in 1..<p.count { s.addQuadCurve(to: CGPoint(x: (p[i - 1].x + p[i].x) / 2, y: (p[i - 1].y + p[i].y) / 2), control: p[i - 1]) }
                s.addLine(to: b)
            }
        case .arrow:
            // Thin at the tail and thick at the head.
            let len = max(hypot(b.x - a.x, b.y - a.y), 0.01), u = CGPoint(x: (b.x - a.x) / len, y: (b.y - a.y) / len)
            let head = min(20, len * 0.6), w = head * 0.2
            func at(_ along: CGFloat, _ side: CGFloat) -> CGPoint { CGPoint(x: a.x + u.x * along - u.y * side, y: a.y + u.y * along + u.x * side) }
            return Path { s in
                s.addLines([at(0, 0.6), at(len - head, w), at(len - head * 1.1, head * 0.48), at(len, 0), at(len - head * 1.1, -head * 0.48), at(len - head, -w), at(0, -0.6)])
                s.closeSubpath()
            }
        default: return Path()
        }
    }
    func draw(in r: CGRect, _ g: inout GraphicsContext) {
        let p = path(in: r)
        if shape == .arrow { g.fill(p, with: .color(tint)) }
        else { g.stroke(p, with: .color(tint), style: .init(lineWidth: 2.5, lineCap: .round, lineJoin: .round)) }
    }
}

/// The drawing tools of one plot.
@MainActor @Observable final class MarkTools {
    /// Nil is the pointer, for choosing and moving marks.
    var shape: Note.Shape? = .arrow
    var color = 1
    var active = false
    var selected: UUID?
    var editing: UUID?
}

struct MarkBar: View {
    @Bindable var tools: MarkTools
    var sim: Simulation
    @Environment(\.undoManager) private var undo

    private static let symbols: [(Note.Shape?, String, String)] = [
        (nil, "cursorarrow", "Move"), (.arrow, "arrow.up.right", "Arrow"), (.line, "line.diagonal", "Line"), (.box, "rectangle", "Rectangle"),
        (.oval, "oval", "Ellipse"), (.pen, "scribble", "Draw"), (.text, "textformat", "Text"),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.symbols, id: \.1) { shape, symbol, name in
                let on = tools.shape == shape
                Button { tools.shape = shape; tools.editing = nil; if shape != nil { tools.selected = nil } } label: {
                    Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? .black : Theme.ink)
                        .frame(width: 28, height: 26).background(on ? Theme.ink : .clear, in: .rect(cornerRadius: 6, style: .continuous)).contentShape(.rect)
                }
                .buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer().frame(width: 10)
            ForEach(Note.colors.indices, id: \.self) { i in
                Button { pick(i) } label: {
                    Circle().fill(Note.colors[i].color).frame(width: 14, height: 14)
                        .padding(3).overlay { if tools.color == i { Circle().strokeBorder(Theme.ink, lineWidth: 1.5) } }
                        .frame(width: 22, height: 26).contentShape(.rect)
                }
                .buttonStyle(.plain).help(Note.colors[i].name).accessibilityLabel(Note.colors[i].name).accessibilityAddTraits(tools.color == i ? .isSelected : [])
            }
        }
        .padding(2).background(Theme.raised, in: .rect(cornerRadius: 8, style: .continuous))
    }

    private func pick(_ i: Int) {
        tools.color = i
        guard let id = tools.selected else { return }
        sim.setNotes(sim.rec.notes.map { var n = $0; if n.id == id { n.color = i }; return n }, undo: undo)
    }
}

struct MarkLayer: View {
    var sim: Simulation
    var plot: String
    var area: CGRect
    var tools: MarkTools
    @State private var draft: Note?
    @State private var before: [Note]?
    @FocusState private var focused: Bool
    @Environment(\.undoManager) private var undo

    private var marks: [Note] { sim.rec.notes.filter { $0.plot == plot } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { g, _ in
                for n in marks + (draft.map { [$0] } ?? []) {
                    if tools.active, n.id == tools.selected { g.stroke(n.path(in: area), with: .color(Theme.ink.opacity(0.35)), style: .init(lineWidth: 8, lineCap: .round, lineJoin: .round)) }
                    n.draw(in: area, &g)
                }
            }
            .allowsHitTesting(false)
            if tools.active {
                Color.white.opacity(0.001).frame(width: area.width, height: area.height).offset(x: area.minX, y: area.minY)
                    .pointerStyle(tools.shape == nil ? .default : tools.shape == .text ? .horizontalText : .rectSelection)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("marks")).onChanged(drag).onEnded(drop))
                    .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
                    .onDeleteCommand(perform: remove)
                    .onExitCommand { tools.active = false }
                    .onAppear { focused = true }
            }
            ForEach(marks.filter { $0.shape == nil || $0.shape == .text }) { n in
                TextMark(note: n, tools: tools, sim: sim, area: area).offset(x: area.minX + n.x * area.width, y: area.minY + n.y * area.height - 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named("marks"))
    }

    private func unit(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, (p.x - area.minX) / area.width)), y: min(1, max(0, (p.y - area.minY) / area.height)))
    }

    private func drag(_ d: DragGesture.Value) {
        focused = true
        if tools.editing != nil { tools.editing = nil }
        switch tools.shape {
        case nil:
            if before == nil {
                before = sim.rec.notes
                tools.selected = marks.last { $0.path(in: area).strokedPath(.init(lineWidth: 14)).contains(d.startLocation) || $0.path(in: area).contains(d.startLocation) && $0.shape == .arrow }?.id
            }
            guard let id = tools.selected, let old = before else { return }
            let by = CGSize(width: d.translation.width / area.width, height: d.translation.height / area.height)
            sim.rec.notes = old.map { var n = $0; if n.id == id { n.move(by: by) }; return n }
        case .text: break
        case let shape?:
            let a = unit(d.startLocation), b = unit(d.location)
            if draft == nil { draft = Note(plot: plot, x: a.x, y: a.y, text: "", shape: shape, points: [a], color: tools.color) }
            if shape == .pen {
                if let last = draft?.points?.last, hypot((last.x - b.x) * area.width, (last.y - b.y) * area.height) > 2 { draft?.points?.append(b) }
            } else { draft?.points = [a, b] }
        }
    }

    private func drop(_ d: DragGesture.Value) {
        if let old = before {
            let new = sim.rec.notes
            before = nil
            if new != old { sim.rec.notes = old; sim.setNotes(new, undo: undo) }
        } else if tools.shape == .text {
            let p = unit(d.location), n = Note(plot: plot, x: p.x, y: p.y, text: "", shape: .text, color: tools.color)
            // Saved, and undoable, once something is typed.
            sim.rec.notes.append(n); tools.editing = n.id
        } else if let n = draft {
            draft = nil
            // A click without a drag draws nothing.
            if hypot(d.translation.width, d.translation.height) > 4 || (n.points?.count ?? 0) > 3 { sim.setNotes(sim.rec.notes + [n], undo: undo) }
        }
    }

    private func remove() {
        guard let id = tools.selected else { return }
        tools.selected = nil
        sim.setNotes(sim.rec.notes.filter { $0.id != id }, undo: undo)
    }
}

struct TextMark: View {
    var note: Note
    var tools: MarkTools
    var sim: Simulation
    var area: CGRect
    @State private var typed = ""
    @State private var before: [Note]?
    @FocusState private var focused: Bool
    @Environment(\.undoManager) private var undo

    var body: some View {
        Group {
            if tools.editing == note.id {
                TextField("Text", text: $typed).textFieldStyle(.plain).frame(width: 170).focused($focused)
                    .onAppear { typed = note.text }
                    .task { try? await Task.sleep(for: .milliseconds(40)); focused = true }
                    .onSubmit { tools.editing = nil }.onExitCommand { tools.editing = nil }
                    .onDisappear(perform: commit)
            } else {
                Text(note.text)
                    .overlay { if tools.active, tools.selected == note.id { RoundedRectangle(cornerRadius: 4).stroke(Theme.ink.opacity(0.5)).padding(-4) } }
                    .gesture(TapGesture(count: 2).onEnded { tools.active = true; tools.editing = note.id })
                    .simultaneousGesture(TapGesture().onEnded { if tools.active { tools.shape = nil; tools.selected = note.id } })
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("marks")).onChanged { d in
                        guard tools.active else { return }
                        if before == nil { before = sim.rec.notes }
                        sim.rec.notes = before!.map { var n = $0; if n.id == note.id { n.move(by: CGSize(width: d.translation.width / area.width, height: d.translation.height / area.height)) }; return n }
                    }.onEnded { _ in
                        guard let old = before else { return }
                        let new = sim.rec.notes
                        before = nil; sim.rec.notes = old; sim.setNotes(new, undo: undo)
                    })
                    .contextMenu { Button("Delete Text") { sim.setNotes(sim.rec.notes.filter { $0.id != note.id }, undo: undo) } }
            }
        }
        .font(.system(size: 13, weight: .semibold)).foregroundStyle(note.tint)
        .padding(.horizontal, 6).padding(.vertical, 4).background(.black.opacity(0.7), in: .rect(cornerRadius: 5, style: .continuous))
        .fixedSize()
    }

    private func commit() {
        let text = typed.trimmingCharacters(in: .whitespaces)
        guard text != note.text || text.isEmpty else { return }
        var old = sim.rec.notes
        let new = text.isEmpty ? old.filter { $0.id != note.id } : old.map { var n = $0; if n.id == note.id { n.text = text }; return n }
        if note.text.isEmpty { old.removeAll { $0.id == note.id }; if text.isEmpty { sim.rec.notes = old; return } }
        sim.rec.notes = old
        sim.setNotes(new, undo: undo)
    }
}
