import Foundation

/// A real OSIRIS input deck. The text is the only copy of the settings: the simple view
/// reads its values out of the text and writes single numbers back in place.
public struct OsirisDeck: Codable, Sendable, Equatable {
    public enum Template: String, Codable, Sendable, CaseIterable {
        case waterJet, twoStream, wakefield
        public var title: String {
            switch self { case .waterJet: "Water jet expansion"; case .twoStream: "Two-stream instability"; case .wakefield: "Laser wakefield" }
        }
        /// Every run opens on its density.
        public var plots: [PlotSpec] { [PlotSpec(name: "Electron density", form: .profile, xLabel: "x", yLabel: "n")] }
        var text: String { switch self { case .waterJet: OsirisDeck.waterJet; case .twoStream: OsirisDeck.twoStream; case .wakefield: OsirisDeck.wakefield } }
    }

    public var text: String
    /// Nil for a deck opened from a file.
    public var template: Template?

    public init(_ t: Template) { template = t; text = t.text }

    /// Checks only that the text can be read. OSIRIS itself checks the settings.
    public init(text: String, template: Template? = nil) throws {
        _ = try Self.scan(text)
        self.text = text; self.template = template
    }

    // MARK: Reading

    struct Value: Equatable { var text: String; var range: Range<Int> }
    struct Entry { var key: String; var index: String; var values: [Value]; var line: Int }
    struct Section { var name: String; var line: Int; var open: Int; var entries: [Entry] }

