import Foundation
import CoreGraphics

/// La flecha de la tarjeta. Portado de `dash/TurnCards.kt`.
enum TurnShape { case straight, slight, turn, sharp, uturn, fork, roundabout, arrive, ferry, wait }

/// Lo próximo que hay que hacer, para la tarjeta de arriba del tablero.
struct TurnCard: Equatable {
    var shape: TurnShape
    var right = false
    var exit = 0
    var distance = ""
    var road = ""
}

/// Una cámara de velocidad más adelante.
struct CameraCard: Equatable {
    var distance: String
    var limit: Int?
    var fast = false
}

/// Lo que dice el anillo cuando no hay guía: el clima o la batería baja del teléfono.
enum RingCard: Equatable {
    case weather(tempC: Int, code: Int, dark: Bool)
    case battery(percent: Int)
}

/// Lo que Cleo pone sobre el mapa del tablero.
struct DashCards: Equatable {
    var turn: TurnCard?
    var camera: CameraCard?
    var hint: String?
    var ring: RingCard?
    /// El menú del joystick: mientras está abierto, ocupa el lugar del giro.
    var menu: MenuCard?
    /// El saludo al conectar: dos renglones en el lugar del giro.
    var welcome: Welcome?

    /// Las partes del cuadro que ocupan: allí el mapa no escribe nombres.
    var taken: [CGRect] {
        var out: [CGRect] = []
        let h = DashCardInk.height(self)
        if h > 0 { out.append(CGRect(x: DashCardInk.x, y: DashCardInk.y, width: DashCardInk.width, height: h).insetBy(dx: -4, dy: -4)) }
        if ring != nil { out.append(CGRect(x: RingInk.centre.x - 60, y: RingInk.centre.y - 60, width: 120, height: 120)) }
        return out
    }
}

/// Lo que Pato dice al conectarse con la moto.
struct Welcome: Equatable {
    static let seconds = 7.0
    static let text = "Prepárate para tu nueva aventura"
    let top = "Prepárate para tu"
    let bottom = "nueva aventura"
}

/// La tarjeta de una maniobra de la ruta. Portado de `RouteCards` en `maps/Route.kt`.
enum RouteCards {
    private static let shapes: [Int: TurnShape] = [
        4: .arrive, 5: .arrive, 6: .arrive, 9: .slight, 10: .turn, 11: .sharp, 12: .uturn, 13: .uturn, 14: .sharp, 15: .turn, 16: .slight,
        18: .fork, 19: .fork, 20: .fork, 21: .fork, 23: .fork, 24: .fork, 26: .roundabout, 27: .roundabout, 28: .ferry, 29: .ferry,
        37: .slight, 38: .slight,
    ]
    private static let toTheRight: Set<Int> = [9, 10, 11, 12, 18, 20, 23, 26, 27, 37]

    static func of(_ g: GuidanceInfo, comma: Bool) -> TurnCard? {
        if g.offRoute { return TurnCard(shape: .wait, distance: "Buscando la ruta") }
        if g.arrived { return TurnCard(shape: .arrive, distance: "Llegaste") }
        guard let step = g.step else { return nil }
        return TurnCard(shape: shapes[step.type] ?? .straight, right: toTheRight.contains(step.type), exit: step.exit,
                        distance: distance(g.distanceToTurnM, comma: comma), road: step.street.trimmingCharacters(in: .whitespaces))
    }

    /// "80 m", "340 m", "2,3 km", "14 km".
    static func distance(_ metres: Double, comma: Bool) -> String {
        guard metres.isFinite else { return "" }
        let m = max(0, Int(metres))
        let round = m < 100 ? m : (m + 5) / 10 * 10
        if round < 1000 { return "\(round) m" }
        if m >= 9_950 { return "\((m + 500) / 1000) km" }
        let tenths = (m + 50) / 100
        let text = tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10)\(comma ? "," : ".")\(tenths % 10)"
        return text + " km"
    }
}

