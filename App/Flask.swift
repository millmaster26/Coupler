import SwiftUI
import PlasmaCore

/// Run progress as a laboratory flask that fills up.
struct Flask: View {
    var level: Double
    var color: Color
    var bubbling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !bubbling || reduceMotion)) { ctx in
            Canvas { g, size in
                let t = ctx.date.timeIntervalSinceReferenceDate, w = size.width, h = size.height
                let line = max(1.25, h / 26), glass = Self.outline(in: CGRect(x: line, y: line, width: w - 2 * line, height: h - 2 * line))
                var inside = g
                inside.clip(to: glass)
                // The glass narrows upwards, so the surface follows the volume and not the height.
                let top = h * (1 - Self.height(volume: level) * 0.93) - line
                if level > 0 {
                    var liquid = Path()
                    liquid.move(to: CGPoint(x: 0, y: h))
                    for i in 0...24 {
                        let x = Double(i) / 24
                        let wave = bubbling && !reduceMotion ? h * 0.02 * sin(x * 9 + t * 5) : 0
                        liquid.addLine(to: CGPoint(x: x * w, y: top + wave))
                    }
                    liquid.addLine(to: CGPoint(x: w, y: h)); liquid.closeSubpath()
                    inside.fill(liquid, with: .color(color))
                    if bubbling && !reduceMotion {
                        for i in 0..<6 {
                            let k = Double(hash(i, 3)), u = (t * (0.5 + 0.4 * k) + k * 7).truncatingRemainder(dividingBy: 1)
                            let r = h * 0.035 * (0.6 + k), x = w * (0.25 + 0.5 * Double(hash(i, 11))), y = h - line - u * (h - line - top)
                            inside.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.black.opacity(0.35 * (1 - u))))
                        }
                    }
                }
                g.stroke(glass, with: .color(Theme.ink), style: .init(lineWidth: line, lineJoin: .round))
                var lip = Path()
                lip.move(to: CGPoint(x: w * 0.30, y: line)); lip.addLine(to: CGPoint(x: w * 0.70, y: line))
                g.stroke(lip, with: .color(Theme.ink), style: .init(lineWidth: line * 1.6, lineCap: .round))
            }
        }
        .aspectRatio(0.82, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private static let neck = 0.36

    /// Height of the surface for a given volume, with the glass as a cone under a narrow neck.
    static func height(volume: Double) -> Double {
        let v = max(0, min(1, volume)), n = 48
        func width(_ y: Double) -> Double { y > 1 - neck ? 0.26 : 1 - 0.74 * y / (1 - neck) }
        let parts = (0..<n).map { width((Double($0) + 0.5) / Double(n)) * width((Double($0) + 0.5) / Double(n)) }, all = parts.reduce(0, +)
        var sum = 0.0
        for (i, p) in parts.enumerated() {
            if sum + p >= v * all { return (Double(i) + (v * all - sum) / p) / Double(n) }
            sum += p
        }
        return 1
    }

    static func outline(in r: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var s = Path()
        s.move(to: p(0.37, 0)); s.addLine(to: p(0.37, neck))
        s.addLine(to: p(0.03, 0.88)); s.addQuadCurve(to: p(0.12, 1), control: p(-0.02, 1))
        s.addLine(to: p(0.88, 1)); s.addQuadCurve(to: p(0.97, 0.88), control: p(1.02, 1))
        s.addLine(to: p(0.63, neck)); s.addLine(to: p(0.63, 0)); s.closeSubpath()
        return s
    }
}
