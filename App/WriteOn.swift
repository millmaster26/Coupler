import SwiftUI
import CoreText

/// Text that draws itself the way Manim's Write does: each glyph is outlined, then filled.
struct WriteOn: View {
    var text: String
    var size: CGFloat
    var color: Color = Theme.ink
    var math = false
    var stagger = 0.05
    @State private var start = Date.now
    @State private var finished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let glyphs = Self.layout(text, size: size, math: math)
        let total = Double(glyphs.paths.count) * stagger + 0.7
        TimelineView(.animation(paused: finished)) { ctx in
            Canvas { g, canvas in
                let t = finished || reduceMotion ? .infinity : ctx.date.timeIntervalSince(start)
                g.translateBy(x: 1, y: glyphs.ascent)
                g.scaleBy(x: 1, y: -1)
                for (i, p) in glyphs.paths.enumerated() {
                    let u = max(0, min(1, (t - Double(i) * stagger) / 0.7))
                    if u <= 0 { continue }
                    if u < 1 { g.stroke(p.trimmedPath(from: 0, to: min(1, u * 1.6)), with: .color(color), lineWidth: 0.8) }
                    let fill = max(0, (u - 0.5) * 2)
                    if fill > 0 { g.fill(p, with: .color(color.opacity(fill))) }
                }
            }
        }
        .frame(width: glyphs.width + 2, height: glyphs.ascent + glyphs.descent)
        .task(id: text) {
            start = .now; finished = false
            try? await Task.sleep(for: .seconds(total + 0.1))
            if !Task.isCancelled { finished = true }
        }
        .accessibilityElement()
        .accessibilityLabel(text)
    }

    static func layout(_ text: String, size: CGFloat, math: Bool) -> (paths: [Path], width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        let main = CTFontCreateWithName((math ? "KaTeX_Main-Regular" : "KaTeX_Main-Bold") as CFString, size, nil)
        let italic = CTFontCreateWithName("KaTeX_Math-Italic" as CFString, size, nil)
        let s = NSMutableAttributedString()
        for ch in text {
            let greek = ch.unicodeScalars.first.map { (0x3B1...0x3C9).contains($0.value) } ?? false
            let isMath = math && ((ch.isLetter && ch.isASCII) || greek)
            s.append(NSAttributedString(string: String(ch), attributes: [.init(kCTFontAttributeName as String): isMath ? italic : main]))
        }
        let line = CTLineCreateWithAttributedString(s)
        var a: CGFloat = 0, d: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &a, &d, nil)
        var out: [Path] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            var g = [CGGlyph](repeating: 0, count: n), p = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(), &g); CTRunGetPositions(run, CFRange(), &p)
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            for i in 0..<n {
                var t = CGAffineTransform(translationX: p[i].x, y: p[i].y)
                if let path = CTFontCreatePathForGlyph(font, g[i], &t) { out.append(Path(path)) }
            }
        }
        return (out, width, a, d)
    }
}
