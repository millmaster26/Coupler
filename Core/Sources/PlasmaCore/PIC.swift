import Foundation

/// 1D electrostatic particle-in-cell. Electrons on a fixed neutralising ion background,
/// linear weighting, leapfrog push. Units: plasma frequency = 1, mean density = 1, q/m = -1.
public final class PICSolver: Solver {
    public private(set) var time = 0.0
    public let endTime: Double
    let nx: Int, np: Int, length: Double, dx: Double, dt: Double, vmax: Double, weight: Double
    var x: [Double], v: [Double]
    var density: [Double], field: [Double]
    var kinetic = 0.0, momentum = 0.0

    public init(_ d: Deck) {
        endTime = d["t_end"]; nx = Int(d["nx"]); length = d["length"]; dt = d["dt"]
        np = Int(d["particles"]) / 2 * 2
        dx = length / Double(nx); weight = length / Double(np)
        let drift = d.problem == .twoStream ? d["drift"] : 0, vth = d["vth"]
        vmax = max(2.6 * drift, 4.5 * vth)
        x = .init(repeating: 0, count: np); v = x
        density = .init(repeating: 0, count: nx); field = density
        // Quiet start: low-discrepancy positions and velocities keep the noise floor down.
        let k = 2 * Double.pi * d["mode"] / length, amp = d["amplitude"], half = np / 2
        for i in 0..<np {
            let j = i / 2
            let p = (Double(j) + 0.5) / Double(half) * length
            x[i] = wrap(p + amp / k * sin(k * p))
            v[i] = (i % 2 == 0 ? drift : -drift) + vth * Self.normalQuantile(Self.radicalInverse(j + 1, i % 2 == 0 ? 2 : 3))
        }
        deposit(); solve()
        push(-dt / 2, move: false)
        measure()
    }

    static func radicalInverse(_ n: Int, _ base: Int) -> Double {
        var n = n, f = 1.0, r = 0.0
        while n > 0 { f /= Double(base); r += f * Double(n % base); n /= base }
        return r
    }

    /// Acklam's approximation to the inverse normal CDF.
    static func normalQuantile(_ p: Double) -> Double {
        let a = [-39.69683028665376, 220.9460984245205, -275.9285104469687, 138.357751867269, -30.66479806614716, 2.506628277459239]
        let b = [-54.47609879822406, 161.5858368580409, -155.6989798598866, 66.80131188771972, -13.28068155288572]
        let c = [-0.007784894002430293, -0.3223964580411365, -2.400758277161838, -2.549732539343734, 4.374664141464968, 2.938163982698783]
        let d = [0.007784695709041462, 0.3224671290700398, 2.445134137142996, 3.754408661907416]
        func tail(_ q: Double) -> Double {
            (((((c[0]*q+c[1])*q+c[2])*q+c[3])*q+c[4])*q+c[5]) / ((((d[0]*q+d[1])*q+d[2])*q+d[3])*q+1)
        }
        if p < 0.02425 { return tail(sqrt(-2 * log(p))) }
        if p > 0.97575 { return -tail(sqrt(-2 * log(1 - p))) }
        let q = p - 0.5, r = q * q
        return (((((a[0]*r+a[1])*r+a[2])*r+a[3])*r+a[4])*r+a[5]) * q / (((((b[0]*r+b[1])*r+b[2])*r+b[3])*r+b[4])*r+1)
    }

    @inline(__always) func wrap(_ p: Double) -> Double { let q = p - length * floor(p / length); return q >= length ? 0 : q }

    func deposit() {
        for i in 0..<nx { density[i] = 0 }
        let w = Double(nx) / Double(np)
        for p in 0..<np {
            let s = x[p] / dx, i = min(Int(s), nx - 1), f = s - Double(i)
            density[i] += w * (1 - f)
            density[i + 1 == nx ? 0 : i + 1] += w * f
        }
    }

    func solve() {
        var edge = [Double](repeating: 0, count: nx), sum = 0.0, e = 0.0
        for i in 0..<nx { e += (1 - density[i]) * dx; edge[i] = e; sum += e }
        let mean = sum / Double(nx)
        for i in 0..<nx { field[i] = 0.5 * (edge[i] + edge[i == 0 ? nx - 1 : i - 1]) - mean }
    }

    func push(_ h: Double, move: Bool) {
        var ke = 0.0, mom = 0.0
        for p in 0..<np {
            let s = x[p] / dx, i = min(Int(s), nx - 1), f = s - Double(i)
            let e = field[i] * (1 - f) + field[i + 1 == nx ? 0 : i + 1] * f
            let old = v[p], new = old - e * h
            v[p] = new
            ke += old * new; mom += 0.5 * (old + new)
            if move { x[p] = wrap(x[p] + new * dt) }
        }
        kinetic = 0.5 * ke * weight; momentum = mom * weight
    }

    func measure() {
        var ke = 0.0, m = 0.0
        for q in v { ke += q * q; m += q }
        kinetic = 0.5 * ke * weight; momentum = m * weight
    }

    public func step() {
        // The field here matches the positions at `time`, so energies are measured before moving on.
        push(dt, move: true)
        deposit(); solve()
        time += dt
    }

    public var fieldEnergy: Double { 0.5 * dx * field.reduce(0) { $0 + $1 * $1 } }

    public func scalars() -> [String: Double] {
        let f = fieldEnergy
        return ["Field energy": f, "Kinetic energy": kinetic, "Total energy": f + kinetic, "Momentum": momentum]
    }

    public func frame() -> Frame {
        let cols = 160, rows = 80
        var h = [Double](repeating: 0, count: cols * rows), fv = [Double](repeating: 0, count: rows)
        for p in 0..<np {
            let c = min(cols - 1, Int(x[p] / length * Double(cols)))
            let u = (v[p] / vmax + 1) / 2 * Double(rows)
            guard u >= 0, u < Double(rows) else { continue }
            h[Int(u) * cols + c] += 1; fv[Int(u)] += 1
        }
        let norm = Double(np) * 2 * vmax / Double(rows)
        return Frame(
            time: time,
            maps: ["Phase space": ByteMap(nx: cols, ny: rows, x: (0, length), y: (-vmax, vmax), values: h, gamma: 0.45)],
            profiles: ["Velocity distribution": Profile(x0: -vmax, x1: vmax, y: fv.map { $0 / norm }),
                       "Electric field": Profile(x0: 0, x1: length, y: field),
                       "Electron density": Profile(x0: 0, x1: length, y: density)],
            scalars: scalars())
    }
}
