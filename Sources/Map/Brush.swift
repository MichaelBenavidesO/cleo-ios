import Foundation
import CoreGraphics
import CoreText

/// Un color 0xAARRGGBB, como en la app de Android.
typealias Tint = UInt32

/// Las letras de Cleo (Hanken Grotesk, OFL 1.1). Se cargan del archivo y no por su nombre: las tres comparten el mismo.
enum DashLetters {
    enum Weight: Int { case plain = 400, medium = 500, bold = 600 }

    /// Carpeta de las fuentes fuera de la app (la herramienta de vista previa).
    static var folder: URL?
    private static let lock = NSLock()
    private static var loaded: [Int: CGFont] = [:]
    private static var fonts: [String: CTFont] = [:]

    static func font(_ size: CGFloat, _ weight: Weight = .bold) -> CTFont {
        lock.lock(); defer { lock.unlock() }
        let key = "\(weight.rawValue)-\(size)"
        if let f = fonts[key] { return f }
        let name = "hanken_grotesk_\(weight.rawValue)"
        if loaded[weight.rawValue] == nil,
           let url = folder?.appendingPathComponent(name + ".ttf") ?? Bundle.main.url(forResource: name, withExtension: "ttf"),
           let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider) {
            loaded[weight.rawValue] = font
        }
        let made: CTFont
        if let g = loaded[weight.rawValue] {
            made = CTFontCreateWithGraphicsFont(g, size, nil, nil)
        } else {
            made = CTFontCreateUIFontForLanguage(weight == .plain ? .system : .emphasizedSystem, size, nil)
                ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        }
        fonts[key] = made
        return made
    }
}

/// Un texto ya convertido en figura: dibujarlo muchas veces cuesta poco y el halo queda limpio.
final class Lettering {
    let path: CGPath
    let width: CGFloat

    private static let lock = NSLock()
    private static var kept: [String: Lettering] = [:]

    static func of(_ text: String, _ size: CGFloat, _ weight: DashLetters.Weight = .bold) -> Lettering {
        let key = "\(size)|\(weight.rawValue)|\(text)"
        lock.lock()
        let known = kept[key]
        lock.unlock()
        if let k = known { return k }
        let made = Lettering(text, DashLetters.font(size, weight))
        lock.lock()
        if kept.count > 400 { kept.removeAll() }
        kept[key] = made
        lock.unlock()
        return made
    }

    private init(_ text: String, _ font: CTFont) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        let all = CGMutablePath()
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &places)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            // Si a la fuente le falta una letra, CoreText usa otra para ese pedazo.
            let used = attributes[kCTFontAttributeName as String].map { $0 as! CTFont } ?? font
            for i in 0..<count {
                // La y va hacia abajo, como en toda la imagen.
                var move = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: places[i].x, ty: -places[i].y)
                if let glyph = CTFontCreatePathForGlyph(used, glyphs[i], &move) { all.addPath(glyph) }
            }
        }
        path = all
        width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}

/// Lo que el dibujo de Android llama Canvas y Paint, sobre CoreGraphics, con el origen arriba a la izquierda.
struct Brush {
    let ctx: CGContext

    private static let space = CGColorSpaceCreateDeviceRGB()

    static func color(_ t: Tint) -> CGColor {
        CGColor(colorSpace: space, components: [
            CGFloat((t >> 16) & 0xFF) / 255, CGFloat((t >> 8) & 0xFF) / 255, CGFloat(t & 0xFF) / 255, CGFloat(t >> 24) / 255,
        ]) ?? CGColor(gray: 0, alpha: 1)
    }

    func fill(_ path: CGPath, _ tint: Tint, evenOdd: Bool = false) {
        ctx.setFillColor(Self.color(tint))
        ctx.addPath(path)
        ctx.fillPath(using: evenOdd ? .evenOdd : .winding)
    }

    func fill(_ rect: CGRect, _ tint: Tint) {
        ctx.setFillColor(Self.color(tint))
        ctx.fill(rect)
    }

    func stroke(_ path: CGPath, _ tint: Tint, _ width: CGFloat, cap: CGLineCap = .round) {
        ctx.setStrokeColor(Self.color(tint))
        ctx.setLineWidth(width)
        ctx.setLineCap(cap)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
    }

    func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ tint: Tint) {
        ctx.setFillColor(Self.color(tint))
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ tint: Tint, _ width: CGFloat) {
        stroke(CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil), tint, width)
    }

    func round(_ rect: CGRect, _ r: CGFloat, _ tint: Tint) {
        fill(Self.rounded(rect, r), tint)
    }

    func line(_ tint: Tint, _ width: CGFloat, _ p: CGFloat...) { stroke(Self.path(p), tint, width) }
    func shape(_ tint: Tint, _ p: CGFloat...) { fill(Self.path(p, close: true), tint) }

    enum Align { case left, centre }

    /// Texto con su línea base en `y`; con `halo`, rodeado de ese color.
    func text(_ words: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ tint: Tint, align: Align = .centre,
              halo: Tint? = nil, weight: DashLetters.Weight = .bold) {
        let letters = Lettering.of(words, size, weight)
        ctx.saveGState()
        ctx.translateBy(x: align == .centre ? x - letters.width / 2 : x, y: y)
        if let halo = halo { stroke(letters.path, halo, 5) }
        fill(letters.path, tint)
        ctx.restoreGState()
    }

    static func width(_ words: String, _ size: CGFloat, _ weight: DashLetters.Weight = .bold) -> CGFloat {
        Lettering.of(words, size, weight).width
    }

    /// El texto recortado con "…" para que quepa en `most`.
    static func fitted(_ words: String, _ size: CGFloat, _ most: CGFloat) -> String {
        let clean = words.trimmingCharacters(in: .whitespaces)
        if width(clean, size) <= most { return clean }
        let font = DashLetters.font(size)
        var kept = clean
        while !kept.isEmpty {
            kept.removeLast()
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: kept.trimmingCharacters(in: .whitespaces) + "…", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            if CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) <= most { break }
        }
        return kept.trimmingCharacters(in: .whitespaces) + "…"
    }

    static func rounded(_ rect: CGRect, _ r: CGFloat) -> CGPath {
        let most = min(r, min(rect.width, rect.height) / 2)
        return CGPath(roundedRect: rect, cornerWidth: most, cornerHeight: most, transform: nil)
    }

    static func path(_ p: [CGFloat], close: Bool = false) -> CGPath {
        let path = CGMutablePath()
        for i in stride(from: 0, to: p.count - 1, by: 2) {
            let at = CGPoint(x: p[i], y: p[i + 1])
            if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
        }
        if close { path.closeSubpath() }
        return path
    }

    /// Un lienzo propio (BGRA) con el origen arriba a la izquierda.
    static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        upright(ctx, h)
        return ctx
    }

    static func upright(_ ctx: CGContext, _ h: Int) {
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
    }
}
