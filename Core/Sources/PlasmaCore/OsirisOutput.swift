import Foundation

/// What a run sends to the app while it is going.
public struct RunBatch: Sendable {
    public var frames: [Frame] = [], times: [Double] = [], history: [String: [Double]] = [:]
    public var plots: [PlotSpec] = []
    public var progress = 0.0
    public var failure: String?
    /// The failure is about this Mac, not the deck, so the same deck can still run elsewhere.
    public var localFailure = false
    public init() {}
}

/// Turns the files in an OSIRIS run folder into frames, picking up new ones each time it is asked.
final class OsirisOutput {
    let folder: URL, stepsPerDump: Int, stride: Int
    /// Folder names of the species with negative charge.
    private let electrons: Set<String>
    /// Folder names of all species, in the order of the deck.
    private let species: [String]
    /// Folder names of the species with the mass of a proton.
    private let protons: Set<String>
    private var nextDump = 0
    private var rows = 0
    private var energies: [Int: [String: Double]] = [:]
    private var last = Frame(time: 0, maps: [:], profiles: [:], scalars: [:])
    private(set) var plots: [PlotSpec] = []

    init(folder: URL, deck: OsirisDeck) {
        self.folder = folder; electrons = deck.electrons; species = deck.species.map(\.name); protons = Set(deck.species.filter { abs($0.rqm - 1836) < 2 }.map(\.name)); stepsPerDump = deck.stepsPerDump
        // Long runs can write thousands of dumps. About 240 are enough to play back.
        stride = max(1, Int(min(1e6, deck.dumps / 240).rounded(.up)))
    }

    /// Reads dumps from steps before `step`. Files from the current step may still be open.
    func read(before step: Int) -> RunBatch {
        var out = RunBatch()
        readEnergies(into: &out)
        var files: [Int: [URL]] = [:]
        let all = FileManager.default.enumerator(at: folder.appending(path: "MS"), includingPropertiesForKeys: nil)
        while let u = all?.nextObject() as? URL {
            guard u.pathExtension == "zdf", let n = Int(u.deletingPathExtension().lastPathComponent.split(separator: "-").last ?? ""),
                  n >= nextDump, n % stride == 0, step == .max || n * stepsPerDump < step else { continue }
            files[n, default: []].append(u)
        }
        for n in files.keys.sorted() {
            if let f = frame(n, files[n]!.sorted { $0.path < $1.path }) { out.frames.append(f) }
            nextDump = n + 1
        }
        out.plots = plots
        return out
    }

