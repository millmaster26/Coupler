import SwiftUI
import PlasmaCore

@MainActor @Observable final class IntroReel {
    @ObservationIgnored var pic: [ByteMap] = []
    @ObservationIgnored var hydro: [ByteMap] = []
    var ready = false

    /// Computes both simulations while they play. The background is solver output, not a video.
    func load() async {
        guard pic.isEmpty else { return }
        var a = Deck(.twoStream); a.values["t_end"] = 70
        var kh = Deck(.kelvinHelmholtz); kh.values["t_end"] = 3.2
        let b = kh
        let fluid = Task { for await f in Self.maps(b, "Density") { hydro += f } }
        for await f in Self.maps(a, "Phase space") { pic += f; if pic.count > 20 { ready = true } }
        await fluid.value
    }
    private static func maps(_ d: Deck, _ name: String) -> AsyncMapSequence<AsyncStream<RunBatch>, [ByteMap]> {
        Simulation.stream(d).map { $0.frames.compactMap { $0.maps[name] } }
    }

    static let picTime = 9.0, wipe = 2.0, hydroTime = 11.0
    static var cycle: Double { picTime + hydroTime + 2 * wipe }

    /// Position in each reel, and how far the fluid has replaced the particles.
    func state(_ t: Double) -> (p: Int, h: Int, mix: Float) {
        let t = t.truncatingRemainder(dividingBy: Self.cycle)
        let p = 20 + Int(min(1, t / (Self.picTime + Self.wipe)) * Double(max(0, pic.count - 21)))
        let h = Int(max(0, min(1, (t - Self.picTime) / (Self.hydroTime + Self.wipe))) * Double(max(0, hydro.count - 1)))
        let mix: Double = t < Self.picTime ? 0 : t < Self.picTime + Self.wipe ? (t - Self.picTime) / Self.wipe
            : t < Self.cycle - Self.wipe ? 1 : 1 - (t - Self.cycle + Self.wipe) / Self.wipe
        return (min(p, max(0, pic.count - 1)), h, Float(mix))
    }
}

struct IntroField: View {
    var reel: IntroReel
    var start: Date
    var dimmed: Bool

