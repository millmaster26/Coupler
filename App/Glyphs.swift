import SwiftUI
import CoreText
import PlasmaCore

/// Draws fields as a matrix of digits. Each cell picks a character by brightness and a colour from
/// the code's ramp, then copies it from a pre-rendered atlas into one bitmap.
final class GlyphAtlas {
    static let ramp = Array(" .:-~17354260988")
    static let shared = GlyphAtlas(cw: 7, ch: 10)
    static let small = GlyphAtlas(cw: 5, ch: 7)
    let w: Int, h: Int                 // cell size in pixels, at 2x
    let points: CGSize
    private(set) var masks: [[UInt8]] = []

    init(cw: Int, ch: Int) {
        w = cw * 2; h = ch * 2; points = CGSize(width: cw, height: ch)
        let font = CTFontCreateUIFontForLanguage(.userFixedPitch, CGFloat(ch) * 2 * 0.92, nil)!
        for c in Self.ramp {
            var buf = [UInt8](repeating: 0, count: w * h)
            buf.withUnsafeMutableBytes { p in
                let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                let s = NSAttributedString(string: String(c), attributes: [
                    .init(kCTFontAttributeName as String): font,
                    .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)])
                let line = CTLineCreateWithAttributedString(s)
                let width = CTLineGetTypographicBounds(line, nil, nil, nil)
                ctx.textPosition = CGPoint(x: (Double(w) - width) / 2, y: Double(h) * 0.2)
                CTLineDraw(line, ctx)
            }
            masks.append(buf)
        }
    }

    /// `cell` returns brightness 0...1 and which palette to use, for a column and a row counted from the top.
    func render(cols: Int, rows: Int, cell: (Int, Int) -> (Float, CodeKind)) -> CGImage? {
        guard cols > 0, rows > 0 else { return nil }
        let W = cols * w, H = rows * h
        let luts = [CodeKind.pic: Self.lut(.pic), .hydro: Self.lut(.hydro)]
        let pic = luts[.pic]!, hydro = luts[.hydro]!
        let count = Self.ramp.count
        let bytes = UnsafeMutablePointer<UInt32>.allocate(capacity: W * H)
        bytes.initialize(repeating: 0xFF00_0000, count: W * H)
        for r in 0..<rows { for c in 0..<cols {
            let (v, kind) = cell(c, r)
            let u = max(0, min(1, v)), g = min(count - 1, Int(u * Float(count)))
            if g == 0 { continue }
            let color = (kind == .pic ? pic : hydro)[Int(u * 255)]
            masks[g].withUnsafeBufferPointer { m in
                for y in 0..<h {
                    let dst = bytes + (r * h + y) * W + c * w
                    for x in 0..<w {
                        let a = UInt32(m[y * w + x])
                        if a == 0 { continue }
                        let R = ((color & 0xFF) * a) >> 8, G = (((color >> 8) & 0xFF) * a) >> 8, B = (((color >> 16) & 0xFF) * a) >> 8
                        dst[x] = 0xFF00_0000 | B << 16 | G << 8 | R
                    }
                }
            }
        } }
        // The image owns the pixels and frees them when it goes away.
        let data = Data(bytesNoCopy: bytes, count: W * H * 4, deallocator: .custom { p, _ in p.deallocate() })
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static var cache: [CodeKind: [UInt32]] = [:]
    static func lut(_ k: CodeKind) -> [UInt32] {
        if let c = cache[k] { return c }
        let s = k.ramp
        let t = (0..<256).map { i -> UInt32 in
            let u = Float(i) / 255 * Float(s.count - 1), a = min(s.count - 2, Int(u))
            let c = s[a] + (s[a + 1] - s[a]) * (u - Float(a))
            return UInt32(c.x * 255) | UInt32(c.y * 255) << 8 | UInt32(c.z * 255) << 16
        }
        cache[k] = t
        return t
    }
}

extension ByteMap {
    /// Bilinear sample. x and y run 0...1 with y pointing up.
    @inline(__always) func sample(_ x: Float, _ y: Float) -> Float {
        let fx = max(0, min(Float(nx - 1), x * Float(nx) - 0.5)), fy = max(0, min(Float(ny - 1), y * Float(ny) - 0.5))
        let i = Int(fx), j = Int(fy), a = fx - Float(i), b = fy - Float(j)
        let i1 = min(i + 1, nx - 1), j1 = min(j + 1, ny - 1)
        return data.withUnsafeBytes { p in
            let q = p.bindMemory(to: UInt8.self)
            let lo = Float(q[j * nx + i]) * (1 - a) + Float(q[j * nx + i1]) * a
            let hi = Float(q[j1 * nx + i]) * (1 - a) + Float(q[j1 * nx + i1]) * a
            return (lo * (1 - b) + hi * b) / 255
        }
    }
}

/// Repeatable per-cell noise in 0...1.
@inline(__always) func hash(_ a: Int, _ b: Int) -> Float {
    var h = UInt32(truncatingIfNeeded: a &* 374_761_393 &+ b &* 668_265_263)
    h = (h ^ (h >> 13)) &* 1_274_126_177
    return Float((h ^ (h >> 16)) & 0xFFFF) / 65535
}

struct GlyphImage: View {
    var map: ByteMap?
    var kind: CodeKind
    var small = false
    /// 0...1. Cells switch on in a random order as this rises.
    var reveal: Float = 1
    var brightness: Float = 1

    var body: some View {
        GeometryReader { geo in
            let atlas = small ? GlyphAtlas.small : GlyphAtlas.shared
            let cols = Int(geo.size.width / atlas.points.width), rows = Int(geo.size.height / atlas.points.height)
            if let map, let img = atlas.render(cols: cols, rows: rows, cell: { c, r in
                if reveal < 1, hash(c, r) > reveal { return (0, kind) }
                return (map.sample((Float(c) + 0.5) / Float(cols), 1 - (Float(r) + 0.5) / Float(rows)) * brightness, kind)
            }) {
                Image(decorative: img, scale: 2).resizable().frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }
}
