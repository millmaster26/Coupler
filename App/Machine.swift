import Foundation
import PlasmaCore

struct Machine: Identifiable, Hashable { var id: String; var name: String; var detail: String; var symbol: String }

struct Code: Identifiable, Hashable { var id: String; var kind: String; var binaries: [String] }

/// Reads what is really on this computer. Nothing here opens a connection.
enum Computer {
    static let codes: [Code] = [
        .init(id: "OSIRIS", kind: "pic", binaries: ["osiris", "osiris-1D.e", "osiris-2D.e", "osiris-3D.e"]),
        .init(id: "EPOCH", kind: "pic", binaries: ["epoch1d", "epoch2d", "epoch3d"]),
        .init(id: "WarpX", kind: "pic", binaries: ["warpx", "warpx.1d", "warpx.2d", "warpx.3d"]),
        .init(id: "Smilei", kind: "pic", binaries: ["smilei"]),
        .init(id: "FLASH", kind: "hydro", binaries: ["flash4", "flashx"]),
        .init(id: "Athena++", kind: "hydro", binaries: ["athena"]),
        .init(id: "PLUTO", kind: "hydro", binaries: ["pluto"]),
        .init(id: "Castro", kind: "hydro", binaries: ["Castro1d.ex", "Castro2d.gnu.ex", "Castro3d.gnu.ex"]),
    ]

    static func sysctl(_ key: String) -> String {
        var n = 0
        guard sysctlbyname(key, nil, &n, nil, 0) == 0, n > 0 else { return "" }
        var b = [CChar](repeating: 0, count: n)
        sysctlbyname(key, &b, &n, nil, 0)
        return String(cString: b)
    }

    static var thisMac: Machine {
        let p = ProcessInfo.processInfo
        return .init(id: "local", name: "This Mac",
                     detail: "\(sysctl("machdep.cpu.brand_string")), \(p.processorCount) cores, \(p.physicalMemory >> 30) GB", symbol: "laptopcomputer")
    }

    /// Host names from the SSH config. Wildcards and code hosting are left out.
    static var sshHosts: [Machine] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ssh/config")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [Machine] = []
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.lowercased().hasPrefix("host ") else { continue }
            for host in line.dropFirst(5).split(separator: " ").map(String.init) {
                if host.contains("*") || host.contains("github") || host.contains("gitlab") { continue }
                var m = Machine(id: host, name: host, detail: "In your SSH config", symbol: "server.rack")
                // Show a known centre once, under its own name.
                if let c = centres.first(where: { host.lowercased().contains($0.id) }) {
                    m = Machine(id: c.id, name: c.name, detail: c.detail + ", in your SSH config", symbol: c.symbol)
                }
                if !out.contains(where: { $0.id == m.id }) { out.append(m) }
            }
        }
        return out
    }

    static let centres: [Machine] = [
        .init(id: "perlmutter", name: "Perlmutter", detail: "NERSC", symbol: "server.rack"),
        .init(id: "s3df", name: "S3DF", detail: "SLAC", symbol: "server.rack"),
        .init(id: "savio", name: "Savio", detail: "UC Berkeley", symbol: "server.rack"),
        .init(id: "frontier", name: "Frontier", detail: "Oak Ridge", symbol: "server.rack"),
    ]

    /// OSIRIS is built separately for each number of dimensions.
    static func osirisBuilds() -> OsirisRun.Builds {
        var out: OsirisRun.Builds = [:]
        for d in 1...3 { if let p = find(["osiris-\(d)D.e"]) { out[d] = URL(filePath: p) } }
        return out
    }

    /// The folder OSIRIS was built in, when the source is still there.
    static func osirisSource() -> URL? {
        osirisBuilds().values.map { $0.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent() }
            .first { FileManager.default.fileExists(atPath: $0.appending(path: "configure").path) && FileManager.default.fileExists(atPath: $0.appending(path: "source").path) }
    }

    static func find(_ names: [String]) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", home + "/bin", home + "/.local/bin"]
        // Source builds usually sit in a home folder with their own bin directory.
        for d in (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [] where !d.hasPrefix(".") && !["Library", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music"].contains(d) {
            dirs.append("\(home)/\(d)/bin")
        }
        for d in dirs { for n in names where FileManager.default.isExecutableFile(atPath: "\(d)/\(n)") { return "\(d)/\(n)" } }
        return nil
    }
}
