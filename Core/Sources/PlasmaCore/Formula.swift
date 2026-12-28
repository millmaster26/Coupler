import Foundation

/// A small formula for plots people make themselves, such as `[Field energy] / first([Total energy])`.
/// Quantities are written in square brackets. Everything works point by point.
public struct Formula: Sendable {
    public struct Problem: Error, Equatable { public var message: String }

    private indirect enum Node: Sendable {
        case number(Double), quantity(String), axis
        case negate(Node), binary(Character, Node, Node), call(String, [Node])
    }
    private let root: Node
    /// Names of the quantities it needs.
    public private(set) var quantities: [String] = []

    /// What each function takes, for the help text.
    public static let functions = ["abs", "sqrt", "exp", "log", "log10", "sin", "cos", "slope", "smooth", "max", "min", "mean", "first"]

    public init(_ text: String) throws {
        var p = Parser(Array(text))
        root = try p.sum()
        p.skip()
        if let c = p.peek { throw Problem(message: "Unexpected \(c)") }
        quantities = p.used
    }

    /// `axis` holds the positions or times of the points.
    public func values(axis: [Double], _ quantity: (String) -> [Double]?) throws -> [Double] {
        let v = try Self.eval(root, axis, quantity)
        return v.count == 1 ? Array(repeating: v[0], count: axis.count) : v
    }

    // One number stands for the same value everywhere.
    private static func eval(_ n: Node, _ x: [Double], _ q: (String) -> [Double]?) throws -> [Double] {
        switch n {
        case .number(let v): return [v]
        case .axis: return x
        case .quantity(let name):
            guard let v = q(name) else { throw Problem(message: "There is no \(name) here") }
            guard v.count >= x.count else { throw Problem(message: "\(name) has a different number of points") }
            return Array(v.prefix(x.count))
        case .negate(let a): return try eval(a, x, q).map { -$0 }
        case .binary(let op, let a, let b):
            let u = try eval(a, x, q), v = try eval(b, x, q), n = max(u.count, v.count)
            func f(_ s: Double, _ t: Double) -> Double {
                switch op { case "+": s + t; case "-": s - t; case "*": s * t; case "/": s / t; default: pow(s, t) }
            }
            return (0..<n).map { f(u[u.count == 1 ? 0 : $0], v[v.count == 1 ? 0 : $0]) }
        case .call(let name, let args):
            let a = try eval(args[0], x, q)
            switch name {
            case "abs": return a.map(abs)
            case "sqrt": return a.map { $0.squareRoot() }
            case "exp": return a.map(exp)
            case "log": return a.map { Foundation.log($0) }
            case "log10": return a.map { Foundation.log10($0) }
            case "sin": return a.map(sin)
            case "cos": return a.map(cos)
            case "max": return [a.filter(\.isFinite).max() ?? .nan]
            case "min": return [a.filter(\.isFinite).min() ?? .nan]
            case "mean": return [a.reduce(0, +) / Double(max(1, a.count))]
            case "first": return [a.first ?? .nan]
            case "slope":
                guard a.count > 1 else { return [0] }
                return a.indices.map { i in
                    let l = max(0, i - 1), r = min(a.count - 1, i + 1)
                    return (a[r] - a[l]) / (x[r] - x[l])
                }
            default: // smooth(quantity, points)
                let w = args.count > 1 ? try eval(args[1], x, q)[0] : 5
                guard w.isFinite, w >= 1 else { throw Problem(message: "smooth needs a number of points") }
                let h = Int(min(w, 1e6)) / 2
                var sum = [0.0]; for v in a { sum.append(sum.last! + v) }
                return a.indices.map { i in
                    let l = max(0, i - h), r = min(a.count, i + h + 1)
                    return (sum[r] - sum[l]) / Double(r - l)
                }
            }
        }
    }

