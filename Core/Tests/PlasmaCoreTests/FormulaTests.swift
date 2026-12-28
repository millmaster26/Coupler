import Testing
import Foundation
@testable import PlasmaCore

private let axis = (0..<200).map { Double($0) * 0.05 }
private func value(_ f: String) throws -> [Double] {
    try Formula(f).values(axis: axis) { $0 == "A b" ? axis.map { exp(-0.5 * $0) } : $0 == "Short" ? [1, 2] : nil }
}

@Test func formulasCalculate() throws {
    #expect(try value("2 + 3 * 4 - 6 / 2")[0] == 11)
    #expect(try value("-2 ^ 2")[0] == -4 && value("2 ^ 3 ^ 2")[0] == 512 && value("(1 + 1) * 1.5e1")[5] == 30)
    #expect(try value("x")[7] == axis[7] && value("max(t)")[0] == axis.last!)
    #expect(try value("[A b] / first([A b])")[20] == exp(-0.5))
    // Slope of the logarithm of exp(-x / 2), away from the ends.
    #expect(try value("slope(log([A b]))").allSatisfy { abs($0 + 0.5) < 1e-9 })
    #expect(try value("smooth(x, 5)")[50] - axis[50] < 1e-12 && value("mean(smooth(1, 3))")[3] == 1)
}

@Test(arguments: ["", "2 +", "(1", "[A b", "density", "foo(1)", "1..2", "2 $ 3", "abs(1, 2)", "[Missing]", "[Short]", String(repeating: "(", count: 5000), String(repeating: "-", count: 5000) + "1"])
func badFormulasSayWhy(_ f: String) {
    #expect(throws: Formula.Problem.self) { _ = try value(f) }
}

@Test func communityPlotsUseWhatIsThere() throws {
    let pic = PlotSpec.community(for: PlotSpec.all(for: .pic)).map(\.name), hydro = PlotSpec.community(for: PlotSpec.all(for: .hydro)).map(\.name)
    #expect(pic.contains("Density scale length") && pic.contains("Growth rate") && !pic.contains("Electron temperature in keV"))
    #expect(hydro.contains("Energy error") && !hydro.contains("Share of energy in the fields"))
    #expect(PlotSpec.community(for: []).isEmpty)
}
