import Testing
import Foundation
@testable import PlasmaCore

/// These run the real program, and are skipped on computers without it.
let osiris = URL(filePath: NSHomeDirectory() + "/osiris-build/bin/osiris-1D.e")
let haveOsiris = FileManager.default.isExecutableFile(atPath: osiris.path)

struct Result { var frames: [Frame] = [], times: [Double] = [], history: [String: [Double]] = [:], plots: [PlotSpec] = [], failure: String?, batches = 0 }

func runOsiris(_ d: OsirisDeck) async -> Result {
    let folder = FileManager.default.temporaryDirectory.appending(path: "osiris-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    var r = Result()
    for await b in OsirisRun.stream(d, builds: [1: osiris], folder: folder) {
        r.frames += b.frames; r.times += b.times; r.plots = b.plots; r.failure = b.failure; r.batches += 1
        for (k, v) in b.history { r.history[k, default: []] += v }
    }
    return r
}

@Test(.enabled(if: haveOsiris)) func osirisTwoStreamGrowthMatchesTheory() async {
    let r = await runOsiris(OsirisDeck(.twoStream))
    #expect(r.failure == nil)
    #expect(r.batches > 3)   // results arrive during the run
    #expect(r.frames.count == 130 && zip(r.frames, r.frames.dropFirst()).allSatisfy { $0.time < $1.time })
    // Growth of the fastest mode, four waves across the box.
    let pts: [(Double, Double)] = r.frames.filter { (14...22).contains($0.time) }.map { f in
        let e = f.profiles["Electric field E1"]!.y, n = Double(e.count)
        var c = 0.0, s = 0.0
        for (i, v) in e.enumerated() { let a = 2 * Double.pi * 4 * Double(i) / n; c += v * cos(a); s += v * sin(a) }
        return (f.time, log(c * c + s * s) / 2)
    }
    let g = sqrt(1.01), kv = pow(2 * Double.pi * 4 / 4.1 * 0.1 / g, 2) * g * g * g
    let theory = sqrt(-(kv + 0.5 - sqrt(2 * kv + 0.25))) / pow(g, 1.5), got = slope(pts)
    print("osiris two-stream growth", got, "theory", theory)
    #expect(abs(got - theory) / theory < 0.05)
    let e = r.history["Total energy"]!
    #expect(abs(e.max()! - e.min()!) / e[0] < 0.002)
    #expect(r.times.count == e.count)
    #expect(Set(["Phase space", "Phase space, left", "Phase space, right", "Electric field E1", "Charge density", "Field energy"]).isSubset(of: Set(r.plots.map(\.name))))
}

@Test(.enabled(if: haveOsiris)) func osirisWakeMatchesTheory() async {
    var d = OsirisDeck(.wakefield)
    d = d.setting("Time.tmax.0", 22)
    let r = await runOsiris(d)
    #expect(r.failure == nil)
    let p = r.frames.last!.profiles["Electric field E1"]!, dx = (p.x1 - p.x0) / Double(p.y.count)
    let behind = p.y.enumerated().filter { let x = p.x0 + Double($0.offset) * dx; return x > p.x1 - 14 && x < p.x1 - 7.2 }.map(\.element)
    // One-dimensional quasi-static wake behind the same pulse.
    func rise(_ u: Double) -> Double { u <= 0 || u >= 1 ? 0 : u * u * u * (10 - 15 * u + 6 * u * u) }
    var phi = 0.0, e = 0.0, peak = 0.0
    let h = 0.001
    for i in 0..<25_000 {
        let xi = Double(i) * h, a = (xi < 3 ? rise(xi / 3) : rise((6 - xi) / 3)) * cos(10 * xi)
        e += ((1 + a * a) / pow(1 + phi, 2) - 1) / 2 * h; phi += e * h
        if xi > 7 { peak = max(peak, e) }
    }
    print("osiris wake", behind.max()!, "theory", peak)
    #expect(abs(behind.max()! - peak) / peak < 0.02)
}

@Test(.enabled(if: haveOsiris)) func osirisFindsMistakes() async {
    let big = await OsirisRun.preview(OsirisDeck(.twoStream).setting("Time.dt.0", 0.5), builds: [1: osiris])
    #expect(big.failure?.contains("too large for this grid. Set it below 0.016") == true, "\(big.failure ?? "none")")
    let typo = await OsirisRun.preview(try! OsirisDeck(text: OsirisDeck.twoStream.replacingOccurrences(of: "ndump = 25", with: "ndmp = 25")), builds: [1: osiris])
    #expect(typo.failure == "OSIRIS stopped: Error reading time_step parameters", "\(typo.failure ?? "none")")
    let good = await OsirisRun.preview(OsirisDeck(.wakefield), builds: [1: osiris])
    #expect(good.failure == nil && good.frames.count == 1)
    let flat = await OsirisRun.preview(try! OsirisDeck(text: "grid { nx_p(1:2) = 8, 8, }"), builds: [1: osiris])
    #expect(flat.failure?.contains("2D deck") == true)
}

@Test(.enabled(if: haveOsiris)) func osirisRunsOnTwoProcesses() async {
    let two = try! OsirisDeck(text: OsirisDeck.twoStream.replacingOccurrences(of: "node_number(1:1) = 1", with: "node_number(1:1) = 2")).setting("Time.tmax.0", 2)
    let r = await runOsiris(two)
    #expect(r.failure == nil, "\(r.failure ?? "")")
    #expect(r.frames.last?.profiles["Electric field E1"]?.y.count == 256)
}

@Test(.enabled(if: haveOsiris)) func osirisStopsWhenCancelled() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "osiris-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let t = Task { for await _ in OsirisRun.stream(OsirisDeck(.twoStream).setting("Time.tmax.0", 5000), builds: [1: osiris], folder: folder) {} }
    try await Task.sleep(for: .seconds(1))
    let log = folder.appending(path: "osiris.log")
    func size() -> Int { (try? Data(contentsOf: log).count) ?? 0 }
    #expect(size() > 0)
    t.cancel()
    try await Task.sleep(for: .milliseconds(700))
    // The folder is removed only after the program has exited.
    #expect(!FileManager.default.fileExists(atPath: folder.path))
}