    /// Reads `name { key(index) = value, value, }` sections. Ranges are UTF-8 offsets.
    static func scan(_ text: String) throws -> [Section] {
        let s = Array(text.utf8)
        var i = 0, line = 1, out: [Section] = []
        func c(_ x: Character) -> UInt8 { x.asciiValue! }
        func isWord(_ b: UInt8) -> Bool { (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 }
        func skip() {
            while i < s.count {
                if s[i] == 10 { line += 1; i += 1 }
                else if s[i] == 32 || s[i] == 9 || s[i] == 13 { i += 1 }
                else if s[i] == c("!") { while i < s.count, s[i] != 10 { i += 1 } }
                else { return }
            }
        }
        func word() -> String { let a = i; while i < s.count, isWord(s[i]) { i += 1 }; return String(decoding: s[a..<i], as: UTF8.self) }
        func parens() -> String {
            guard i < s.count, s[i] == c("(") else { return "" }
            let a = i + 1
            while i < s.count, s[i] != c(")"), s[i] != 10 { i += 1 }
            let r = String(decoding: s[min(a, i)..<i], as: UTF8.self)
            if i < s.count, s[i] == c(")") { i += 1 }
            return r.filter { !$0.isWhitespace }
        }
        /// True when a new `key =` starts here, so the previous list of values has ended.
        func keyFollows() -> Bool {
            let keep = (i, line); defer { (i, line) = keep }
            guard !word().isEmpty else { return false }
            skip(); _ = parens(); skip()
            return i < s.count && s[i] == c("=")
        }
        skip()
        while i < s.count {
            let at = line, name = word()
            guard !name.isEmpty else { throw DeckError(line: line, message: "Expected a section name") }
            skip()
            guard i < s.count, s[i] == c("{") else { throw DeckError(line: at, message: "Expected { after \(name)") }
            i += 1
            var sec = Section(name: name.lowercased(), line: at, open: i, entries: [])
            while true {
                skip()
                while i < s.count, s[i] == c(",") { i += 1; skip() }
                guard i < s.count else { throw DeckError(line: at, message: "\(name) was not closed with }") }
                if s[i] == c("}") { i += 1; break }
                let l = line, key = word()
                guard !key.isEmpty else { throw DeckError(line: l, message: "Expected a setting in \(name)") }
                skip(); let index = parens(); skip()
                guard i < s.count, s[i] == c("=") else { throw DeckError(line: l, message: "Expected = after \(key)") }
                i += 1
                var e = Entry(key: key.lowercased(), index: index, values: [], line: l)
                while true {
                    skip()
                    guard i < s.count else { throw DeckError(line: at, message: "\(name) was not closed with }") }
                    if s[i] == c(",") { i += 1; continue }
                    if s[i] == c("}") || keyFollows() { break }
                    let a = i
                    if s[i] == c("\"") || s[i] == c("'") {
                        let q = s[i], started = line
                        i += 1
                        while i < s.count, s[i] != q, s[i] != 10 { i += 1 }
                        guard i < s.count, s[i] == q else { throw DeckError(line: started, message: "Missing closing quote") }
                        i += 1
                    } else {
                        while i < s.count, ![c(","), c("}"), c("!"), 32, 9, 10, 13].contains(s[i]) { i += 1 }
                    }
                    e.values.append(Value(text: String(decoding: s[a..<i], as: UTF8.self), range: a..<i))
                }
                guard !e.values.isEmpty else { throw DeckError(line: l, message: "\(key) has no value") }
                sec.entries.append(e)
            }
            out.append(sec)
            skip()
        }
        return out
    }

    private var sections: [Section] { (try? Self.scan(text)) ?? [] }

    /// Equal for decks that differ only in comments and spacing.
    public var signature: String {
        sections.map { s in s.name + "{" + s.entries.map { $0.key + "(" + $0.index + ")=" + $0.values.map(\.text).joined(separator: ",") }.joined(separator: ";") + "}" }.joined()
    }

    static func number(_ t: String) -> Double? { Double(t.lowercased().replacingOccurrences(of: "d", with: "e")) }

    private func numbers(_ section: String, _ key: String) -> [Double] {
        sections.first { $0.name == section }?.entries.first { $0.key == key }?.values.compactMap { Self.number($0.text) } ?? []
    }

    public var endTime: Double { numbers("time", "tmax").first ?? 0 }
    public var dimensions: Int { max(1, numbers("grid", "nx_p").count) }
    public var processes: Int { max(1, numbers("node_conf", "node_number").reduce(1) { $0 * Int(max(1, min(4096, $1))) }) }
    /// All species with their folder names and their mass over charge.
    var species: [(name: String, rqm: Double)] {
        sections.filter { $0.name == "species" }.enumerated().map { i, s in
            let q = s.entries.first { $0.key == "rqm" }?.values.first.flatMap { Self.number($0.text) } ?? 0
            let n = s.entries.first { $0.key == "name" }?.values.first?.text.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) ?? "species \(i + 1)"
            return (n.replacingOccurrences(of: " ", with: "_"), q)
        }
    }
    /// Folder names of the species with negative charge.
    var electrons: Set<String> {
        Set(sections.filter { $0.name == "species" }.enumerated().compactMap { i, s in
            guard let q = s.entries.first(where: { $0.key == "rqm" })?.values.first.flatMap({ Self.number($0.text) }), q < 0 else { return nil }
            let n = s.entries.first { $0.key == "name" }?.values.first?.text.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) ?? "species \(i + 1)"
            return n.replacingOccurrences(of: " ", with: "_")
        })
    }
    var stepsPerDump: Int { Int(max(1, min(1e9, numbers("time_step", "ndump").first ?? 1))) }
    var dumps: Double { endTime / max(1e-300, (numbers("time_step", "dt").first ?? 1) * Double(stepsPerDump)) }

    // MARK: Simple view

    private struct Known {
        var section: String, key: String, label: String, block: String
        var range: ClosedRange<Double>
        var integer = false, log = false
        var help: String
    }

    private static let known: [Known] = [
        .init(section: "grid", key: "nx_p", label: "Grid cells", block: "Grid", range: 32...65536, integer: true, log: true, help: "nx_p, cells in the box"),
        .init(section: "space", key: "xmax", label: "Box length", block: "Grid", range: 0.5...1000, log: true, help: "xmax, in c / plasma frequency"),
        .init(section: "time", key: "tmax", label: "End time", block: "Time", range: 0.1...10_000, log: true, help: "tmax, in 1 / plasma frequency"),
        .init(section: "time_step", key: "dt", label: "Time step", block: "Time", range: 0.0001...1, log: true, help: "dt, must stay below the cell size"),
        .init(section: "time_step", key: "ndump", label: "Steps per frame", block: "Time", range: 1...10_000, integer: true, log: true, help: "ndump, time steps between outputs"),
        .init(section: "species", key: "num_par_x", label: "Particles per cell", block: "", range: 1...4096, integer: true, log: true, help: "num_par_x"),
        .init(section: "profile", key: "density", label: "Density", block: "", range: 0.001...100, log: true, help: "density, relative to the reference density"),
        .init(section: "udist", key: "ufl", label: "Drift", block: "", range: -2...2, help: "ufl, momentum in units of m c"),
        .init(section: "udist", key: "uth", label: "Thermal", block: "", range: 0.0001...1, log: true, help: "uth, momentum in units of m c"),
        .init(section: "zpulse_wall", key: "a0", label: "Strength a0", block: "Laser", range: 0.001...20, log: true, help: "a0, above 1 is relativistic"),
        .init(section: "zpulse_wall", key: "tenv_duration", label: "Pulse length", block: "Laser", range: 1...10_000, log: true, help: "tenv_duration, in 1 / laser frequency"),
        .init(section: "zpulse", key: "a0", label: "Strength a0", block: "Laser", range: 0.01...20, log: true, help: "a0, above 1 is relativistic"),
        .init(section: "zpulse", key: "omega0", label: "Frequency", block: "Laser", range: 1...100, log: true, help: "omega0, in plasma frequencies"),
        .init(section: "zpulse", key: "lon_rise", label: "Rise length", block: "Laser", range: 0.1...100, log: true, help: "lon_rise, in c / plasma frequency"),
        .init(section: "zpulse", key: "lon_fall", label: "Fall length", block: "Laser", range: 0.1...100, log: true, help: "lon_fall, in c / plasma frequency"),
    ]

    private struct Slot { var param: Param; var value: Double; var targets: [Range<Int>] }

    private var slots: [Slot] {
        var out: [Slot] = [], species = "", nSpecies = 0, nLaser = 0
        for s in sections {
            if s.name == "species" {
                nSpecies += 1
                let n = s.entries.first { $0.key == "name" }?.values.first?.text.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) ?? ""
                species = n.isEmpty ? "Species \(nSpecies)" : n
                if out.contains(where: { $0.param.block == species }) { species += " \(nSpecies)" }
            }
            if s.name.hasPrefix("zpulse") { nLaser += 1 }
            for k in Self.known where k.section == s.name {
                guard let e = s.entries.first(where: { $0.key == k.key }) else { continue }
                let vals = e.values.compactMap { v in Self.number(v.text).map { ($0, v.range) } }
                guard vals.count == e.values.count, !vals.isEmpty else { continue }
                let block = k.block.isEmpty ? species : nLaser > 1 ? "\(k.block) \(nLaser)" : k.block
                func add(_ i: Int, _ label: String, _ targets: [Range<Int>]) {
                    let v = vals[i].0
                    var lo = k.range.lowerBound, hi = k.range.upperBound, log = k.log
                    // Keep whatever the deck already says on the dial.
                    if v > hi { hi = pow(10, ceil(log10(v))) }
                    if v < lo { if v > 0 { lo = pow(10, floor(log10(v))) } else if v == 0 { lo = 0; log = false } else { lo = -pow(10, ceil(log10(-v))) } }
                    out.append(Slot(param: Param(key: "\(block).\(k.key).\(i)", block: block, label: label, range: lo...hi, integer: k.integer, log: log, help: k.help, defaults: [:]), value: v, targets: targets))
                }
                if vals.count == 1 || (k.key == "uth" && vals.allSatisfy { $0.0 == vals[0].0 }) { add(0, k.label, vals.map(\.1)) }
                else { for i in vals.indices where i == 0 || vals[i].0 != 0 { add(i, "\(k.label) \(["x", "y", "z"][min(i, 2)])", [vals[i].1]) } }
            }
        }
        return out
    }

    public var params: [Param] {
        let all = slots.map(\.param)
        let blocks = all.reduce(into: [String]()) { if !$0.contains($1.block) { $0.append($1.block) } }
        // Time and grid first, whatever order the deck uses.
        let order = ["Grid", "Time"].filter(blocks.contains) + blocks.filter { $0 != "Grid" && $0 != "Time" }
        return order.flatMap { b in all.filter { $0.block == b } }
    }

    public subscript(_ key: String) -> Double { slots.first { $0.param.key == key }?.value ?? 0 }

    public func setting(_ key: String, _ value: Double) -> OsirisDeck {
        guard let slot = slots.first(where: { $0.param.key == key }) else { return self }
        var edits = slot.targets.map { ($0, Deck.format(value, integer: slot.param.integer)) }
        // The phase-space window follows the box when it covers exactly the box.
        if key.hasSuffix(".xmax.0") {
            for s in sections where s.name == "diag_species" {
                for v in s.entries.first(where: { $0.key == "ps_xmax" })?.values.prefix(1) ?? [] where Self.number(v.text) == slot.value {
                    edits.append((v.range, Deck.format(value)))
                }
            }
        }
        return replacing(edits)
    }

    private func replacing(_ edits: [(Range<Int>, String)]) -> OsirisDeck {
        var b = Array(text.utf8)
        for (r, t) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { b.replaceSubrange(r, with: Array(t.utf8)) }
        var d = self
        d.text = String(decoding: b, as: UTF8.self)
        return d
    }

    // MARK: Running

    /// The deck handed to OSIRIS: the same text, with output in ZDF so that it can be read back.
    func prepared(firstFrameOnly: Bool = false, processes: Int? = nil) -> String {
        var edits: [(Range<Int>, String)] = [], head = ""
        let all = sections
        if let sim = all.first(where: { $0.name == "simulation" }) {
            if let v = sim.entries.first(where: { $0.key == "file_format" })?.values.first { edits.append((v.range, "\"zdf\"")) }
            else { edits.append((sim.open..<sim.open, " file_format = \"zdf\",")) }
        } else { head = "simulation { file_format = \"zdf\", }\n" }
        if let processes, processes != self.processes, let e = all.first(where: { $0.name == "node_conf" })?.entries.first(where: { $0.key == "node_number" }) {
            // All along x, which is what a 1D run needs.
            for (i, v) in e.values.enumerated() { edits.append((v.range, i == 0 ? String(processes) : "1")) }
        }
        if firstFrameOnly, let v = all.first(where: { $0.name == "time" })?.entries.first(where: { $0.key == "tmax" })?.values.first { edits.append((v.range, "0.0")) }
        return head + replacing(edits).text
    }

    // MARK: Starting points

    private static func beam(_ name: String, _ u: String) -> String { """
        species
        {
          name = "\(name)",
          rqm = -1.0,
          num_par_x(1:1) = 64,
        }

        udist
        {
          uth(1:3) = 0.002, 0.002, 0.002,
          ufl(1:3) = \(u), 0.0, 0.0,
        }

        profile
        {
          density = 0.5,
        }

        spe_bound
        {
        }

        diag_species
        {
          ndump_fac = 1,
          ndump_fac_ene = 1,
          ndump_fac_pha = 1,
          reports = "charge",
          phasespaces = "p1x1",
          ps_xmin(1:1) = 0.0,
          ps_xmax(1:1) = 4.1,
          ps_nx(1:1) = 160,
          ps_pmin(1:1) = -0.3,
          ps_pmax(1:1) = 0.3,
          ps_np(1:1) = 80,
        }

        """ }

    static let waterJet = """
        ! A weak heater pulse hits a thin sheet of ionized water, which then expands into vacuum.
        ! Lengths are in c / laser frequency, and densities in critical densities for 800 nm.
        simulation
        {
          n0 = 1.7361111e+21,
        }

        node_conf
        {
          node_number(1:1) = 1,
          if_periodic(1:1) = .false.,
        }

        grid
        {
          nx_p(1:1) = 8192,
          coordinates = "cartesian",
        }

        time_step
        {
          dt = 0.0549,
          ndump = 182,
        }

        space
        {
          xmin(1:1) = 0.0,
          xmax(1:1) = 500.0,
          if_move(1:1) = .false.,
        }

        time
        {
          tmin = 0.0,
          tmax = 1000.0,
        }

        el_mag_fld
        {
        }

        emf_bound
        {
          type(1:2,1) = "open", "open",
        }

        smooth
        {
        }

        diag_emf
        {
          ndump_fac = 1,
          ndump_fac_ene_int = 1,
          reports = "e1", "e3",
        }

        particles
        {
          interpolation = "cubic",
          num_species = 3,
        }

        ! Electrons
        species
        {
          name = "electrons",
          rqm = -1.0,
          num_par_x(1:1) = 100,
        }

        udist
        {
          uth_type = "thermal",
          uth(1:3) = 0.000224, 0.000224, 0.000224,
          ufl(1:3) = 0.0, 0.0, 0.0,
        }

        profile
        {
          profile_type = "math func",
          math_func_expr = "if(x1<250.0, 0.0, if(x1<250.9, 59.16, if(x1<256.3, exp(-0.25007*x1+61.754), if(x1<=256.4, exp(-4.82327*x1+1233.8226), 0))))",
        }

        spe_bound
        {
          type(1:2,1) = "open", "open",
        }

        diag_species
        {
          ndump_fac = 1,
          ndump_fac_ene = 1,
          ndump_fac_pha = 1,
          reports = "charge",
          rep_udist = "ufl1", "uth1",
          phasespaces = "p1x1",
          ps_xmin(1:1) = 230.0,
          ps_xmax(1:1) = 280.0,
          ps_nx(1:1) = 500,
          ps_pmin(1:1) = -0.5,
          ps_pmax(1:1) = 0.5,
          ps_np(1:1) = 100,
        }

        ! Hydrogen
        species
        {
          name = "hydrogen",
          rqm = 1836.0,
          num_par_x(1:1) = 100,
        }

        udist
        {
          uth_type = "thermal",
          uth(1:3) = 0.000005, 0.000005, 0.000005,
          ufl(1:3) = 0.0, 0.0, 0.0,
        }

        profile
        {
          profile_type = "math func",
          math_func_expr = "if(x1<250.0, 0.0, if(x1<250.9, 14.79, if(x1<256.3, exp(-0.25007*x1+61.754), if(x1<=256.4, exp(-4.82327*x1+1233.8226), 0))))",
        }

        spe_bound
        {
          type(1:2,1) = "open", "open",
        }

        diag_species
        {
          ndump_fac = 1,
          ndump_fac_ene = 1,
          ndump_fac_pha = 1,
          reports = "charge",
          rep_udist = "ufl1", "uth1",
          phasespaces = "p1x1",
          ps_xmin(1:1) = 230.0,
          ps_xmax(1:1) = 280.0,
          ps_nx(1:1) = 500,
          ps_pmin(1:1) = -0.02,
          ps_pmax(1:1) = 0.02,
          ps_np(1:1) = 100,
        }

        ! Oxygen
        species
        {
          name = "oxygen",
          rqm = 29376.0,
          num_par_x(1:1) = 100,
        }

        udist
        {
          uth_type = "thermal",
          uth(1:3) = 0.000001, 0.000001, 0.000001,
          ufl(1:3) = 0.0, 0.0, 0.0,
        }

        profile
        {
          profile_type = "math func",
          math_func_expr = "if(x1<250.0, 0.0, if(x1<250.9, 44.37, if(x1<256.3, exp(-0.25007*x1+61.754), if(x1<=256.4, exp(-4.82327*x1+1233.8226), 0))))",
        }

        spe_bound
        {
          type(1:2,1) = "open", "open",
        }

        diag_species
        {
          ndump_fac = 1,
          ndump_fac_ene = 1,
          ndump_fac_pha = 1,
          reports = "charge",
          rep_udist = "ufl1", "uth1",
          phasespaces = "p1x1",
          ps_xmin(1:1) = 230.0,
          ps_xmax(1:1) = 280.0,
          ps_nx(1:1) = 500,
          ps_pmin(1:1) = -0.02,
          ps_pmax(1:1) = 0.02,
          ps_np(1:1) = 100,
        }

        zpulse_wall
        {
          propagation = "forward",
          direction = 1,
          a0 = 0.103,
          omega0 = 1.0,
          pol = 0.0,
          pol_type = 0,
          tenv_type = "gaussian",
          tenv_duration = 189.4,
          tenv_range = 568.2,
          launch_time = 0.0,
        }

        smooth
        {
          type(1:1) = "5pass",
        }

        """

    static let twoStream = """
        ! Two electron beams passing through each other. Noise seeds the instability.
        node_conf
        {
          node_number(1:1) = 1,
          if_periodic(1:1) = .true.,
        }

        grid
        {
          nx_p(1:1) = 256,
          coordinates = "cartesian",
        }

        time_step
        {
          dt = 0.0155,
          ndump = 25,
        }

        space
        {
          xmin(1:1) = 0.0,
          xmax(1:1) = 4.1,
        }

        time
        {
          tmin = 0.0,
          tmax = 50.0,
        }

        el_mag_fld
        {
        }

        emf_bound
        {
        }

        diag_emf
        {
          ndump_fac = 1,
          ndump_fac_ene_int = 1,
          reports = "e1",
        }

        particles
        {
          interpolation = "quadratic",
          num_species = 2,
        }


        """ + beam("right", "0.1") + "\n" + beam("left", "-0.1") + """

        smooth
        {
        }

        diag_current
        {
        }

        """

    static let wakefield = """
        ! A short laser pulse drives a plasma wave. The window moves with the pulse.
        node_conf
        {
          node_number(1:1) = 1,
          if_periodic(1:1) = .false.,
        }

        grid
        {
          nx_p(1:1) = 1600,
          coordinates = "cartesian",
        }

        time_step
        {
          dt = 0.0237,
          ndump = 25,
        }

        space
        {
          xmin(1:1) = 0.0,
          xmax(1:1) = 40.0,
          if_move(1:1) = .true.,
        }

        time
        {
          tmin = 0.0,
          tmax = 80.0,
        }

        el_mag_fld
        {
        }

        emf_bound
        {
          type(1:2,1) = "open", "open",
        }

        diag_emf
        {
          ndump_fac = 1,
          ndump_fac_ene_int = 1,
          reports = "e1", "e3",
        }

        particles
        {
          interpolation = "quadratic",
          num_species = 1,
        }

        species
        {
          name = "electrons",
          rqm = -1.0,
          num_par_x(1:1) = 32,
        }

        udist
        {
          uth(1:3) = 0.001, 0.001, 0.001,
          ufl(1:3) = 0.0, 0.0, 0.0,
        }

        ! Vacuum where the laser starts, then a short ramp up to full density.
        profile
        {
          density = 1.0,
          num_x = 4,
          x(1:4,1) = 0.0, 40.0, 45.0, 100000.0,
          fx(1:4,1) = 0.0, 0.0, 1.0, 1.0,
        }

        spe_bound
        {
          type(1:2,1) = "open", "open",
        }

        diag_species
        {
          ndump_fac = 1,
          ndump_fac_ene = 1,
          ndump_fac_pha = 1,
          reports = "charge",
          phasespaces = "p1x1",
          ps_xmin(1:1) = 0.0,
          ps_xmax(1:1) = 40.0,
          ps_nx(1:1) = 200,
          ps_pmin(1:1) = -0.8,
          ps_pmax(1:1) = 0.8,
          ps_np(1:1) = 100,
        }

        zpulse
        {
          a0 = 1.0,
          omega0 = 10.0,
          lon_type = "polynomial",
          lon_start = 39.0,
          lon_rise = 3.0,
          lon_flat = 0.0,
          lon_fall = 3.0,
        }

        smooth
        {
        }

        diag_current
        {
        }

        """
}