    var body: some View {
        TimelineView(.periodic(from: start, by: 1 / 24)) { ctx in
            GeometryReader { geo in
                let atlas = GlyphAtlas.shared
                let cols = Int(geo.size.width / atlas.points.width) + 1, rows = Int(geo.size.height / atlas.points.height) + 1
                let s = reel.state(ctx.date.timeIntervalSince(start))
                let pic = reel.pic.isEmpty ? nil : reel.pic[s.p], hydro = reel.hydro.isEmpty ? nil : reel.hydro[s.h]
                let level: Float = dimmed ? 0.4 : 1
                if let img = atlas.render(cols: cols, rows: rows, cell: { c, r in
                    let x = (Float(c) + 0.5) / Float(cols), y = 1 - (Float(r) + 0.5) / Float(rows)
                    let fluid = s.mix > 0 && s.mix * 1.05 > 0.65 * x + 0.35 * hash(c, r)
                    guard let m = fluid ? hydro : pic else { return (0, .pic) }
                    // Darkens towards the lower edge, where the text sits.
                    let fade = dimmed ? 1 : min(1, max(0, (y - 0.12) / 0.3))
                    let v = fluid ? 0.12 + 0.75 * m.sample(x, y) : m.sample(x, y)
                    return (v * fade * level, fluid ? .hydro : .pic)
                }) {
                    Image(decorative: img, scale: 2)
                }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

struct Onboarding: View {
    enum Step: Int { case welcome, codes, machines, setup }
    @Environment(Store.self) private var store
    @State private var step = Step.welcome
    @State private var reel = IntroReel()
    @State private var start = Date.now
    @State private var fluid = false
    @AppStorage("codes") private var codes = ""
    @AppStorage("machines") private var machines = "local"

    var body: some View {
        ZStack {
            Color.black
            if step != .setup, reel.ready { IntroField(reel: reel, start: start, dimmed: step != .welcome).transition(.opacity) }
            switch step {
            case .welcome: welcome.transition(.opacity)
            case .codes: CodesStep(selected: $codes, back: { go(.welcome) }, next: { go(.machines) }).transition(.blurReplace)
            case .machines: MachinesStep(selected: $machines, back: { go(.codes) }, next: { go(.setup) }).transition(.blurReplace)
            case .setup: SetupStep().transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .task { await reel.load() }
        .onChange(of: reel.ready) { start = .now }
        .task(id: start) {
            // Swaps the equation at the moment the particles give way to the fluid.
            while !Task.isCancelled {
                let t = Date.now.timeIntervalSince(start).truncatingRemainder(dividingBy: IntroReel.cycle)
                let now = t > IntroReel.picTime + 0.8 && t < IntroReel.cycle - 1.2
                if now != fluid { fluid = now }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    private func go(_ s: Step) { withAnimation(.smooth(duration: 0.45)) { step = s } }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            WriteOn(text: Theme.appName, size: 34)
            WriteOn(text: fluid ? "∂ρ/∂t + ∇ ⋅ (ρv) = 0" : "∂f/∂t + v ∂f/∂x − E ∂f/∂v = 0", size: 20,
                    color: fluid ? CodeKind.hydro.color : CodeKind.pic.color, math: true)
            Button("Choose codes") { go(.codes) }
                .buttonStyle(PrimaryButton())
                .keyboardShortcut(.defaultAction)
                .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(48)
    }
}

/// Shared frame for the question pages.
struct StepPanel<Content: View>: View {
    var title: String
    var action: String
    var back: () -> Void
    var next: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            WriteOn(text: title, size: 34)
            content
            HStack {
                Button("Back", action: back).buttonStyle(.glass)
                Spacer()
                Button(action, action: next).buttonStyle(PrimaryButton())
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.extraLarge)
        }
        .padding(36)
        .frame(width: 720)
        .glassEffect(.regular.tint(.black.opacity(0.55)), in: .rect(cornerRadius: 34, style: .continuous))
    }
}

struct ChoiceRow: View {
    var title: String
    var detail: String?
    var symbol: String?
    var on: Bool
    var color: Color = Theme.ink
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let symbol { Image(systemName: symbol).frame(width: 20).foregroundStyle(Theme.dim) }
                Text(title).font(Theme.title)
                Spacer()
                if let detail { Text(detail).foregroundStyle(Theme.dim).lineLimit(1) }
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20)).foregroundStyle(on ? color : Theme.dim)
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(.white.opacity(hover ? 0.10 : 0.05), in: .rect(cornerRadius: 13, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension String {
    var items: Set<String> { Set(split(separator: ",").map(String.init)) }
    mutating func toggle(_ s: String) { var i = items; if i.remove(s) == nil { i.insert(s) }; self = i.sorted().joined(separator: ",") }
}

struct CodesStep: View {
    @Binding var selected: String
    var back: () -> Void
    var next: () -> Void
    @State private var found: Set<String> = []

    var body: some View {
        StepPanel(title: "Which codes do you use?", action: "Choose computers", back: back, next: next) {
            HStack(alignment: .top, spacing: 24) {
                ForEach(CodeKind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(kind.name).foregroundStyle(kind.color).padding(.bottom, 2)
                        ForEach(Computer.codes.filter { $0.kind == kind.rawValue }) { c in
                            ChoiceRow(title: c.id, detail: found.contains(c.id) ? "On this Mac" : nil, on: selected.items.contains(c.id), color: kind.color) { selected.toggle(c.id) }
                        }
                    }
                }
            }
            Text("Codes that are not on this Mac are downloaded and compiled for you. The built-in solvers work right away. Coupler can run and plot OSIRIS so far, and only sets up the others.").foregroundStyle(Theme.dim)
        }
        .task {
            let hit = await Task.detached { Set(Computer.codes.filter { Computer.find($0.binaries) != nil }.map(\.id)) }.value
            found = hit
            if selected.isEmpty { selected = hit.sorted().joined(separator: ",") }
        }
    }
}

struct MachinesStep: View {
    @Binding var selected: String
    var back: () -> Void
    var next: () -> Void
    @State private var hosts: [Machine] = []

    var body: some View {
        StepPanel(title: "Where do you run them?", action: "Check this Mac", back: back, next: next) {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach([Computer.thisMac] + hosts + Computer.centres.filter { c in !hosts.contains { $0.id == c.id } }) { m in
                        ChoiceRow(title: m.name, detail: m.id == "local" ? m.detail + ". Best for 1D and small 2D" : m.detail,
                                  symbol: m.symbol, on: m.id == "local" || selected.items.contains(m.id)) {
                            if m.id != "local" { selected.toggle(m.id) }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: 330)
            .fixedSize(horizontal: false, vertical: true)
        }
        .task { hosts = Computer.sshHosts }
    }
}

struct SetupStep: View {
    struct Check: Identifiable { var id: String; var result: String?; var ok = true }
    @Environment(Store.self) private var store
    @State private var checks = ["Compilers", "Codes", "Particle solver", "Fluid solver", "Example simulations"].map { Check(id: $0) }
    @State private var progress = 0.0
    @State private var finished = false
    @AppStorage("codes") private var chosen = ""

    var body: some View {
        HStack(spacing: 56) {
            Spiral(progress: progress).frame(width: 520, height: 520)
            VStack(alignment: .leading, spacing: 18) {
                WriteOn(text: finished ? "Ready to run" : "Checking this Mac", size: 34).padding(.bottom, 8)
                ForEach(checks) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.id).font(Theme.title).foregroundStyle(c.result == nil ? Theme.dim : Theme.ink)
                        Text(c.result ?? " ").foregroundStyle(c.ok ? Theme.dim : .red)
                    }
                }
                ScrollView { InstallList(all: true) }.scrollIndicators(.never).frame(maxHeight: 210).fixedSize(horizontal: false, vertical: true)
                Button("Show simulations") { store.onboarded = true }
                    .buttonStyle(PrimaryButton())
                    .keyboardShortcut(.defaultAction)
                    .opacity(finished ? 1 : 0).disabled(!finished)
                    .padding(.top, 8)
            }
            .frame(width: 480, alignment: .leading)
        }
        .task { await work() }
    }

    private func finish(_ i: Int, _ text: String, ok: Bool = true) {
        withAnimation(.smooth) { checks[i].result = text; checks[i].ok = ok }
        withAnimation(.smooth(duration: 0.8)) { progress = Double(i + 1) / Double(checks.count) }
    }

    private func work() async {
        let tools = await Task.detached { ["gfortran", "mpirun", "h5cc", "cmake"].filter { Computer.find([$0]) != nil } }.value
        finish(0, tools.isEmpty ? "None found. The built-in solvers don't need them" : "Found " + tools.joined(separator: ", "))
        let codes = await Task.detached { Computer.codes.filter { Computer.find($0.binaries) != nil }.map(\.id) }.value
        store.installer.begin(chosen.items.sorted())
        finish(1, codes.isEmpty ? "Using the built-in solvers" : "Found " + codes.joined(separator: ", "))
        let landau = await Task.detached { SelfCheck.landauRate() }.value
        finish(2, String(format: "Landau damping rate %.3f, theory %.3f", landau, SelfCheck.landauTheory), ok: abs(landau - SelfCheck.landauTheory) < 0.012)
        let sod = await Task.detached { SelfCheck.shockDensity() }.value
        finish(3, String(format: "Shock tube density %.4f, exact %.4f", sod, SelfCheck.shockExact), ok: abs(sod - SelfCheck.shockExact) < 0.01)
        if store.sims.isEmpty {
            let runs = [store.create(.builtIn(Deck(.kelvinHelmholtz))), store.create(.builtIn(Deck(.twoStream)))]
            runs.forEach { $0.run() }
            while runs.contains(where: { $0.status == .running }) {
                withAnimation(.linear(duration: 0.1)) { progress = 0.8 + 0.2 * runs.map(\.progress).reduce(0, +) / 2 }
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
        }
        finish(4, "Two-stream and Kelvin-Helmholtz")
        withAnimation(.smooth) { finished = true }
    }
}

/// The loading spiral, drawn in digits. The lit length is the progress.
struct Spiral: View, Animatable {
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1 / 20)) { ctx in
            GeometryReader { geo in
                let a = GlyphAtlas.shared, cw = Float(a.points.width), ch = Float(a.points.height)
                let cols = Int(Float(geo.size.width) / cw), rows = Int(Float(geo.size.height) / ch)
                let turns: Float = 3.25, end = turns * 2 * .pi, b = Float(geo.size.width) / 2 / (end + 0.6), p = Float(progress)
                let tick = Int(ctx.date.timeIntervalSinceReferenceDate * 10)
                if let img = a.render(cols: cols, rows: rows, cell: { c, r in
                    let x = (Float(c) + 0.5 - Float(cols) / 2) * cw, y = (Float(r) + 0.5 - Float(rows) / 2) * ch
                    let rad = (x * x + y * y).squareRoot(), base = atan2(y, x)
                    let n = ((rad / b - base) / (2 * .pi)).rounded(), th = base + 2 * .pi * n
                    guard th > 0.4, th < end else { return (0, .pic) }
                    let d = abs(rad - b * th), width: Float = 5 + 9 * th / end
                    guard d < width else { return (0, .pic) }
                    let s = (th * th) / (end * end), lit = s < p
                    let core = 1 - d / width
                    let v = lit ? 0.45 + 0.5 * core - 0.25 * hash(c &+ tick, r) : 0.16 + 0.1 * core
                    return (v, .pic)
                }) { Image(decorative: img, scale: 2) }
            }
        }
        .accessibilityElement().accessibilityLabel("Setup progress").accessibilityValue("\(Int(progress * 100)) percent")
    }
}
