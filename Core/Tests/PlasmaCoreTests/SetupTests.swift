import Testing
import Foundation
@testable import PlasmaCore

@Test func protonSpectrumFindsTheCutoff() throws {
    // 100 slow protons, 5 at 10 MeV and 4 at 20 MeV. Four are too few to count.
    let mev = ProtonSpectrum.rest
    let s = try #require(ProtonSpectrum([Double](repeating: 0.1 / mev, count: 100) + [Double](repeating: 10 / mev, count: 5) + [Double](repeating: 20 / mev, count: 4)))
    #expect(abs(s.cutoff - 10) < ProtonSpectrum.width * mev)
    #expect(s.profile.y.reduce(0, +) == 109 && s.profile.y[0] == 100)
    #expect(ProtonSpectrum([]) == nil)
}

#if os(macOS)
@Test func setupSaysWhatWentWrong() {
    let why = CodeSetup.reason(["PLASMA-COMPILE", "a.f90:3: Error: Missing", "make: *** error: 2", "PLASMA-FAILED The compiler stopped."])
    #expect(why == "The compiler stopped. a.f90:3: Error: Missing.")
}
#endif

@Test func oldPlotsStillOpen() throws {
    let old = #"{"name":"Growth","form":"history","xLabel":"t","yLabel":"","log":false,"formula":"[Field energy]"}"#
    let p = try JSONDecoder().decode(PlotSpec.self, from: Data(old.utf8))
    #expect(p.lines == nil && p.note == nil && p.id == "historyGrowth[Field energy]")
}

#if os(macOS)
/// Downloads and compiles for real, so it only runs when asked: PLASMA_SETUP=OSIRIS swift test --filter setsUpACode
@Test(.enabled(if: ProcessInfo.processInfo.environment["PLASMA_SETUP"] != nil)) func setsUpACode() async throws {
    try await CodeSetup.build(ProcessInfo.processInfo.environment["PLASMA_SETUP"]!) { print("stage:", $0) }
}
#endif
