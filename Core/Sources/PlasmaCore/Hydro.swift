import Foundation

/// 2D compressible Euler equations. Second-order finite volume: minmod reconstruction,
/// HLLC fluxes, two-stage Runge-Kutta. State vectors are (density, x-momentum, y-momentum, energy).
public final class HydroSolver: Solver {
    typealias V = SIMD4<Double>
    enum Edge { case periodic, open, wall }

    public private(set) var time = 0.0
    public let endTime: Double
    let nx: Int, ny: Int, w: Int, h: Double, gamma: Double, cfl: Double, g: Double
    let xEdge: Edge, yEdge: Edge
    var u: [V], prim: [V], rate: [V]
    var lx: Double { Double(nx) * h }

    public init(_ d: Deck) {
        endTime = d["t_end"]; ny = Int(d["ny"]); nx = ny * 16 / 9
        h = 1 / Double(ny); w = nx + 4; gamma = d["gamma"]; cfl = d["cfl"]
        g = d.problem == .rayleighTaylor ? -d["gravity"] : 0
        xEdge = d.problem == .blast || d.problem == .shockTube ? .open : .periodic
        yEdge = d.problem == .rayleighTaylor ? .wall : d.problem == .kelvinHelmholtz ? .periodic : .open
        u = .init(repeating: V(repeating: 0), count: (nx + 4) * (ny + 4)); prim = u; rate = u
        let lx = Double(nx) * h, k = 2 * Double.pi * d["mode"] / lx, amp = d["amplitude"], p0 = d["pressure"], ratio = d["ratio"]
        for j in 0..<ny { for i in 0..<nx {
            let x = (Double(i) + 0.5) * h, y = (Double(j) + 0.5) * h
            var q = V(1, 0, 0, p0)
            switch d.problem {
            case .kelvinHelmholtz:
                let s = 0.5 * (tanh((y - 0.25) / 0.015) - tanh((y - 0.75) / 0.015))
                q[0] = 1 + (ratio - 1) * s
                q[1] = d["shear"] * (2 * s - 1)
                q[2] = amp * sin(k * x) * (exp(-pow((y - 0.25) / 0.05, 2)) + exp(-pow((y - 0.75) / 0.05, 2)))
            case .rayleighTaylor:
                q[0] = y > 0.5 ? ratio : 1
                q[2] = amp * cos(k * x) * exp(-k * abs(y - 0.5))
                q[3] = p0 + g * q[0] * (y - 0.5)
            case .blast:
                q[3] = hypot(x - lx / 2, y - 0.5) < 0.1 ? p0 : 0.1
            default:
                let left = x < lx / 2
                q = V(left ? 1 : 1 / ratio, 0, 0, left ? p0 : p0 / 10)
            }
            u[(j + 2) * w + i + 2] = conserved(q)
        } }
    }

    @inline(__always) func conserved(_ q: V) -> V {
        V(q[0], q[0] * q[1], q[0] * q[2], q[3] / (gamma - 1) + 0.5 * q[0] * (q[1] * q[1] + q[2] * q[2]))
    }
    @inline(__always) func primitive(_ c: V) -> V {
        let r = max(c[0], 1e-8), vx = c[1] / r, vy = c[2] / r
        return V(r, vx, vy, max(1e-9, (gamma - 1) * (c[3] - 0.5 * r * (vx * vx + vy * vy))))
    }
    @inline(__always) func swapped(_ q: V) -> V { V(q[0], q[2], q[1], q[3]) }

    @inline(__always) func minmod(_ a: V, _ b: V) -> V {
        let m = V(min(abs(a[0]), abs(b[0])), min(abs(a[1]), abs(b[1])), min(abs(a[2]), abs(b[2])), min(abs(a[3]), abs(b[3])))
        return (m.replacing(with: -m, where: a .< 0)).replacing(with: 0, where: (a * b) .<= 0)
    }

    /// HLLC flux along the first velocity component.
    @inline(__always) func hllc(_ l: V, _ r: V) -> V {
        let cl = sqrt(gamma * l[3] / l[0]), cr = sqrt(gamma * r[3] / r[0])
        let sl = min(l[1] - cl, r[1] - cr), sr = max(l[1] + cl, r[1] + cr)
        let ul = conserved(l), ur = conserved(r)
        let fl = V(ul[1], ul[1] * l[1] + l[3], ul[2] * l[1], (ul[3] + l[3]) * l[1])
        let fr = V(ur[1], ur[1] * r[1] + r[3], ur[2] * r[1], (ur[3] + r[3]) * r[1])
        if sl >= 0 { return fl }
        if sr <= 0 { return fr }
        let ml = l[0] * (sl - l[1]), mr = r[0] * (sr - r[1])
        let sm = (r[3] - l[3] + ml * l[1] - mr * r[1]) / (ml - mr)
        if sm >= 0 {
            let f = ml / (sl - sm)
            return fl + sl * (V(f, f * sm, f * l[2], f * (ul[3] / l[0] + (sm - l[1]) * (sm + l[3] / ml))) - ul)
        }
        let f = mr / (sr - sm)
        return fr + sr * (V(f, f * sm, f * r[2], f * (ur[3] / r[0] + (sm - r[1]) * (sm + r[3] / mr))) - ur)
    }

