import Foundation

public enum Problem: String, Codable, Sendable, CaseIterable {
    case twoStream = "two_stream", landau
    case kelvinHelmholtz = "kelvin_helmholtz", rayleighTaylor = "rayleigh_taylor", blast, shockTube = "shock_tube"

    public var kind: CodeKind { self == .twoStream || self == .landau ? .pic : .hydro }
    public var title: String {
        switch self {
        case .twoStream: "Two-stream instability"
        case .landau: "Landau damping"
        case .kelvinHelmholtz: "Kelvin-Helmholtz instability"
        case .rayleighTaylor: "Rayleigh-Taylor instability"
        case .blast: "Blast wave"
        case .shockTube: "Shock tube"
        }
    }
    public static func all(_ kind: CodeKind) -> [Problem] { allCases.filter { $0.kind == kind } }
}

public struct Param: Identifiable, Sendable {
    public var key: String, block: String, label: String
    public var range: ClosedRange<Double>
    public var integer = false, log = false
    public var help: String
    public var defaults: [Problem: Double]
    public var id: String { key }

    public init(key: String, block: String, label: String, range: ClosedRange<Double>, integer: Bool = false, log: Bool = false, help: String, defaults: [Problem: Double]) {
        self.key = key; self.block = block; self.label = label; self.range = range; self.integer = integer; self.log = log; self.help = help; self.defaults = defaults
    }

    public func clamped(_ v: Double) -> Double {
        let r = min(range.upperBound, max(range.lowerBound, v))
        return integer ? r.rounded() : r
    }

    /// Moves a value by whole steps of its second significant figure, so 0.0155 goes to 0.0165 and 256 to 266.
    public func nudged(_ v: Double, by steps: Int, coarse: Bool = false) -> Double {
        var v = v
        for _ in 0..<min(abs(steps), 400) {
            var size = v == 0 ? pow(10, floor(log10(range.upperBound - range.lowerBound)) - 2) : pow(10, floor(log10(abs(v)) + 1e-9) - 1)
            if integer { size = max(1, size) }
            if coarse { size *= 10 }
            let next = v + (steps < 0 ? -size : size)
            // Six figures hide rounding noise. Near zero, noise is all there is.
            v = clamped(abs(next) < size * 1e-6 ? 0 : Double(String(format: "%.6g", next))!)
        }
        return v
    }
}

public struct DeckError: Error, Equatable {
    public var line: Int, message: String
    public init(line: Int, message: String) { self.line = line; self.message = message }
}

public struct Deck: Codable, Sendable, Equatable {
    public var problem: Problem
    public var values: [String: Double]
    public var kind: CodeKind { problem.kind }

    public init(_ problem: Problem) {
        self.problem = problem
        values = Dictionary(uniqueKeysWithValues: Self.params(problem).map { ($0.key, $0.defaults[problem]!) })
    }

    public subscript(_ key: String) -> Double { values[key] ?? 0 }

    public static func params(_ p: Problem) -> [Param] { table.filter { $0.defaults[p] != nil } }

