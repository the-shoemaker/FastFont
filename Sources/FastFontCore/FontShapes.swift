import Accelerate
import CoreGraphics
import CoreText
import Foundation

/// Draws a font's letters the way they are cut out of pictures, so that both can be compared.
public enum FontShapes {
    /// The letters that say most about a font.
    public static let letters: [Character] = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789&!?@#$%€")
    public static let place: [Character: Int] = Dictionary(uniqueKeysWithValues: letters.enumerated().map { ($1, $0) })
    static let em = 128.0
    private static let gray = CGColorSpaceCreateDeviceGray()

    public struct Drawn: Sendable {
        public let shape: GlyphShape
        /// In parts of the font's size, from the baseline up.
        public let left, bottom, width, height: Double
        /// How far the next letter starts from this one.
        public var advance = 0.0
    }

    public static func glyph(_ font: CTFont, _ c: Character) -> CGGlyph? {
        let u = Array(String(c).utf16); var g = [CGGlyph](repeating: 0, count: u.count)
        return CTFontGetGlyphsForCharacters(font, u, &g, u.count) && g[0] != 0 ? g[0] : nil
    }
    /// `font` has to be `em` big.
    public static func draw(_ font: CTFont, _ c: Character) -> Drawn? {
        guard var g = glyph(font, c), let path = CTFontCreatePathForGlyph(font, g, nil), var d = draw(path, letters: 1) else { return nil }
        d.advance = CTFontGetAdvancesForGlyphs(font, .horizontal, &g, nil, 1) / em
        return d
    }
    /// The outline of every letter of a text as the font sets it, with its own spacing. Nothing if a letter is missing.
    static func outlines(_ font: CTFont, _ text: String) -> [CGPath]? {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font])), name = CTFontCopyPostScriptName(font)
        var all = [CGMutablePath?](repeating: nil, count: text.utf16.count)
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run); var glyphs = [CGGlyph](repeating: 0, count: n), spots = [CGPoint](repeating: .zero, count: n), places = [CFIndex](repeating: 0, count: n)
            CTRunGetGlyphs(run, CFRange(), &glyphs); CTRunGetPositions(run, CFRange(), &spots); CTRunGetStringIndices(run, CFRange(), &places)
            let own = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            // A letter from another font would say something wrong about this one.
            guard CTFontCopyPostScriptName(own) == name, !glyphs.contains(0) else { return nil }
            for i in 0..<n { if let one = CTFontCreatePathForGlyph(own, glyphs[i], nil) { let p = all[places[i]] ?? CGMutablePath(); p.addPath(one, transform: CGAffineTransform(translationX: spots[i].x, y: spots[i].y)); all[places[i]] = p } }
        }
        return text.indices.map { all[text.utf16.distance(from: text.startIndex, to: $0)] ?? CGMutablePath() }
    }
    static func draw(_ path: CGPath, letters: Int) -> Drawn? {
        let b = path.boundingBoxOfPath
        guard !b.isNull, b.width > 0.5, b.height > 0.5, b.width < 4000, b.height < 1000 else { return nil }
        let x = b.minX.rounded(.down) - 1, y = b.minY.rounded(.down) - 1, w = Int((b.maxX - x).rounded(.up)) + 1, h = Int((b.maxY - y).rounded(.up)) + 1
        var bytes = [UInt8](repeating: 0, count: w * h), across = [UInt8](repeating: 0, count: w), y0 = h, y1 = -1
        bytes.withUnsafeMutableBufferPointer { d in
            guard let c = CGContext(data: d.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.translateBy(x: -x, y: -y); c.setFillColor(gray: 1, alpha: 1); c.addPath(path); c.fillPath()
            // Where the letter really is, by the most ink in every row and column.
            across.withUnsafeMutableBufferPointer { across in
                for j in 0..<h {
                    let line = d.baseAddress! + j * w; var most: UInt8 = 0
                    for i in 0..<w { let v = line[i]; most = max(most, v); across[i] = max(across[i], v) }
                    if most > 127 { y0 = min(y0, j); y1 = j }
                }
            }
        }
        guard let x0 = across.firstIndex(where: { $0 > 127 }), let x1 = across.lastIndex(where: { $0 > 127 }), y1 >= y0 else { return nil }
        var ink = [Float](repeating: 0, count: w * h); vDSP.convertElements(of: bytes, to: &ink); vDSP.multiply(1 / 255, ink, result: &ink)
        let shape = GlyphShape(ink, width: w, box: (x0, y0, x1 - x0 + 1, y1 - y0 + 1), letters: letters)
        return Drawn(shape: shape, left: b.minX / em, bottom: b.minY / em, width: b.width / em, height: b.height / em)
    }
}