    private struct Parser {
        let s: [Character]; var i = 0; var used: [String] = []; var depth = 0
        init(_ s: [Character]) { self.s = s }
        mutating func skip() { while i < s.count, s[i].isWhitespace { i += 1 } }
        var peek: Character? { i < s.count ? s[i] : nil }
        mutating func take(_ set: String) -> Character? {
            skip()
            guard let c = peek, set.contains(c) else { return nil }
            i += 1; return c
        }
        mutating func sum() throws -> Node {
            depth += 1; defer { depth -= 1 }
            guard depth < 60 else { throw Problem(message: "Too many brackets") }
            var a = try product()
            while let op = take("+-") { a = .binary(op, a, try product()) }
            return a
        }
        mutating func product() throws -> Node {
            var a = try unary()
            while let op = take("*/") { a = .binary(op, a, try unary()) }
            return a
        }
        mutating func unary() throws -> Node {
            depth += 1; defer { depth -= 1 }
            guard depth < 60 else { throw Problem(message: "Too many signs") }
            if take("-") != nil { return .negate(try unary()) }
            let a = try atom()
            return take("^") != nil ? .binary("^", a, try unary()) : a
        }
        mutating func atom() throws -> Node {
            skip()
            guard let c = peek else { throw Problem(message: "The formula is not finished") }
            if c == "(" {
                i += 1
                let a = try sum()
                guard take(")") != nil else { throw Problem(message: "Missing )") }
                return a
            }
            if c == "[" {
                guard let end = s[i...].firstIndex(of: "]") else { throw Problem(message: "Missing ]") }
                let name = String(s[(i + 1)..<end]).trimmingCharacters(in: .whitespaces)
                i = end + 1
                if !used.contains(name) { used.append(name) }
                return .quantity(name)
            }
            if c.isNumber || c == "." {
                let a = i
                while let d = peek, d.isNumber || d == "." || d == "e" || d == "E" || ((d == "-" || d == "+") && "eE".contains(s[i - 1])) { i += 1 }
                guard let v = Double(String(s[a..<i])) else { throw Problem(message: "\(String(s[a..<i])) is not a number") }
                return .number(v)
            }
            guard c.isLetter else { throw Problem(message: "Unexpected \(c)") }
            let a = i
            while let d = peek, d.isLetter || d.isNumber { i += 1 }
            let word = String(s[a..<i])
            if word == "x" || word == "t" { return .axis }
            if word == "pi" { return .number(.pi) }
            guard Formula.functions.contains(word) else { throw Problem(message: "Write quantities in square brackets, like [\(word)]") }
            guard take("(") != nil else { throw Problem(message: "Expected ( after \(word)") }
            var args = [try sum()]
            while take(",") != nil { args.append(try sum()) }
            guard take(")") != nil else { throw Problem(message: "Missing )") }
            guard args.count == 1 || (word == "smooth" && args.count == 2) else { throw Problem(message: "\(word) takes one value") }
            return .call(word, args)
        }
    }
}

extension PlotSpec {
    /// Ready-made formulas that come with the app. Only the ones this run has the data for.
    public static func community(for choices: [PlotSpec]) -> [PlotSpec] {
        func has(_ n: String, _ f: Form) -> Bool { choices.contains { $0.name == n && $0.form == f } }
        var all: [PlotSpec] = []
        for d in ["Electron density", "Density across x"] {
            all.append(.init(name: "\(d), log scale", form: .profile, xLabel: "x", yLabel: "n", log: true, formula: "[\(d)]"))
            all.append(.init(name: "Density scale length", form: .profile, xLabel: "x", yLabel: "L", log: true, formula: "abs(smooth([\(d)], 9) / slope(smooth([\(d)], 9)))"))
        }
        // u is momentum over mc, so for slow electrons kT = 511 keV times u squared.
        for u in choices.map(\.name) where u.hasPrefix("Thermal momentum p1") && (u == "Thermal momentum p1" || u.hasSuffix(", e") || u.contains("electron")) {
            all.append(.init(name: "Electron temperature in keV", form: .profile, xLabel: "x", yLabel: "T", formula: "511 * [\(u)]^2"))
        }
        all.append(.init(name: "Net charge over density", form: .profile, xLabel: "x", yLabel: "", formula: "[Charge density] / max([Electron density])"))
        for e in ["Field energy", "Vertical kinetic energy"] {
            all.append(.init(name: "Growth rate", form: .history, xLabel: "t", yLabel: "rate", formula: "slope(log(smooth([\(e)], 9))) / 2"))
        }
        all.append(.init(name: "Energy error", form: .history, xLabel: "t", yLabel: "", formula: "[Total energy] / first([Total energy]) - 1"))
        all.append(.init(name: "Share of energy in the fields", form: .history, xLabel: "t", yLabel: "", formula: "[Field energy] / [Total energy]"))
        var names: Set<String> = []
        return all.filter { p in
            guard let f = try? Formula(p.formula!), f.quantities.allSatisfy({ has($0, p.form) }) else { return false }
            return names.insert(p.name).inserted
        }
    }
}