/// Las tarjetas de Cleo sobre el mapa, en el cuadro de 526×300. Portado de `video/TopCardInk.kt`: colores planos y formas grandes.
enum DashCardInk {
    static let width: CGFloat = 264
    static let x: CGFloat = 131
    static let y: CGFloat = 38
    private static let turnH: CGFloat = 62
    private static let welcomeH: CGFloat = 76
    private static let pillH: CGFloat = 36
    private static let gap: CGFloat = 6
    private static let textX: CGFloat = 68
    private static let textMost: CGFloat = 264 - 68 - 14
    private static let red = ink(0xFFD8322A), white = ink(0xFFFFFFFF), dark = ink(0xFF17201B)

    struct Inks { let line, words, soft, accent, plate: CGColor }
    static let night = Inks(line: ink(0xFF4C7363), words: ink(0xFFF2F0E6), soft: ink(0xFFA9C2B5), accent: ink(0xFFF2812E), plate: ink(0xF510211B))
    static let day = Inks(line: ink(0xFF7D9185), words: ink(0xFF0E1813), soft: ink(0xFF3F5247), accent: ink(0xFFC9540B), plate: ink(0xFAFFFDF6))

    static func height(_ cards: DashCards) -> CGFloat {
        if cards.menu != nil { return turnH + gap + pillH }
        if cards.welcome != nil { return welcomeH }
        let pill = cards.camera != nil || cards.hint != nil
        return (cards.turn != nil ? turnH : 0) + (pill ? pillH : 0) + (pill && cards.turn != nil ? gap : 0)
    }

    static func draw(_ cards: DashCards, night dark: Bool, in ctx: CGContext) {
        let inks = dark ? night : day
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.translateBy(x: x, y: y)
        if let m = cards.menu {
            menu(m, inks, ctx)
            ctx.restoreGState()
            return
        }
        if let w = cards.welcome {
            plate(CGRect(x: 0, y: 0, width: width, height: welcomeH), 18, inks.plate, inks.accent, ctx)
            Letters.draw(ctx, w.top, x: width / 2, y: 32, size: 22, color: inks.words)
            Letters.draw(ctx, w.bottom, x: width / 2, y: 61, size: 27, color: inks.accent)
            ctx.restoreGState()
            if let ring = cards.ring { RingInk.draw(ring, night: dark, in: ctx) }
            return
        }
        var top: CGFloat = 0
        if let turn = cards.turn {
            card(turn, inks, ctx)
            top = turnH + gap
        }
        if let c = cards.camera { camera(c, top, inks, ctx) } else if let h = cards.hint { hint(h, top, inks, ctx) }
        ctx.restoreGState()
        if let ring = cards.ring { RingInk.draw(ring, night: dark, in: ctx) }
    }

    private static func card(_ card: TurnCard, _ inks: Inks, _ ctx: CGContext) {
        plate(CGRect(x: 0, y: 0, width: width, height: turnH), 18, inks.plate, inks.line, ctx)
        ctx.saveGState()
        ctx.translateBy(x: 12, y: 9)
        arrow(card, inks, ctx)
        ctx.restoreGState()
        // Una línea en el medio si falta la calle o la distancia; la distancia sobre la calle si están las dos.
        let lines = [card.distance, card.road].filter { !$0.isEmpty }
        if lines.count == 2 {
            line(card.distance, 31, 28, inks.words, ctx)
            line(card.road, 53, 18, inks.soft, ctx)
        } else if let only = lines.first {
            line(only, 40, 28, inks.words, ctx)
        }
    }

    /// Una línea de texto: si no cabe se achica un poco, y si aún no cabe se corta.
    private static func line(_ text: String, _ baseline: CGFloat, _ size: CGFloat, _ color: CGColor, _ ctx: CGContext) {
        let wide = Letters.width(text, .bold, size)
        let fitted = wide <= textMost ? size : max(size > 20 ? 20 : 16, (size * textMost / wide).rounded(.down))
        Letters.draw(ctx, Letters.fit(text, size: fitted, most: textMost), x: textX, y: baseline, size: fitted, color: color, align: 0)
    }

