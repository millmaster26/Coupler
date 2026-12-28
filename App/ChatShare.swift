import SwiftUI
import PlasmaCore

/// Copies finished simulations to a folder that Chat/coupler_mcp.py can read. Off until it is turned on in the Simulation menu.
@MainActor enum ChatShare {
    static let key = "shareWithChat"
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }
    nonisolated static let folder = Store.data.appending(path: "Chat")

    private struct Info: Encodable {
        struct Plot: Encodable { var name: String, file: String, x: String, y: String, colors: String?; var lines: [Drawn] }
        struct Drawn: Encodable { var legend: String, color: String, first: Double?, last: Double?, lowest: Double?, highest: Double?; var points: [[Double]] }
        var id: String, title: String, folder: String?, code: String, endTime: Double, finished: Bool, deck: String
        var plots: [Plot]
    }

    static func write(_ sim: Simulation) {
        guard on, sim.rec.done else { return }
        let dir = folder.appending(path: sim.id.uuidString), fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let plots = sim.rec.plots.enumerated().map { i, spec in
            let file = "plot-\(i + 1).png"
            try? Exporter.picture(sim, spec)?.write(to: dir.appending(path: file), options: .atomic)
            let lines = spec.form == .map ? [] : sim.series(spec).map { s in
                let p = s.line.points, k = max(1, p.count / 150)
                return Info.Drawn(legend: s.name, color: s.color.hex, first: p.first?.y, last: p.last?.y, lowest: p.map(\.y).min(), highest: p.map(\.y).max(),
                                  points: stride(from: 0, to: p.count, by: k).map { [p[$0].x, p[$0].y] })
            }
            return Info.Plot(name: spec.name, file: file, x: spec.xLabel, y: spec.yLabel, colors: spec.note ?? spec.meaning, lines: lines)
        }
        let info = Info(id: sim.id.uuidString, title: sim.rec.title, folder: sim.rec.folder, code: sim.codeName, endTime: sim.rec.input.endTime, finished: sim.rec.done, deck: sim.rec.input.text, plots: plots)
        let e = JSONEncoder(); e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        try? e.encode(info).write(to: dir.appending(path: "info.json"), options: .atomic)
    }

    /// The copies are gone when sharing is turned off, or when the simulation is deleted.
    static func remove(_ id: UUID? = nil) { try? FileManager.default.trashItem(at: id.map { folder.appending(path: $0.uuidString) } ?? folder, resultingItemURL: nil) }
}
