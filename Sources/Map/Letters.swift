import Foundation
import CoreGraphics
import CoreText
#if canImport(UIKit)
import UIKit
#endif

/// Las letras de Cleo (Hanken Grotesk y Fraunces, licencia OFL, las mismas de Android), cargadas del
/// paquete de la app sin registrarlas en el sistema. Si faltan, se usa la del sistema.
enum Letters {
    enum Face: String {
        case bold = "hanken_grotesk_600"
        case middle = "hanken_grotesk_500"
        case plain = "hanken_grotesk_400"
        case title = "fraunces_600"
    }

    /// De dónde salen las letras cuando no es la app (la herramienta de vista previa).
    static var folder: URL?
    private static let lock = NSLock()
    private static var graphics: [Face: CGFont] = [:]
    private static var fonts: [String: CTFont] = [:]
    private static var lines: [String: CTLine] = [:]

    private static func cgFont(_ face: Face) -> CGFont? {
        if let f = graphics[face] { return f }
        guard let url = folder?.appendingPathComponent(face.rawValue + ".ttf") ?? Bundle.main.url(forResource: face.rawValue, withExtension: "ttf"),
              let provider = CGDataProvider(url: url as CFURL),
              let font = CGFont(provider) else { return nil }
        graphics[face] = font
        return font
    }

    /// La letra en un tamaño (en puntos o en píxeles del tablero, según dónde se dibuje).
    static func font(_ face: Face, _ size: CGFloat) -> CTFont {
        let key = "\(face.rawValue)@\(size)"
        lock.lock(); defer { lock.unlock() }
        if let f = fonts[key] { return f }
        let made: CTFont
        if let g = cgFont(face) {
            made = CTFontCreateWithGraphicsFont(g, size, nil, nil)
        } else {
            made = CTFontCreateUIFontForLanguage(face == .plain ? .system : .emphasizedSystem, size, nil)
                ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        }
        fonts[key] = made
        return made
    }

    /// Una línea de texto lista para medir y dibujar con el color del contexto.
    static func line(_ text: String, _ face: Face, _ size: CGFloat) -> CTLine {
        let key = "\(face.rawValue)@\(size)|\(text)"
        lock.lock()
        if let l = lines[key] { lock.unlock(); return l }
        lock.unlock()
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(face, size),
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let made = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        lock.lock()
        if lines.count > 600 { lines.removeAll() }
        lines[key] = made
        lock.unlock()
        return made
    }

    static func width(_ text: String, _ face: Face = .bold, _ size: CGFloat) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(text, face, size), nil, nil, nil))
    }

    /// Dibuja el texto centrado en `x` con la base en `y`, en un contexto con y hacia abajo.
    /// Con `halo`, primero un borde redondo de ese color y `haloWidth` de grueso.
    static func draw(_ ctx: CGContext, _ text: String, x: CGFloat, y: CGFloat, face: Face = .bold, size: CGFloat,
                     color: CGColor, halo: CGColor? = nil, haloWidth: CGFloat = 5, align: CGFloat = 0.5) {
        guard !text.isEmpty else { return }
        let l = line(text, face, size)
        let w = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil))
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x - w * align, y: y)
        if let halo = halo {
            ctx.setTextDrawingMode(.stroke)
            ctx.setLineWidth(haloWidth)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(halo)
            CTLineDraw(l, ctx)
            ctx.textPosition = CGPoint(x: x - w * align, y: y)
        }
        ctx.setTextDrawingMode(.fill)
        ctx.setFillColor(color)
        CTLineDraw(l, ctx)
        ctx.restoreGState()
    }

    /// Corta el texto con "…" para que quepa en `most` de ancho.
    static func fit(_ text: String, face: Face = .bold, size: CGFloat, most: CGFloat) -> String {
        if width(text, face, size) <= most { return text }
        var t = text
        while !t.isEmpty && width(t + "…", face, size) > most { t.removeLast() }
        return t.isEmpty ? "" : t + "…"
    }
}

/// Un color de Android (0xAARRGGBB) como CGColor.
func ink(_ argb: UInt32) -> CGColor {
    let a = CGFloat((argb >> 24) & 0xFF) / 255
    let r = CGFloat((argb >> 16) & 0xFF) / 255
    let g = CGFloat((argb >> 8) & 0xFF) / 255
    let b = CGFloat(argb & 0xFF) / 255
    return CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}