    static let table: [Param] = [
        .init(key: "nx", block: "grid", label: "Grid cells", range: 32...1024, integer: true, log: true, help: "Cells along x", defaults: [.twoStream: 128, .landau: 64]),
        .init(key: "length", block: "grid", label: "Box length", range: 2...100, help: "In units of v / plasma frequency", defaults: [.twoStream: 20.5, .landau: 12.566]),
        .init(key: "ny", block: "grid", label: "Grid cells", range: 36...270, integer: true, log: true, help: "Cells along y. x uses 16/9 as many", defaults: [.kelvinHelmholtz: 108, .rayleighTaylor: 108, .blast: 108, .shockTube: 72]),
        .init(key: "t_end", block: "time", label: "End time", range: 0.05...200, log: true, help: "When the run stops", defaults: [.twoStream: 60, .landau: 25, .kelvinHelmholtz: 3, .rayleighTaylor: 4, .blast: 0.35, .shockTube: 0.35]),
        .init(key: "dt", block: "time", label: "Time step", range: 0.005...0.5, log: true, help: "In units of 1 / plasma frequency", defaults: [.twoStream: 0.05, .landau: 0.05]),
        .init(key: "cfl", block: "time", label: "Courant number", range: 0.05...0.9, help: "Fraction of the largest stable time step", defaults: [.kelvinHelmholtz: 0.4, .rayleighTaylor: 0.4, .blast: 0.35, .shockTube: 0.4]),
        .init(key: "particles", block: "electrons", label: "Particles", range: 1000...400_000, integer: true, log: true, help: "Macroparticles in the box", defaults: [.twoStream: 60_000, .landau: 120_000]),
        .init(key: "drift", block: "electrons", label: "Beam speed", range: 0.1...5, help: "Each beam moves at plus or minus this speed", defaults: [.twoStream: 1]),
        .init(key: "vth", block: "electrons", label: "Thermal speed", range: 0.01...3, log: true, help: "Width of the velocity distribution", defaults: [.twoStream: 0.05, .landau: 1]),
        .init(key: "gamma", block: "gas", label: "Adiabatic index", range: 1.1...2, help: "5/3 for a fully ionised plasma", defaults: [.kelvinHelmholtz: 5.0 / 3, .rayleighTaylor: 5.0 / 3, .blast: 5.0 / 3, .shockTube: 1.4]),
        .init(key: "ratio", block: "gas", label: "Density ratio", range: 1.1...10, help: "Heavy fluid over light fluid", defaults: [.kelvinHelmholtz: 2, .rayleighTaylor: 2, .shockTube: 8]),
        .init(key: "pressure", block: "gas", label: "Pressure", range: 0.1...100, log: true, help: "Background, or driver pressure for blast and shock tube", defaults: [.kelvinHelmholtz: 2.5, .rayleighTaylor: 2.5, .blast: 10, .shockTube: 1]),
        .init(key: "shear", block: "gas", label: "Shear speed", range: 0.1...2, help: "Speed of each layer", defaults: [.kelvinHelmholtz: 0.5]),
        .init(key: "gravity", block: "gas", label: "Acceleration", range: 0.1...3, help: "Pointing down, from heavy to light", defaults: [.rayleighTaylor: 1]),
        .init(key: "mode", block: "perturbation", label: "Mode number", range: 1...12, integer: true, help: "Wavelengths across the box", defaults: [.twoStream: 2, .landau: 1, .kelvinHelmholtz: 3, .rayleighTaylor: 4]),
        .init(key: "amplitude", block: "perturbation", label: "Seed amplitude", range: 0.0001...0.5, log: true, help: "Size of the initial perturbation", defaults: [.twoStream: 0.001, .landau: 0.05, .kelvinHelmholtz: 0.05, .rayleighTaylor: 0.03]),
    ]

    public static func format(_ v: Double, integer: Bool = false) -> String {
        integer ? String(Int(v.rounded())) : String(format: "%.5g", v)
    }

    public var text: String {
        var out = "begin:control\n  code = \(kind.rawValue)\n  problem = \(problem.rawValue)\nend:control\n"
        var blocks: [String] = []
        let ps = Self.params(problem)
        for p in ps where !blocks.contains(p.block) { blocks.append(p.block) }
        for b in blocks {
            out += "\nbegin:\(b)\n"
            for p in ps where p.block == b { out += "  \(p.key) = \(Self.format(self[p.key], integer: p.integer))\n" }
            out += "end:\(b)\n"
        }
        return out
    }

    /// Parses deck text. `kind` stops a PIC run from being turned into a hydro run.
    public static func parse(_ text: String, kind: CodeKind) throws -> Deck {
        var problem: Problem?
        var found: [(line: Int, block: String, key: String, value: String)] = []
        var block: String?
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let n = i + 1
            let line = raw.split(separator: "#", omittingEmptySubsequences: false)[0].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("begin:") {
                if let block { throw DeckError(line: n, message: "\(block) was not closed with end:\(block)") }
                block = String(line.dropFirst(6))
            } else if line.hasPrefix("end:") {
                guard block == String(line.dropFirst(4)) else { throw DeckError(line: n, message: "\(line) does not match an open block") }
                block = nil
            } else {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, let block else { throw DeckError(line: n, message: "Expected key = value inside a block") }
                if parts[0] == "problem" {
                    guard let p = Problem(rawValue: parts[1]), p.kind == kind else {
                        throw DeckError(line: n, message: "problem must be \(Problem.all(kind).map(\.rawValue).joined(separator: " or "))")
                    }
                    problem = p
                } else if parts[0] == "code" {
                    guard parts[1] == kind.rawValue else { throw DeckError(line: n, message: "code must be \(kind.rawValue)") }
                } else { found.append((n, block, parts[0], parts[1])) }
            }
        }
        if let block { throw DeckError(line: text.components(separatedBy: "\n").count, message: "\(block) was not closed with end:\(block)") }
        guard let problem else { throw DeckError(line: 1, message: "Missing problem in the control block") }
        var deck = Deck(problem)
        for f in found {
            guard let p = params(problem).first(where: { $0.key == f.key }) else {
                throw DeckError(line: f.line, message: "\(f.key) is not used by \(problem.rawValue)")
            }
            guard let v = Double(f.value) else { throw DeckError(line: f.line, message: "\(f.value) is not a number") }
            guard p.range.contains(v) else {
                throw DeckError(line: f.line, message: "\(f.key) must be between \(format(p.range.lowerBound)) and \(format(p.range.upperBound))")
            }
            deck.values[f.key] = p.integer ? v.rounded() : v
        }
        return deck
    }

    public func makeSolver() -> Solver { kind == .pic ? PICSolver(self) : HydroSolver(self) }
}