    func fillPrimitives() {
        for j in 2..<(ny + 2) { for i in 2..<(nx + 2) { prim[j * w + i] = primitive(u[j * w + i]) } }
        func source(_ i: Int, _ n: Int, _ e: Edge) -> Int {
            if i >= 2 && i < n + 2 { return i }
            switch e {
            case .periodic: return i < 2 ? i + n : i - n
            case .open: return i < 2 ? 2 : n + 1
            case .wall: return i < 2 ? 3 - i : 2 * n + 3 - i
            }
        }
        for j in 2..<(ny + 2) { for i in [0, 1, nx + 2, nx + 3] { prim[j * w + i] = prim[j * w + source(i, nx, xEdge)] } }
        for j in [0, 1, ny + 2, ny + 3] {
            let s = source(j, ny, yEdge)
            for i in 0..<w {
                var q = prim[s * w + i]
                if yEdge == .wall {
                    q[2] = -q[2]
                    q[3] += g * q[0] * Double(j - s) * h   // keep the wall hydrostatic
                }
                prim[j * w + i] = q
            }
        }
    }

    func computeRate() {
        fillPrimitives()
        for i in rate.indices { rate[i] = V(repeating: 0) }
        let inv = 1 / h
        for j in 2..<(ny + 2) { for i in 1..<(nx + 2) {
            let c = j * w + i
            let a = prim[c - 1], b = prim[c], d = prim[c + 1], e = prim[c + 2]
            let f = hllc(b + 0.5 * minmod(b - a, d - b), d - 0.5 * minmod(d - b, e - d)) * inv
            rate[c] -= f; rate[c + 1] += f
        } }
        for j in 1..<(ny + 2) { for i in 2..<(nx + 2) {
            let c = j * w + i
            let a = swapped(prim[c - w]), b = swapped(prim[c]), d = swapped(prim[c + w]), e = swapped(prim[c + 2 * w])
            var f = swapped(hllc(b + 0.5 * minmod(b - a, d - b), d - 0.5 * minmod(d - b, e - d))) * inv
            // Nothing but pressure crosses a solid wall.
            if yEdge == .wall && (j == 1 || j == ny + 1) { f[0] = 0; f[1] = 0; f[3] = 0 }
            rate[c] -= f; rate[c + w] += f
        } }
        if g != 0 {
            for j in 2..<(ny + 2) { for i in 2..<(nx + 2) {
                let c = j * w + i, q = prim[c]
                rate[c] += V(0, 0, q[0] * g, q[0] * q[2] * g)
            } }
        }
    }

    public func step() {
        computeRate()
        var fastest = 1e-12
        for j in 2..<(ny + 2) { for i in 2..<(nx + 2) {
            let q = prim[j * w + i], c = sqrt(gamma * q[3] / q[0])
            fastest = max(fastest, abs(q[1]) + c, abs(q[2]) + c)
        } }
        let dt = min(cfl * h / fastest, max(endTime - time, 1e-9))
        let old = u
        for i in u.indices { u[i] += dt * rate[i] }
        computeRate()
        for i in u.indices { u[i] = 0.5 * (old[i] + u[i] + dt * rate[i]) }
        time += dt
    }

    public func scalars() -> [String: Double] {
        var sum = V(repeating: 0), ke = 0.0, vertical = 0.0, potential = 0.0
        for j in 2..<(ny + 2) { for i in 2..<(nx + 2) {
            let c = u[j * w + i]
            sum += c
            potential -= c[0] * g * (Double(j) - 1.5) * h
            vertical += 0.5 * c[2] * c[2] / c[0]
            ke += 0.5 * (c[1] * c[1] + c[2] * c[2]) / c[0]
        } }
        let a = h * h
        return ["Mass": sum[0] * a, "Total energy": (sum[3] + potential) * a, "Kinetic energy": ke * a, "Vertical kinetic energy": vertical * a]
    }

    public func frame() -> Frame {
        fillPrimitives()
        var rho = [Double](repeating: 0, count: nx * ny), p = rho, vort = rho
        for j in 0..<ny { for i in 0..<nx {
            let c = (j + 2) * w + i + 2, n = j * nx + i
            rho[n] = prim[c][0]; p[n] = prim[c][3]
            vort[n] = (prim[c + 1][2] - prim[c - 1][2] - prim[c + w][1] + prim[c - w][1]) / (2 * h)
        } }
        func map(_ f: [Double]) -> ByteMap { ByteMap(nx: nx, ny: ny, x: (0, lx), y: (0, 1), values: f) }
        return Frame(
            time: time,
            maps: ["Density": map(rho), "Pressure": map(p), "Vorticity": map(vort)],
            profiles: ["Density across x": Profile(x0: 0, x1: lx, y: Array(rho[(ny / 2 * nx)..<((ny / 2 + 1) * nx)])),
                       "Density across y": Profile(x0: 0, x1: 1, y: (0..<ny).map { rho[$0 * nx + nx / 2] })],
            scalars: scalars())
    }
}
