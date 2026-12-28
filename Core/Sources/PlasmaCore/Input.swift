import Foundation

/// The input of a simulation: a deck for a built-in solver, or one for OSIRIS.
public enum Input: Codable, Sendable {
    case builtIn(Deck), osiris(OsirisDeck)

    public var kind: CodeKind { if case .builtIn(let d) = self { d.kind } else { .pic } }
    /// Nil for the built-in solvers.
    public var code: String? { if case .osiris = self { "OSIRIS" } else { nil } }
    public var text: String { switch self { case .builtIn(let d): d.text; case .osiris(let d): d.text } }
    /// Two inputs with the same signature give the same run.
    public var signature: String { switch self { case .builtIn(let d): d.text; case .osiris(let d): d.signature } }
    public var endTime: Double { switch self { case .builtIn(let d): d["t_end"]; case .osiris(let d): d.endTime } }
    /// Nil for a deck opened from a file.
    public var title: String? { switch self { case .builtIn(let d): d.problem.title; case .osiris(let d): d.template?.title } }
    public var params: [Param] { switch self { case .builtIn(let d): Deck.params(d.problem); case .osiris(let d): d.params } }
    public subscript(_ key: String) -> Double { switch self { case .builtIn(let d): d[key]; case .osiris(let d): d[key] } }

    public func setting(_ key: String, _ v: Double) -> Input {
        switch self {
        case .builtIn(var d): d.values[key] = v; return .builtIn(d)
        case .osiris(let d): return .osiris(d.setting(key, v))
        }
    }
    public func replacing(_ text: String) throws -> Input {
        switch self {
        case .builtIn(let d): .builtIn(try Deck.parse(text, kind: d.kind))
        case .osiris(let d): .osiris(try OsirisDeck(text: text, template: d.template))
        }
    }
    /// Plots to start with. Empty when they depend on what the deck writes.
    public var firstPlots: [PlotSpec] {
        switch self {
        case .builtIn(let d): PlotSpec.first(for: d.problem)
        case .osiris(let d): d.template?.plots ?? []
        }
    }
    /// The ready-made problems for the same code.
    public var templates: [Input] {
        switch self {
        case .builtIn(let d): Problem.all(d.kind).map { .builtIn(Deck($0)) }
        case .osiris: OsirisDeck.Template.allCases.map { .osiris(OsirisDeck($0)) }
        }
    }
}