    private func readEnergies(into out: inout RunBatch) {
        let dir = folder.appending(path: "HIST")
        func table(_ name: String) -> [[Double]] {
            guard let t = try? String(contentsOf: dir.appending(path: name), encoding: .utf8) else { return [] }
            // The last line may be half written, so only lines that end in a newline count.
            return t.components(separatedBy: "\n").dropLast().map { $0.split(separator: " ").compactMap { Double($0) } }.filter { $0.count >= 4 }
        }
        let field = table("fld_ene")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix("par") && $0.hasSuffix("_ene") }.sorted()
        let tables = files.map(table)
        // par02_ene belongs to the second species in the deck.
        let names = files.map { f in Int(f.dropFirst(3).prefix { $0.isNumber }).flatMap { species.indices.contains($0 - 1) ? species[$0 - 1] : nil } }
        let n = ([field].filter { !$0.isEmpty } + tables).map(\.count).min() ?? 0
        guard n > rows else { return }
        for i in rows..<n {
            let ref = field.isEmpty ? tables[0][i] : field[i]
            // Different output rates cannot be lined up row by row.
            guard tables.allSatisfy({ $0[i][0] == ref[0] }) else { break }
            var s: [String: Double] = [:]
            if !field.isEmpty { s["Field energy"] = field[i].dropFirst(2).reduce(0, +) }
            if !tables.isEmpty { s["Kinetic energy"] = tables.reduce(0) { $0 + $1[i][3] } }
            if tables.count > 1 { for (t, name) in zip(tables, names) { if let name { s["Kinetic energy, \(name.replacingOccurrences(of: "_", with: " "))"] = t[i][3] } } }
            if let f = s["Field energy"], let k = s["Kinetic energy"] { s["Total energy"] = f + k }
            energies[Int(ref[0])] = s
            out.times.append(ref[1])
            for (k, v) in s { out.history[k, default: []].append(v) }
            for k in ["Field energy", "Kinetic energy", "Total energy"] + s.keys.filter({ $0.hasPrefix("Kinetic energy, ") }).sorted() where s[k] != nil {
                note(PlotSpec(name: k, form: .history, xLabel: "t", yLabel: "energy", log: k == "Field energy"))
            }
        }
        rows = n
    }

    private func note(_ p: PlotSpec) {
        guard !plots.contains(where: { $0.id == p.id }) else { return }
        if p.name == "Electron density" { plots.insert(p, at: 0) } else { plots.append(p) }
    }

    private func frame(_ n: Int, _ files: [URL]) -> Frame? {
        var found: [(quantity: String, species: String, grid: ZDFGrid)] = []
        var energy: [Double]?
        for u in files {
            let folders = u.deletingLastPathComponent().pathComponents
            if folders.suffix(2).first == "RAW" {
                // MS/RAW/<species>. The energy of each particle, in units of its mass.
                if let s = folders.last, protons.contains(s), let d = try? Data(contentsOf: u), let e = try? ZDFGrid.particles(d, "ene") { energy = (energy ?? []) + e }
                continue
            }
            guard let g = try? ZDFGrid(u), g.nx.count <= 2 else { continue }
            let path = u.deletingLastPathComponent().pathComponents
            guard let ms = path.lastIndex(of: "MS"), path.count > ms + 2 else { continue }
            let part = Array(path[(ms + 2)...])
            // MS/FLD/e1, MS/DENSITY/<species>/charge, MS/PHA/p1x1/<species>
            let phase = path[ms + 1].hasPrefix("PHA")
            if part.count == 1 { found.append((Self.title(part[0], phase: phase), "", g)) }
            else if phase { found.append((Self.title(part[0], phase: true), part[1], g)) }
            else { found.append((Self.title(part[1], phase: false), part[0], g)) }
        }
        guard let time = found.first?.grid.time else { return nil }
        // Diagnostics can have their own rates. One that is not due keeps its latest picture.
        var f = last
        f.time = time
        f.scalars = energies[n * stepsPerDump] ?? [:]
        if let s = energy.flatMap(ProtonSpectrum.init) {
            f.scalars[ProtonSpectrum.cutoffName] = s.cutoff
            f.profiles[ProtonSpectrum.name] = s.profile
            note(PlotSpec(name: ProtonSpectrum.name, form: .profile, xLabel: "MeV", yLabel: "protons", log: true))
            note(PlotSpec(name: ProtonSpectrum.cutoffName, form: .history, xLabel: "t", yLabel: "MeV"))
        }
        var quantities: [String] = []
        for p in found where !quantities.contains(p.quantity) { quantities.append(p.quantity) }
        for q in quantities {
            let parts = found.filter { $0.quantity == q }, g = parts[0].grid
            func total(_ some: [(quantity: String, species: String, grid: ZDFGrid)]) -> ZDFGrid? {
                guard var sum = some.first?.grid, some.allSatisfy({ $0.grid.nx == g.nx && $0.grid.axes == g.axes }) else { return nil }
                for p in some.dropFirst() { for i in sum.values.indices { sum.values[i] += p.grid.values[i] } }
                return sum
            }
            let negative = parts.filter { electrons.contains($0.species) }
            // Number density of the electrons, in units of the reference density.
            if q == "Charge density", var n = total(negative) { n.values = n.values.map { -$0 }; put(n, "Electron density", &f) }
            if parts.count > 1 {
                // Electrons and ions would cancel in phase space. Velocities and temperatures do not add up at all.
                if q.hasPrefix("Phase space") { if let s = total(negative.isEmpty ? parts : negative) { put(s, q, &f) } }
                else if !["Drift", "Thermal", "T1", "T2", "T3"].contains(where: q.hasPrefix), let s = total(parts) { put(s, q, &f) }
            }
            for p in parts { put(p.grid, parts.count > 1 ? "\(q), \(p.species.replacingOccurrences(of: "_", with: " "))" : q, &f) }
        }
        last = f
        return f
    }

    private func put(_ g: ZDFGrid, _ name: String, _ f: inout Frame) {
        let a = g.axes[0]
        if g.nx.count == 1 {
            f.profiles[name] = Profile(x0: a.min, x1: a.max, y: g.values)
            note(PlotSpec(name: name, form: .profile, xLabel: Self.axis(a.name), yLabel: name == "Electron density" ? "n" : ""))
        } else {
            let phase = name.hasPrefix("Phase space")
            let (nx, ny, v) = Self.shrink(g.nx[0], g.nx[1], g.values)
            // Phase space is weighted by charge, so electrons count as negative.
            f.maps[name] = ByteMap(nx: nx, ny: ny, x: (a.min, a.max), y: (g.axes[1].min, g.axes[1].max), values: phase ? v.map(abs) : v, gamma: phase ? 0.45 : 1)
            note(PlotSpec(name: name, form: .map, xLabel: Self.axis(a.name), yLabel: Self.axis(g.axes[1].name)))
        }
    }

    /// Averages large maps down to about the size that is drawn.
    static func shrink(_ nx: Int, _ ny: Int, _ v: [Double]) -> (Int, Int, [Double]) {
        let a = max(1, nx / 256), b = max(1, ny / 128)
        if a == 1 && b == 1 { return (nx, ny, v) }
        let w = nx / a, h = ny / b
        var out = [Double](repeating: 0, count: w * h)
        for j in 0..<h * b { for i in 0..<w * a { out[j / b * w + i / a] += v[j * nx + i] / Double(a * b) } }
        return (w, h, out)
    }

    static func axis(_ n: String) -> String { n.hasSuffix("1") ? String(n.dropLast()) : n }

    static func title(_ id: String, phase: Bool) -> String {
        if phase { return id == "p1x1" ? "Phase space" : "Phase space \(id)" }
        let n = id.last.map(String.init) ?? "", up = id.uppercased()
        switch id {
        case "e1", "e2", "e3": return "Electric field \(up)"
        case "b1", "b2", "b3": return "Magnetic field \(up)"
        case "j1", "j2", "j3": return "Current \(up)"
        case "ufl1", "ufl2", "ufl3": return "Drift momentum p\(n)"
        case "uth1", "uth2", "uth3": return "Thermal momentum p\(n)"
        case "charge": return "Charge density"
        case "ene": return "Kinetic energy density"
        default: return id
        }
    }
}

/// How many proton macro-particles there are at each energy.
struct ProtonSpectrum {
    static let name = "Proton energy spectrum", cutoffName = "Proton cutoff energy"
    /// Proton rest energy in MeV.
    static let rest = 938.272
    /// Bins are 0.0005 of the rest energy wide, which is 0.47 MeV. The cutoff is the highest bin with at least 5 particles.
    static let width = 0.0005, least = 5.0
    var profile: Profile
    var cutoff: Double

    init?(_ energies: [Double]) {
        let good = energies.filter { $0.isFinite && $0 >= 0 }
        guard let top = good.max() else { return nil }
        var bins = [Double](repeating: 0, count: min(20_000, Int(min(1e6, top / Self.width)) + 1))
        for e in good { let i = Int(min(1e6, e / Self.width)); if i < bins.count { bins[i] += 1 } }
        cutoff = bins.lastIndex { $0 >= Self.least }.map { (Double($0) + 0.5) * Self.width * Self.rest } ?? 0
        profile = Profile(x0: 0, x1: Double(bins.count) * Self.width * Self.rest, y: bins)
    }
}
