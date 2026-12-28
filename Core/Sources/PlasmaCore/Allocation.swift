import Foundation

/// One project's node hours, as NERSC's `iris` command prints them.
public struct Allocation: Identifiable, Equatable, Codable, Sendable {
    public var project: String
    public var myUsed: Double, myLimit: Double, used: Double, limit: Double
    public var id: String { project }
    public var myLeft: Double { myLimit - myUsed }
    public var left: Double { limit - used }
    /// What can still be charged: a job stops at whichever limit comes first.
    public var usable: Double { min(myLeft, left) }

    public static let command = "bash -lc iris"

    /// Finds the table by its column names, so extra lines and a changed column order do no harm.
    /// Returns nil when there is no table, which is different from a table with no projects.
    public static func parse(_ text: String) -> [Allocation]? {
        let lines = text.components(separatedBy: .newlines).map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        guard let head = lines.firstIndex(where: { $0.first == "Project" }) else { return nil }
        let names = lines[head]
        guard let a = names.firstIndex(of: "Used(user)"), let b = names.firstIndex(of: "Allocated(user)"),
              let c = names.firstIndex(of: "Used"), let d = names.firstIndex(of: "Allocated") else { return nil }
        return lines[(head + 1)...].compactMap { w in
            guard w.count == names.count else { return nil }
            func n(_ i: Int) -> Double? { Double(w[i].replacingOccurrences(of: ",", with: "")) }
            guard let mu = n(a), let ml = n(b), let u = n(c), let l = n(d) else { return nil }
            // Trailing asterisks mark a negative balance. The numbers already say that.
            let name = String(w[0].reversed().drop { $0 == "*" }.reversed())
            return name.isEmpty ? nil : Allocation(project: name, myUsed: mu, myLimit: ml, used: u, limit: l)
        }
    }
}
