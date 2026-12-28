import SwiftUI
import PlasmaCore

/// Four sizes only: 34, 20, 13, 11. The system font for titles and controls,
/// Computer Modern for equations and the opening, monospace for deck text.
enum Theme {
    /// Comes from PRODUCT_NAME in project.yml.
    static let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Coupler"

    static let display = Font.system(size: 34, weight: .medium)
    static let title = Font.system(size: 20, weight: .medium)
    static let body = Font.system(size: 13)
    static let label = Font.system(size: 11)
    static let deck = Font.system(size: 13, design: .monospaced)

    static let ink = Color(red: 0.93, green: 0.92, blue: 0.90)
    static let dim = Color(white: 0.58)
    /// Charcoal rather than black, so that plots, which are black, sit in it like a screen.
    static let back = Color(white: 0.047)
    static let panel = Color(white: 0.075)
    static let raised = Color(white: 0.11)
    /// The hairline around panels and cards.
    static let edge = Color.white.opacity(0.09)
}

extension CodeKind {
    var color: Color { self == .pic ? Color(red: 1, green: 0.69, blue: 0.13) : Color(red: 0.36, green: 0.64, blue: 0.94) }
    var name: String { self == .pic ? "Particle-in-cell" : "Hydrodynamics" }
    var short: String { self == .pic ? "PIC" : "Hydro" }

    /// Colour stops sampled from the Oppenheimer stills on the board: fire for PIC, deep water for hydro.
    var ramp: [SIMD3<Float>] {
        self == .pic
            ? [[0.10, 0.05, 0.02], [0.41, 0.07, 0.02], [0.71, 0.26, 0.02], [0.91, 0.55, 0.06], [0.95, 0.80, 0.45], [1, 0.95, 0.83]]
            : [[0.02, 0.06, 0.12], [0.03, 0.16, 0.34], [0.04, 0.27, 0.52], [0.15, 0.47, 0.72], [0.50, 0.75, 0.86], [0.92, 0.97, 0.98]]
    }
}

struct Panel: ViewModifier {
    var radius: CGFloat = 18
    func body(content: Content) -> some View {
        content.background(Theme.panel, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.edge).allowsHitTesting(false) }
    }
}
extension View { func panel(_ r: CGFloat = 18) -> some View { modifier(Panel(radius: r)) } }

/// The one filled button on a screen. Solid, so it stays readable when the window is inactive.
struct PrimaryButton: ButtonStyle {
    var color = Theme.ink
    var large = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
            .padding(.horizontal, large ? 20 : 14).frame(height: large ? 38 : 30)
            .background(LinearGradient(colors: [color, color.mix(with: .black, by: 0.25)], startPoint: .top, endPoint: .bottom).opacity(configuration.isPressed ? 0.75 : 1), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.5).allowsHitTesting(false) }
            .contentShape(.capsule)
    }
}
