import Testing
import Foundation
@testable import PlasmaCore

func run(_ d: Deck, sample: (Solver) -> Void = { _ in }) -> Solver {
    let s = d.makeSolver()
    while s.time < s.endTime - 1e-9 { s.step(); sample(s) }
    return s
}
func slope(_ p: [(Double, Double)]) -> Double {
    let n = Double(p.count), sx = p.reduce(0) { $0 + $1.0 }, sy = p.reduce(0) { $0 + $1.1 }
    return (n * p.reduce(0) { $0 + $1.0 * $1.1 } - sx * sy) / (n * p.reduce(0) { $0 + $1.0 * $1.0 } - sx * sx)
}

@Test func twoStreamGrowthMatchesTheory() {
    var d = Deck(.twoStream); d.values["t_end"] = 40; d.values["vth"] = 0.01
    var pts: [(Double, Double)] = [], saturated = false   // fit only the first, linear rise
    let e0 = d.makeSolver().scalars()["Total energy"]!
    let s = run(d) { let f = $0.scalars()["Field energy"]!; if f > 0.05 { saturated = true }; if f > 1e-4 && !saturated { pts.append(($0.time, log(f) / 2)) } }
    let kv = pow(2 * Double.pi * 2 / d["length"], 2)
    let theory = sqrt(-(kv + 0.5 - sqrt(2 * kv + 0.25)))
    let got = slope(pts)
    print("two-stream growth", got, "theory", theory, "points", pts.count)
    #expect(abs(got - theory) / theory < 0.05)
    #expect(abs(s.scalars()["Total energy"]! - e0) / e0 < 0.02)
}

@Test func landauDampingMatchesTheory() {
    var d = Deck(.landau); d.values["t_end"] = 15; d.values["amplitude"] = 0.02
    var h: [(Double, Double)] = []
    _ = run(d) { h.append(($0.time, log($0.scalars()["Field energy"]!) / 2)) }
    let peaks = (1..<(h.count - 1)).filter { h[$0].1 > h[$0 - 1].1 && h[$0].1 >= h[$0 + 1].1 }.map { h[$0] }
    let got = slope(peaks)
    print("landau rate", got, "peaks", peaks.count)
    #expect(peaks.count >= 4)
    #expect(abs(got + 0.1533) < 0.012)
}

@Test func shockTubeMatchesExactSolution() {
    var d = Deck(.shockTube); d.values["ny"] = 180; d.values["t_end"] = 0.2
    let y = run(d).frame().profiles["Density across x"]!
    func at(_ x: Double) -> Double { y.y[Int((x + y.x1 / 2) / y.x1 * Double(y.y.count))] }
    // Sod: contact at 0.185, shock at 0.350 for t = 0.2; densities 0.4263 and 0.2656 either side of the contact.
    print("sod", at(0.09), at(0.27), at(0.40))
    #expect(abs(at(0.09) - 0.4263) < 0.01)
    #expect(abs(at(0.27) - 0.2656) < 0.01)
    #expect(abs(at(0.40) - 0.125) < 0.002)
}

@Test(arguments: [Problem.kelvinHelmholtz, .rayleighTaylor]) func hydroConservesMassAndStaysFinite(_ p: Problem) {
    var d = Deck(p); d.values["ny"] = 54
    let a = d.makeSolver().scalars(), s = run(d), b = s.scalars()
    print(p, "KE_y", a["Vertical kinetic energy"]!, "->", b["Vertical kinetic energy"]!)
    #expect(abs(b["Mass"]! - a["Mass"]!) < 1e-9)
    #expect(b["Vertical kinetic energy"]! > 5 * a["Vertical kinetic energy"]!)
    let drift = abs(b["Total energy"]! - a["Total energy"]!) / a["Total energy"]!
    print(p, "energy drift", drift)
    // Exact without gravity. The gravity source term is only second-order accurate.
    #expect(drift < (p == .kelvinHelmholtz ? 1e-9 : 2e-3))
}

@Test(arguments: Problem.allCases) func deckRoundTrips(_ p: Problem) throws {
    let d = Deck(p)
    #expect(try Deck.parse(d.text, kind: d.kind).text == d.text)
}

@Test func deckReportsTheBadLine() {
    let t = Deck(.landau).text.replacingOccurrences(of: "nx = 64", with: "nx = lots")
    #expect(throws: DeckError(line: 7, message: "lots is not a number")) { try Deck.parse(t, kind: .pic) }
}
