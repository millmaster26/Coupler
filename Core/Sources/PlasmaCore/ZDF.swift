import Foundation

/// Reads one grid from a ZDF file, the simple binary format OSIRIS can write.
/// Written from the format description in the OSIRIS source (source/zdf).
public struct ZDFGrid: Sendable {
    public struct Axis: Sendable, Equatable { public var name: String; public var min: Double; public var max: Double }
    public var name = "", label = ""
    public var nx: [Int] = []
    public var axes: [Axis] = []
    public var iteration = 0, time = 0.0
    /// The first axis varies fastest.
    public var values: [Double] = []

    public enum Failure: Error { case notZDF, truncated, unsupported }

    /// Nil for files that hold particles or tracks instead of a grid.
    public init?(_ url: URL) throws { try self.init(data: Data(contentsOf: url)) }

    public init?(data: Data) throws {
        var r = Reader(data: data)
        guard try r.bytes(4) == Data("ZDF1".utf8) else { throw Failure.notZDF }
        var type = 0
        while r.at < data.count {
            let tag = try r.u32(), record = try r.string(), length = try r.count64()
            let start = r.at, version = tag & 0xffff
            guard length <= data.count - start else { throw Failure.truncated }
            switch tag >> 16 {
            case 0x20: iteration = try r.i32(); time = try r.f64()
            case 0x21:
                name = record
                let dims = try r.u32()
                guard (1...3).contains(dims) else { throw Failure.unsupported }
                nx = try (0..<dims).map { _ in try r.count64() }
                label = try r.string(); _ = try r.string()
                if try r.i32() != 0 {
                    for i in 0..<dims {
                        let n = version > 0 ? try r.string() : "x\(i + 1)"
                        _ = try r.i32()
                        axes.append(Axis(name: n, min: try r.f64(), max: try r.f64()))
                        _ = try r.string(); _ = try r.string()
                    }
                } else { axes = nx.enumerated().map { Axis(name: "x\($0 + 1)", min: 0, max: Double($1)) } }
            case 0x10, 0x11:   // a whole dataset, or the start of one written in chunks
                let chunked = tag >> 16 == 0x11
                if chunked || version >= 1 { _ = try r.u32() }
                type = try r.i32()
                let dims = try r.u32()
                guard dims == nx.count, try (0..<dims).map({ _ in try r.count64() }) == nx else { throw Failure.unsupported }
                let total = try Self.size(nx, limit: data.count * 64)
                values = [Double](repeating: 0, count: total)
                if !chunked { values = try r.numbers(total, type) }
            case 0x12:
                guard !values.isEmpty else { throw Failure.unsupported }
                _ = try r.u32()
                let n = try nx.map { _ in try r.count64() }, from = try nx.map { _ in try r.count64() }
                for _ in nx { _ = try r.count64() }
                guard zip(n, zip(from, nx)).allSatisfy({ $0 <= $1.1 && $1.0 <= $1.1 - $0 }) else { throw Failure.unsupported }
                let part = try r.numbers(try Self.size(n, limit: data.count), type)
                if n == nx { values = part; break }
                let row = n[0], ny = n.count > 1 ? n[1] : 1, nz = n.count > 2 ? n[2] : 1
                for k in 0..<nz { for j in 0..<ny {
                    let y = j + (n.count > 1 ? from[1] : 0), z = k + (n.count > 2 ? from[2] : 0)
                    let to = from[0] + nx[0] * (y + (n.count > 1 ? nx[1] : 1) * z), src = row * (j + ny * k)
                    for i in 0..<row { values[to + i] = part[src + i] }
                } }
            default: break
            }
            r.at = start + length
        }
        if nx.isEmpty || values.isEmpty { return nil }
    }

    private static func size(_ n: [Int], limit: Int) throws -> Int {
        var t = 1
        for v in n {
            let (p, over) = t.multipliedReportingOverflow(by: v)
            guard !over, p <= limit else { throw Failure.truncated }
            t = p
        }
        return t
    }

    private struct Reader {
        let data: Data
        var at = 0
        init(data: Data) { self.data = data.startIndex == 0 ? data : Data(data) }

        mutating func bytes(_ n: Int) throws -> Data {
            guard n >= 0, n <= data.count - at else { throw Failure.truncated }
            defer { at += n }
            return data.subdata(in: at..<at + n)
        }
        mutating func load<T>(_ t: T.Type) throws -> T {
            let n = MemoryLayout<T>.size
            guard n <= data.count - at else { throw Failure.truncated }
            defer { at += n }
            return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: t) }
        }
        mutating func u32() throws -> Int { Int(try load(UInt32.self)) }
        mutating func i32() throws -> Int { Int(try load(Int32.self)) }
        mutating func f64() throws -> Double { try load(Double.self) }
        mutating func count64() throws -> Int {
            guard let v = Int(exactly: try load(UInt64.self)) else { throw Failure.truncated }
            return v
        }
        mutating func string() throws -> String {
            let n = try u32()
            let s = String(decoding: try bytes(n), as: UTF8.self)
            _ = try bytes((4 - n % 4) % 4)
            return s
        }
        mutating func numbers(_ n: Int, _ type: Int) throws -> [Double] {
            func all<T>(_ t: T.Type, _ f: (T) -> Double) throws -> [Double] {
                let w = MemoryLayout<T>.size, from = at
                guard n <= (data.count - at) / w else { throw Failure.truncated }
                at += n * w
                return data.withUnsafeBytes { p in (0..<n).map { f(p.loadUnaligned(fromByteOffset: from + $0 * w, as: t)) } }
            }
            switch type {
            case 3: return try all(UInt32.self) { Double($0) }
            case 5: return try all(Int32.self) { Double($0) }
            case 7: return try all(Int64.self) { Double($0) }
            case 8: return try all(UInt64.self) { Double($0) }
            case 9: return try all(Float.self) { Double($0) }
            case 10: return try all(Double.self) { $0 }
            default: throw Failure.unsupported
            }
        }
    }
}

extension ZDFGrid {
    /// One quantity from a file of particles, such as "ene". Nil when the file has no such quantity.
    static func particles(_ data: Data, _ wanted: String) throws -> [Double]? {
        var r = Reader(data: data)
        guard try r.bytes(4) == Data("ZDF1".utf8) else { throw Failure.notZDF }
        var id: Int?, type = 0, out: [Double] = []
        while r.at < data.count {
            let tag = try r.u32(), record = try r.string(), length = try r.count64(), start = r.at
            guard length <= data.count - start else { throw Failure.truncated }
            switch tag >> 16 {
            case 0x10 where record == wanted, 0x11 where record == wanted:
                let chunked = tag >> 16 == 0x11
                var n = 0
                if chunked || tag & 0xffff >= 1 { n = try r.u32() }
                type = try r.i32()
                guard try r.u32() == 1 else { throw Failure.unsupported }
                let total = try r.count64()
                guard total <= data.count else { throw Failure.truncated }
                if chunked { id = n; out = [Double](repeating: 0, count: total) } else { return try r.numbers(total, type) }
            case 0x12:
                guard let id, try r.u32() == id else { break }
                let n = try r.count64(), from = try r.count64(); _ = try r.count64()
                guard n <= out.count, from <= out.count - n else { throw Failure.unsupported }
                let part = try r.numbers(n, type)
                out.replaceSubrange(from..<from + n, with: part)
            default: break
            }
            r.at = start + length
        }
        return id == nil ? nil : out
    }
}
