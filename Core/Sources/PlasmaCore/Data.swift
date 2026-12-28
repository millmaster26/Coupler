import Foundation

public enum CodeKind: String, Codable, Sendable, CaseIterable { case pic, hydro }

/// A 2D field quantised to bytes. Row 0 is the bottom of the plot.
public struct ByteMap: Codable, Sendable, Equatable {
    public var nx: Int, ny: Int
    public var x0: Double, x1: Double, y0: Double, y1: Double
    public var lo: Double, hi: Double
    public var data: Data

    public init(nx: Int, ny: Int, x: (Double, Double), y: (Double, Double), values: [Double], gamma: Double = 1) {
        self.nx = nx; self.ny = ny
        (x0, x1) = x; (y0, y1) = y
        let low = values.min() ?? 0, high = values.max() ?? 1
        lo = low; hi = high
        let span = high > low ? high - low : 1
        data = Data(values.map { v in
            let u = (v - low) / span
            guard u.isFinite else { return 0 }
            return UInt8(max(0, min(255, (gamma == 1 ? u : pow(u, gamma)) * 255)))
        })
    }
}

public struct Profile: Codable, Sendable, Equatable {
    public var x0: Double, x1: Double
    public var y: [Double]

    public init(x0: Double, x1: Double, y: [Double]) { self.x0 = x0; self.x1 = x1; self.y = y }

    // Saved as one block of single-precision numbers, because long runs have millions of them.
    private enum Key: String, CodingKey { case x0, x1, y, data }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        x0 = try c.decode(Double.self, forKey: .x0); x1 = try c.decode(Double.self, forKey: .x1)
        if let b = try c.decodeIfPresent(Data.self, forKey: .data) {
            y = b.withUnsafeBytes { p in (0..<p.count / 4).map { Double(p.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self)) } }
        } else { y = try c.decode([Double].self, forKey: .y) }
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: Key.self)
        try c.encode(x0, forKey: .x0); try c.encode(x1, forKey: .x1)
        try c.encode(y.map(Float.init).withUnsafeBytes { Data($0) }, forKey: .data)
    }
}

public struct Frame: Codable, Sendable {
    public var time: Double
    public var maps: [String: ByteMap]
    public var profiles: [String: Profile]
    public var scalars: [String: Double]
}

public protocol Solver: AnyObject {
    var time: Double { get }
    var endTime: Double { get }
    func step()
    func scalars() -> [String: Double]
    func frame() -> Frame
}

public struct PlotSpec: Codable, Hashable, Sendable, Identifiable {
    public enum Form: String, Codable, Sendable { case map, profile, history }
    public var name: String
    public var form: Form
    public var xLabel: String, yLabel: String
    public var log = false
    /// Set for plots that are calculated from other quantities.
    public var formula: String?
    public var id: String { form.rawValue + name + (formula ?? "") }

    public init(name: String, form: Form, xLabel: String, yLabel: String, log: Bool = false, formula: String? = nil) {
        self.name = name; self.form = form; self.xLabel = xLabel; self.yLabel = yLabel; self.log = log; self.formula = formula
    }

    /// Every run opens on its density. The rest is added from New plot.
    public static func first(for problem: Problem) -> [PlotSpec] {
        let name = problem.kind == .pic ? "Electron density" : problem == .shockTube ? "Density across x" : "Density"
        return all(for: problem.kind).filter { $0.name == name }
    }

    public static func all(for kind: CodeKind) -> [PlotSpec] {
        switch kind {
        case .pic: [
            .init(name: "Phase space", form: .map, xLabel: "x", yLabel: "v"),
            .init(name: "Field energy", form: .history, xLabel: "t", yLabel: "energy", log: true),
            .init(name: "Velocity distribution", form: .profile, xLabel: "v", yLabel: "f(v)"),
            .init(name: "Electric field", form: .profile, xLabel: "x", yLabel: "E"),
            .init(name: "Electron density", form: .profile, xLabel: "x", yLabel: "n"),
            .init(name: "Kinetic energy", form: .history, xLabel: "t", yLabel: "energy"),
            .init(name: "Total energy", form: .history, xLabel: "t", yLabel: "energy"),
            .init(name: "Momentum", form: .history, xLabel: "t", yLabel: "p"),
        ]
        case .hydro: [
            .init(name: "Density", form: .map, xLabel: "x", yLabel: "y"),
            .init(name: "Vertical kinetic energy", form: .history, xLabel: "t", yLabel: "energy", log: true),
            .init(name: "Pressure", form: .map, xLabel: "x", yLabel: "y"),
            .init(name: "Vorticity", form: .map, xLabel: "x", yLabel: "y"),
            .init(name: "Density across x", form: .profile, xLabel: "x", yLabel: "density"),
            .init(name: "Density across y", form: .profile, xLabel: "y", yLabel: "density"),
            .init(name: "Kinetic energy", form: .history, xLabel: "t", yLabel: "energy"),
            .init(name: "Total energy", form: .history, xLabel: "t", yLabel: "energy"),
            .init(name: "Mass", form: .history, xLabel: "t", yLabel: "mass"),
        ]
        }
    }
}