@Test func osirisDeckEditsOnlyTheNumber() throws {
    let d = OsirisDeck(.twoStream)
    #expect(d["right.ufl.0"] == 0.1 && d["left.ufl.0"] == -0.1 && d.endTime == 50 && d.dimensions == 1)
    let e = d.setting("left.ufl.0", -0.25)
    #expect(e.text == d.text.replacingOccurrences(of: "ufl(1:3) = -0.1,", with: "ufl(1:3) = -0.25,"))
    let longer = d.setting("Grid.xmax.0", 8.2)
    #expect(longer.text.components(separatedBy: "8.2").count == 4)   // the box and both phase-space windows
    #expect(d.setting("right.uth.0", 0.01).text.contains("uth(1:3) = 0.01, 0.01, 0.01,"))
    #expect(try OsirisDeck(text: "! note\n" + d.text).signature == d.signature)
}

@Test func osirisDeckReportsTheBadLine() {
    #expect(throws: DeckError(line: 1, message: "grid was not closed with }")) { try OsirisDeck(text: "grid {\n nx_p = 4,\n") }
    #expect(throws: DeckError(line: 2, message: "Expected = after nx_p")) { try OsirisDeck(text: "grid {\n nx_p 4,\n}") }
}

@Test func damagedZDFDoesNotCrash() throws {
    var d = Data("ZDF1".utf8)
    #expect(throws: ZDFGrid.Failure.notZDF) { try ZDFGrid(data: Data("nope".utf8)) }
    for _ in 0..<200 { d.append(UInt8.random(in: 0...255)); _ = try? ZDFGrid(data: d) }
}

@Test func functionMistakesAreNamed() {
    let log = "Error compiling function:\nif(x1<XF0,0)\n------^\n (*error*) Invalid function supplied : 'if(x1 < XF0, 0)'\n"
    #expect(OsirisRun.reason(log) == "OSIRIS cannot read this function: if(x1 < XF0, 0)")
}
