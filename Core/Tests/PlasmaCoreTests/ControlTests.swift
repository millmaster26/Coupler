import Testing
@testable import PlasmaCore

@Test func numbersStepBySecondFigure() {
    let p = Deck.params(.twoStream)
    let dt = p.first { $0.key == "dt" }!, nx = p.first { $0.key == "nx" }!, mode = p.first { $0.key == "mode" }!
    #expect(dt.nudged(0.0155, by: 1) == 0.0165 && dt.nudged(0.05, by: -1) == 0.049)
    #expect(nx.nudged(256, by: 1) == 266 && nx.nudged(128, by: -100) == 32 && nx.nudged(128, by: 1, coarse: true) == 228)
    #expect(mode.nudged(2, by: 1) == 3 && mode.nudged(1, by: -5) == 1)
    for x in p { for n in [-400, -7, 0, 7, 400] {
        let v = x.nudged(x.defaults[.twoStream]!, by: n)
        #expect(x.range.contains(v) && (!x.integer || v == v.rounded()))
    } }
}

@Test func everyRunOpensOnItsDensity() {
    for k in CodeKind.allCases { for p in Problem.all(k) { let f = PlotSpec.first(for: p); #expect(f.count == 1 && f[0].name.localizedCaseInsensitiveContains("density")) } }
    for t in OsirisDeck.Template.allCases { #expect(t.plots.map(\.name) == ["Electron density"]) }
}