    private static func camera(_ card: CameraCard, _ y: CGFloat, _ inks: Inks, _ ctx: CGContext) {
        let color = card.fast ? white : inks.words
        let w = 44 + Letters.width(card.distance, .bold, 20) + (card.limit != nil ? 52 : 16)
        let left = (width - w) / 2
        plate(CGRect(x: left, y: y, width: w, height: pillH), pillH / 2, card.fast ? red : inks.plate, card.fast ? white : red, ctx)
        ctx.saveGState()
        ctx.translateBy(x: left + 13, y: y + 9)
        round(CGRect(x: 0, y: 3, width: 24, height: 15), 3, color, ctx)
        round(CGRect(x: 7, y: 0, width: 10, height: 6), 2, color, ctx)
        disk(12, 10.5, 5, card.fast ? red : inks.plate, ctx)
        disk(12, 10.5, 2, color, ctx)
        ctx.restoreGState()
        Letters.draw(ctx, card.distance, x: left + 44, y: y + 25, size: 20, color: color, align: 0)
        if let limit = card.limit { limitSign(limit, x: left + w - 24, y: y + pillH / 2, r: 17, ctx) }
    }

    /// La señal de velocidad máxima: disco blanco con borde rojo.
    static func limitSign(_ limit: Int, x: CGFloat, y: CGFloat, r: CGFloat, _ ctx: CGContext) {
        let k = r / 17
        disk(x, y, r, white, ctx)
        ctx.setStrokeColor(red)
        ctx.setLineWidth(4.5 * k)
        ctx.strokeEllipse(in: CGRect(x: x - 14.5 * k, y: y - 14.5 * k, width: 29 * k, height: 29 * k))
        let size = (limit > 99 ? 12 : 16) * k
        Letters.draw(ctx, "\(limit)", x: x, y: y + size * 0.36, size: size, color: dark)
    }

    private static func menu(_ card: MenuCard, _ inks: Inks, _ ctx: CGContext) {
        plate(CGRect(x: 0, y: 0, width: width, height: turnH), 18, inks.plate, inks.accent, ctx)
        ctx.setStrokeColor(inks.accent)
        ctx.setLineWidth(5)
        for (tip, base) in [(CGFloat(16), CGFloat(25)), (width - 16, width - 25)] {
            ctx.move(to: CGPoint(x: base, y: 18))
            ctx.addLine(to: CGPoint(x: tip, y: 28))
            ctx.addLine(to: CGPoint(x: base, y: 38))
        }
        ctx.strokePath()
        let most = width - 80
        let size = min(26, (26 * most / Letters.width(card.title, .bold, 26)).rounded(.down))
        Letters.draw(ctx, Letters.fit(card.title, size: size, most: most), x: width / 2, y: 37, size: size, color: inks.words)
        for i in 0..<card.of {
            disk(width / 2 + (CGFloat(i) - CGFloat(card.of - 1) / 2) * 13, 51, i == card.at ? 4 : 2.5, i == card.at ? inks.accent : inks.soft, ctx)
        }
        hint("Centro: elegir", turnH + gap, inks, ctx)
    }

    private static func hint(_ text: String, _ y: CGFloat, _ inks: Inks, _ ctx: CGContext) {
        let shown = Letters.fit(text, size: 17, most: width - 28)
        let w = Letters.width(shown, .bold, 17) + 28
        let left = (width - w) / 2
        plate(CGRect(x: left, y: y, width: w, height: pillH), pillH / 2, inks.plate, inks.line, ctx)
        Letters.draw(ctx, shown, x: left + 14, y: y + 24, size: 17, color: inks.words, align: 0)
    }

