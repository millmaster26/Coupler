import Foundation

/// Quick comparisons with known answers, run on the user's own computer during setup.
public enum SelfCheck {
    public static let landauTheory = -0.1533
    public static let shockExact = 0.2656

    /// Damping rate of the k = 0.5 Langmuir wave, from the peaks of the field energy.
    public static func landauRate() -> Double {
        var d = Deck(.landau); d.values["t_end"] = 15; d.values["amplitude"] = 0.02
        let s = d.makeSolver()
        var h: [(Double, Double)] = []
        while s.time < s.endTime { s.step(); h.append((s.time, log(s.scalars()["Field energy"]!) / 2)) }
        let p = (1..<(h.count - 1)).filter { h[$0].1 > h[$0 - 1].1 && h[$0].1 >= h[$0 + 1].1 }.map { h[$0] }
        let n = Double(p.count), sx = p.reduce(0) { $0 + $1.0 }, sy = p.reduce(0) { $0 + $1.1 }
        return (n * p.reduce(0) { $0 + $1.0 * $1.1 } - sx * sy) / (n * p.reduce(0) { $0 + $1.0 * $1.0 } - sx * sx)
    }

    /// Density between the contact and the shock in Sod's problem at t = 0.2.
    public static func shockDensity() -> Double {
        var d = Deck(.shockTube); d.values["ny"] = 108; d.values["t_end"] = 0.2
        let s = d.makeSolver()
        while s.time < s.endTime - 1e-9 { s.step() }
        let p = s.frame().profiles["Density across x"]!
        return p.y[Int((0.27 + p.x1 / 2) / p.x1 * Double(p.y.count))]
    }
}