    /// La flecha en una caja de 44×44, dibujada hacia la derecha; la izquierda es su espejo.
    static func arrow(_ card: TurnCard, _ inks: Inks, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(5.6)
        ctx.setStrokeColor(inks.accent)
        ctx.setFillColor(inks.accent)
        let symmetric: Set<TurnShape> = [.straight, .arrive, .ferry, .wait]
        if !card.right && !symmetric.contains(card.shape) {
            ctx.translateBy(x: 44, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        switch card.shape {
        case .straight: pen(ctx, [22, 40, 22, 6], [11, 17, 22, 6, 33, 17])
        case .slight: pen(ctx, [14, 40, 14, 26, 31, 9], [17, 8, 32, 8, 32, 23])
        case .turn: pen(ctx, [12, 40, 12, 16, 37, 16], [27, 6, 37, 16, 27, 26])
        case .sharp: pen(ctx, [13, 40, 13, 8, 34, 31], [35, 17, 35, 32, 20, 32])
        case .uturn:
            ctx.move(to: CGPoint(x: 11, y: 40))
            ctx.addLine(to: CGPoint(x: 11, y: 17))
            ctx.addArc(center: CGPoint(x: 22, y: 17), radius: 11, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
            ctx.addLine(to: CGPoint(x: 33, y: 34))
            ctx.strokePath()
            pen(ctx, [24, 26, 33, 35, 42, 26])
        case .fork:
            ctx.setStrokeColor(inks.line)
            pen(ctx, [20, 26, 8, 8])
            ctx.setStrokeColor(inks.accent)
            pen(ctx, [20, 41, 20, 26, 34, 9], [22, 8, 35, 8, 35, 21])
        case .roundabout:
            ctx.strokeEllipse(in: CGRect(x: 9, y: 11, width: 26, height: 26))
            pen(ctx, [31, 15, 41, 5], [30, 4, 42, 4, 42, 16])
        case .arrive:
            area(ctx, [10, 21, 34, 21, 22, 42])
            disk(22, 16, 13, inks.accent, ctx)
            disk(22, 16, 5, dark, ctx)
        case .ferry:
            area(ctx, [5, 25, 39, 25, 33, 36, 11, 36])
            ctx.fill(CGRect(x: 14, y: 12, width: 16, height: 10))
        case .wait:
            ctx.addArc(center: CGPoint(x: 22, y: 22), radius: 14, startAngle: -.pi / 3, endAngle: 230 * .pi / 180, clockwise: false)
            ctx.strokePath()
            pen(ctx, [29, 2, 30, 12, 20, 13])
        }
        ctx.restoreGState()
        // El número no va en espejo con su círculo.
        if card.shape == .roundabout && card.exit > 0 {
            Letters.draw(ctx, "\(card.exit)", x: 22, y: 30, size: 16, color: inks.words)
        }
    }

    // MARK: Pinceles

    private static func pen(_ ctx: CGContext, _ lines: [CGFloat]...) {
        for p in lines {
            ctx.move(to: CGPoint(x: p[0], y: p[1]))
            for i in stride(from: 2, to: p.count - 1, by: 2) { ctx.addLine(to: CGPoint(x: p[i], y: p[i + 1])) }
            ctx.strokePath()
        }
    }

    private static func area(_ ctx: CGContext, _ p: [CGFloat]) {
        ctx.move(to: CGPoint(x: p[0], y: p[1]))
        for i in stride(from: 2, to: p.count - 1, by: 2) { ctx.addLine(to: CGPoint(x: p[i], y: p[i + 1])) }
        ctx.closePath()
        ctx.fillPath()
    }

    private static func disk(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor, _ ctx: CGContext) {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    private static func round(_ box: CGRect, _ r: CGFloat, _ color: CGColor, _ ctx: CGContext) {
        let k = min(r, box.width / 2, box.height / 2)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: k, cornerHeight: k, transform: nil))
        ctx.setFillColor(color)
        ctx.fillPath()
    }

    private static func plate(_ box: CGRect, _ r: CGFloat, _ color: CGColor, _ edge: CGColor, _ ctx: CGContext) {
        round(box, r, color, ctx)
        ctx.addPath(CGPath(roundedRect: box.insetBy(dx: 1, dy: 1), cornerWidth: r - 1, cornerHeight: r - 1, transform: nil))
        ctx.setStrokeColor(edge)
        ctx.setLineWidth(2)
        ctx.strokePath()
    }
}

/// El anillo de abajo a la derecha, espejo de la burbuja del tablero. Portado de `video/InfoRingInk.kt` e `InfoRingLook.kt`.
enum RingInk {
    static let centre = CGPoint(x: 447, y: 228)
    private static let sun = ink(0xFFFFB300), moon = ink(0xFFFFE082), cloudInk = ink(0xFFB0BEC5), darkCloud = ink(0xFF78909C)
    private static let fog = ink(0xFF90A4AE), drizzle = ink(0xFF64B5F6), rain = ink(0xFF1E88E5), snow = ink(0xFF4FC3F7), bolt = ink(0xFFFFD600)

    static func draw(_ card: RingCard, night: Bool, in ctx: CGContext) {
        let disk = ink(night ? 0xFF121314 : 0xFFF3EDE0), words = ink(night ? 0xFFF3EDE0 : 0xFF17130E), outline = ink(night ? 0xFFBDB4A2 : 0xFF17130E)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.translateBy(x: centre.x - 60, y: centre.y - 60)
        circle(ctx, 60, 60, 60, disk)
        if case .battery(let percent) = card { ring(ctx, 54, 6, ink(percent <= 10 ? 0xFFE0283E : (night ? 0xFFFF7A1F : 0xFFE35A00))) }
        ring(ctx, 58.5, 3, outline)
        switch card {
        case .weather(let temp, let code, let dark):
            ctx.saveGState()
            ctx.translateBy(x: 30, y: 9)
            ctx.scaleBy(x: 2.5, y: 2.5)
            weather(ctx, code, dark, edges: !night)
            ctx.restoreGState()
            Letters.draw(ctx, "\(temp) °C", x: 60, y: 90, size: 21, color: words)
        case .battery(let percent):
            let color = ink(percent <= 10 ? 0xFFEF5350 : 0xFFFB8C00)
            ctx.setStrokeColor(words)
            ctx.setLineWidth(4)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 34, y: 28, width: 46, height: 24), cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.strokePath()
            ctx.setFillColor(words)
            ctx.fill(CGRect(x: 83, y: 35, width: 5, height: 10))
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: 38, y: 32, width: max(5, 38 * CGFloat(min(percent, 100)) / 100), height: 16))
            Letters.draw(ctx, "\(percent) %", x: 60, y: 84, size: 26, color: words)
        }
        ctx.restoreGState()
    }

    /// El dibujo de un código WMO del clima, en una cuadrícula de 24.
    static func weather(_ ctx: CGContext, _ code: Int, _ dark: Bool, edges: Bool) {
        switch code {
        case 0: dark ? solid(ctx, crescent(12, 12, 1), moon, edges) : sunny(ctx, 12, 12, 4.6, 8.5, edges)
        case 1, 2:
            dark ? solid(ctx, crescent(9, 8.5, 0.72), moon, edges) : sunny(ctx, 9, 8.5, 3.4, 6.4, edges)
            cloud(ctx, cloudInk, edges)
        case 45, 48:
            cloud(ctx, cloudInk, edges)
            for y in [19.5, 22.0] { line(ctx, 5, y, 19, y, fog) }
        case 51...57:
            cloud(ctx, cloudInk, edges)
            for x in [9.0, 15.0] { drop(ctx, x, drizzle) }
        case 61...67, 80...82:
            cloud(ctx, darkCloud, edges)
            for x in [8.0, 12.0, 16.0] { drop(ctx, x, rain) }
        case 71...77, 85, 86:
            cloud(ctx, cloudInk, edges)
            for x in [8.5, 15.5] {
                for i in 0..<3 {
                    let a = Double(i) * .pi / 3, dx = cos(a) * 2.2, dy = sin(a) * 2.2
                    line(ctx, x - dx, 20.5 - dy, x + dx, 20.5 + dy, snow, 1.2)
                }
            }
        case 95...99:
            cloud(ctx, darkCloud, edges)
            let p = CGMutablePath()
            p.addLines(between: [(13, 13), (9.5, 19), (12, 19), (10.5, 23.5), (15, 17), (12.5, 17), (14.5, 13)].map { CGPoint(x: $0.0, y: $0.1) })
            p.closeSubpath()
            solid(ctx, p, bolt, edges)
            for x in [7.0, 18.0] { drop(ctx, x, rain) }
        default: cloud(ctx, cloudInk, edges)
        }
    }

    private static func sunny(_ ctx: CGContext, _ x: Double, _ y: Double, _ r: Double, _ far: Double, _ edges: Bool) {
        solid(ctx, CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil), sun, edges)
        for i in 0..<8 {
            let a = Double(i) * .pi / 4
            line(ctx, x + cos(a) * (r + 1.4), y + sin(a) * (r + 1.4), x + cos(a) * far, y + sin(a) * far, sun)
        }
    }

    /// Una luna: el disco menos otro corrido arriba y a la derecha, con los dos arcos entre sus cortes.
    private static func crescent(_ cx: Double, _ cy: Double, _ s: Double) -> CGPath {
        let a = CGPoint(x: cx, y: cy), b = CGPoint(x: cx + 3.4 * s, y: cy - 2.6 * s)
        let r = 7.2 * s, q = 6.0 * s, d = hypot(3.4, 2.6) * s
        let to = atan2(Double(b.y - a.y), Double(b.x - a.x))
        let half = acos((d * d + r * r - q * q) / (2 * d * r)), other = acos((d * d + q * q - r * r) / (2 * d * q))
        let p = CGMutablePath()
        p.addArc(center: a, radius: r, startAngle: to + half, endAngle: to - half + 2 * .pi, clockwise: false)
        p.addArc(center: b, radius: q, startAngle: to + .pi + other, endAngle: to + .pi - other, clockwise: true)
        p.closeSubpath()
        return p
    }

    private static func cloud(_ ctx: CGContext, _ color: CGColor, _ edges: Bool) {
        let p = CGMutablePath()
        for (x, y, r) in [(8.0, 13.0, 3.8), (12.5, 10.5, 5.0), (17.0, 13.2, 3.6)] {
            p.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
        p.addRoundedRect(in: CGRect(x: 4.2, y: 12, width: 16.6, height: 4.8), cornerWidth: 2.4, cornerHeight: 2.4)
        // El borde va debajo y el relleno encima: así las partes de la nube se ven como una sola.
        if edges {
            ctx.addPath(p)
            ctx.setStrokeColor(darker(color))
            ctx.setLineWidth(1.6)
            ctx.strokePath()
        }
        ctx.addPath(p)
        ctx.setFillColor(color)
        ctx.fillPath()
    }

    private static func drop(_ ctx: CGContext, _ x: Double, _ color: CGColor) { line(ctx, x + 0.8, 18.5, x - 0.8, 22.1, color) }

    private static func line(_ ctx: CGContext, _ x: Double, _ y: Double, _ a: Double, _ b: Double, _ color: CGColor, _ width: CGFloat = 1.6) {
        ctx.move(to: CGPoint(x: x, y: y))
        ctx.addLine(to: CGPoint(x: a, y: b))
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.strokePath()
    }

    private static func solid(_ ctx: CGContext, _ path: CGPath, _ color: CGColor, _ edges: Bool) {
        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath()
        guard edges else { return }
        ctx.addPath(path)
        ctx.setStrokeColor(darker(color))
        ctx.setLineWidth(0.8)
        ctx.strokePath()
    }

    private static func darker(_ c: CGColor) -> CGColor {
        let p = c.components ?? [0, 0, 0, 1]
        return CGColor(srgbRed: p[0] * 0.62, green: p[1] * 0.62, blue: p[2] * 0.62, alpha: 1)
    }

    private static func circle(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    private static func ring(_ ctx: CGContext, _ r: CGFloat, _ width: CGFloat, _ color: CGColor) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.strokeEllipse(in: CGRect(x: 60 - r, y: 60 - r, width: 2 * r, height: 2 * r))
    }
}
