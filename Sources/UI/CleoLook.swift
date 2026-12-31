import SwiftUI

/// Claro, oscuro o como esté el iPhone: los colores de la app (el mapa del tablero tiene su propio tema).
enum AppTheme: String, CaseIterable, Identifiable {
    case dark, light, phone
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dark: return "Oscuro"
        case .light: return "Claro"
        case .phone: return "Del iPhone"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .phone: return nil
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

/// Los colores de Cleo: naranja sobre el verde hondo de las montañas. Portado de `ui/theme/Color.kt`.
struct Look {
    let dark: Bool
    static let orange = Color(hex: 0xF2812E)
    static let deep = Color(hex: 0x10211B)
    static let forest = Color(hex: 0x1B332A)
    static let ivory = Color(hex: 0xF2F0E6)
    static let mist = Color(hex: 0xA9C2B5)
    static let ready = Color(hex: 0x62B96B)
    static let dusk = Color(hex: 0xD96C1D)

    init(_ scheme: ColorScheme) { dark = scheme == .dark }

    var ground: Color { dark ? Self.deep : Self.ivory }
    var surface: Color { dark ? Self.forest : Self.ivory }
    var words: Color { dark ? Self.ivory : Self.deep }
    var soft: Color { dark ? Self.mist : Color(hex: 0x5C665E) }
    /// El naranja solo se lee como letra sobre lo oscuro.
    var accent: Color { dark ? Self.orange : Self.deep }
    var quiet: Color { dark ? Color(hex: 0x33443D) : Self.mist }
    var hairline: Color { dark ? Self.mist.opacity(0.12) : Self.mist }
    var plate: Color { dark ? Color(hex: 0x0A120F) : Self.forest }
    var error: Color { dark ? Color(hex: 0xF07C7C) : Color(hex: 0xB3261E) }
    /// Lo que pide atención va al revés que el fondo.
    var inverse: Color { dark ? Self.ivory : Self.forest }
    var onInverse: Color { dark ? Self.deep : Self.ivory }
}

extension Font {
    /// Hanken Grotesk, la letra de Cleo. Crece con el tamaño de letra del iPhone, hasta donde la pantalla aguanta.
    static func cleo(_ size: CGFloat, _ face: Letters.Face = .plain, fixed: Bool = false) -> Font {
        let grow = fixed ? 1 : min(max(UIFontMetrics.default.scaledValue(for: 100) / 100, 0.9), 1.3)
        return Font(Letters.font(face, (size * grow).rounded()))
    }
}

/// Lee los trazos de los iconos de Cleo (los mismos `ic_cleo_*.xml` de Android): M, L, H, V, C, A y Z con números absolutos.
enum Strokes {
    static func path(_ text: String) -> CGPath {
        let path = CGMutablePath()
        let scanner = Scanner(string: text)
        scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n")
        let letters = CharacterSet(charactersIn: "MLHVCAZ")
        var command = "M"
        var at = CGPoint.zero
        var guardCount = 0
        func n() -> CGFloat { CGFloat(scanner.scanDouble() ?? 0) }
        while !scanner.isAtEnd, guardCount < 500 {
            guardCount += 1
            if let c = scanner.scanCharacters(from: letters) { command = String(c.suffix(1)) }
            switch command {
            case "M":
                at = CGPoint(x: n(), y: n())
                path.move(to: at)
                command = "L"
            case "L":
                at = CGPoint(x: n(), y: n())
                path.addLine(to: at)
            case "H":
                at.x = n()
                path.addLine(to: at)
            case "V":
                at.y = n()
                path.addLine(to: at)
            case "C":
                let a = CGPoint(x: n(), y: n()), b = CGPoint(x: n(), y: n())
                at = CGPoint(x: n(), y: n())
                path.addCurve(to: at, control1: a, control2: b)
            case "A":
                let r = n()
                _ = n(); _ = n()
                let large = n() != 0, sweep = n() != 0
                let to = CGPoint(x: n(), y: n())
                arc(path, at, to, r, large, sweep)
                at = to
            default:
                path.closeSubpath()
            }
        }
        return path
    }

    /// Un arco de círculo entre dos puntos, como lo define SVG.
    private static func arc(_ path: CGMutablePath, _ a: CGPoint, _ b: CGPoint, _ radius: CGFloat, _ large: Bool, _ sweep: Bool) {
        let dx = b.x - a.x, dy = b.y - a.y
        let d = hypot(dx, dy)
        guard d > 0 else { return }
        let r = max(radius, d / 2)
        let h = (r * r - d * d / 4).squareRoot() * (large == sweep ? -1 : 1)
        let c = CGPoint(x: (a.x + b.x) / 2 - h * dy / d, y: (a.y + b.y) / 2 + h * dx / d)
        path.addArc(center: c, radius: r, startAngle: atan2(a.y - c.y, a.x - c.x), endAngle: atan2(b.y - c.y, b.x - c.x), clockwise: !sweep)
    }
}

/// Los iconos de la app: los trazos de Cleo o, donde Android usa los de Material, los de Apple.
enum CleoIcon {
    case go, road, home, work, search, pin, helmet, battery
    case system(String)

    fileprivate var drawing: (CGPath, CGFloat)? {
        switch self {
        case .go: return (Self.goPath, 24)
        case .road: return (Self.roadPath, 24)
        case .home: return (Self.homePath, 30)
        case .work: return (Self.workPath, 30)
        case .search: return (Self.searchPath, 24)
        case .pin: return (Self.pinPath, 24)
        case .helmet: return (Self.helmetPath, 24)
        case .battery: return (Self.batteryPath, 24)
        case .system: return nil
        }
    }

    private static let goPath = Strokes.path("M12,3 L20,20 L12,16 L4,20 Z")
    private static let roadPath = Strokes.path("M5,21 L9,3 M19,21 L15,3 M12,5 V8 M12,11 V14 M12,17 V20")
    private static let homePath = Strokes.path("M4,14 L15,4 L26,14 M7,12 V26 H23 V12")
    private static let workPath = Strokes.path("M4,10 H26 V25 H4 Z M11,10 V5 H19 V10 M4,17 H26")
    private static let searchPath = Strokes.path("M10.5,4 A6.5,6.5 0 1 0 10.5,17 A6.5,6.5 0 1 0 10.5,4 Z M15.5,15.5 L20.5,20.5")
    private static let pinPath = Strokes.path("M12,21 C17,15 19,12 19,9 A7,7 0 0 0 5,9 C5,12 7,15 12,21 Z M9.5,9 A2.5,2.5 0 1 0 14.5,9 A2.5,2.5 0 1 0 9.5,9 Z")
    private static let helmetPath = Strokes.path("M4,15 A8,8 0 0 1 20,14 V19 H9 M4,15 V19 H9 M12,13 H20")
    private static let batteryPath = Strokes.path("M5,7 H17 A2,2 0 0 1 19,9 V15 A2,2 0 0 1 17,17 H5 A2,2 0 0 1 3,15 V9 A2,2 0 0 1 5,7 Z M22,10 V14 M7,10 V14 M11,10 V14")
}

struct Icon: View {
    let icon: CleoIcon
    let size: CGFloat
    let color: Color

    var body: some View {
        if case .system(let name) = icon {
            Image(systemName: name).resizable().scaledToFit().font(Font.body.weight(.medium)).foregroundColor(color)
                .frame(width: size * 0.9, height: size * 0.9).frame(width: size, height: size).accessibilityHidden(true)
        } else if let (path, box) = icon.drawing {
            Canvas { ctx, _ in
                let k = size / box
                ctx.scaleBy(x: k, y: k)
                ctx.stroke(Path(path), with: .color(color), style: StrokeStyle(lineWidth: box / 12 * (box > 24 ? 1.2 : 1), lineCap: .round, lineJoin: .round))
            }
            .frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

/// El pato con casco y gafas, dibujado igual en el ícono (Herramientas/icono.py).
struct BrandIcon: View {
    let size: CGFloat
    private static let duck = Path { p in
        p.move(to: CGPoint(x: 8, y: 48))
        p.addCurve(to: CGPoint(x: 36, y: 55), control1: CGPoint(x: 12, y: 58), control2: CGPoint(x: 24, y: 59))
        p.addCurve(to: CGPoint(x: 47, y: 47), control1: CGPoint(x: 42, y: 53), control2: CGPoint(x: 46, y: 51))
        p.addCurve(to: CGPoint(x: 70, y: 45), control1: CGPoint(x: 56, y: 52), control2: CGPoint(x: 66, y: 51))
        p.addCurve(to: CGPoint(x: 87, y: 72), control1: CGPoint(x: 73, y: 53), control2: CGPoint(x: 89, y: 58))
        p.addCurve(to: CGPoint(x: 48, y: 90), control1: CGPoint(x: 84, y: 85), control2: CGPoint(x: 68, y: 90))
        p.addCurve(to: CGPoint(x: 8, y: 48), control1: CGPoint(x: 24, y: 90), control2: CGPoint(x: 7, y: 76))
        p.closeSubpath()
    }
    private static let wing = Path { p in
        p.move(to: CGPoint(x: 28, y: 67))
        p.addCurve(to: CGPoint(x: 61, y: 67), control1: CGPoint(x: 36, y: 60), control2: CGPoint(x: 52, y: 62))
        p.addCurve(to: CGPoint(x: 28, y: 67), control1: CGPoint(x: 56, y: 81), control2: CGPoint(x: 36, y: 82))
        p.closeSubpath()
    }
    private static let beak = Path { p in
        p.move(to: CGPoint(x: 78, y: 29))
        p.addCurve(to: CGPoint(x: 96, y: 35), control1: CGPoint(x: 85, y: 26), control2: CGPoint(x: 95, y: 30))
        p.addCurve(to: CGPoint(x: 78, y: 41), control1: CGPoint(x: 95, y: 41), control2: CGPoint(x: 86, y: 43))
        p.addCurve(to: CGPoint(x: 78, y: 29), control1: CGPoint(x: 80, y: 37), control2: CGPoint(x: 80, y: 33))
        p.closeSubpath()
    }
    private static let helmet = Path { p in
        p.move(to: CGPoint(x: 35, y: 40))
        p.addCurve(to: CGPoint(x: 60, y: 6), control1: CGPoint(x: 31, y: 20), control2: CGPoint(x: 43, y: 6))
        p.addCurve(to: CGPoint(x: 86, y: 25), control1: CGPoint(x: 74, y: 6), control2: CGPoint(x: 84, y: 14))
        p.addCurve(to: CGPoint(x: 59, y: 27), control1: CGPoint(x: 76, y: 23), control2: CGPoint(x: 66, y: 24))
        p.addCurve(to: CGPoint(x: 50, y: 48), control1: CGPoint(x: 58, y: 35), control2: CGPoint(x: 56, y: 43))
        p.addCurve(to: CGPoint(x: 35, y: 40), control1: CGPoint(x: 43, y: 49), control2: CGPoint(x: 37, y: 46))
        p.closeSubpath()
    }
    private static let stripe = Path { p in
        p.move(to: CGPoint(x: 41, y: 16))
        p.addCurve(to: CGPoint(x: 80, y: 13), control1: CGPoint(x: 50, y: 10), control2: CGPoint(x: 66, y: 10))
        p.addCurve(to: CGPoint(x: 84, y: 19), control1: CGPoint(x: 82, y: 15), control2: CGPoint(x: 83, y: 17))
        p.addCurve(to: CGPoint(x: 37, y: 23), control1: CGPoint(x: 68, y: 15), control2: CGPoint(x: 50, y: 16))
        p.addCurve(to: CGPoint(x: 41, y: 16), control1: CGPoint(x: 38, y: 20), control2: CGPoint(x: 39, y: 18))
        p.closeSubpath()
    }
    private static let strap = Path { p in
        p.move(to: CGPoint(x: 35, y: 31))
        p.addCurve(to: CGPoint(x: 64, y: 28), control1: CGPoint(x: 44, y: 29), control2: CGPoint(x: 54, y: 28))
        p.addCurve(to: CGPoint(x: 64, y: 36), control1: CGPoint(x: 65, y: 31), control2: CGPoint(x: 65, y: 33))
        p.addCurve(to: CGPoint(x: 35, y: 39), control1: CGPoint(x: 54, y: 35), control2: CGPoint(x: 44, y: 36))
        p.addCurve(to: CGPoint(x: 35, y: 31), control1: CGPoint(x: 34, y: 36), control2: CGPoint(x: 34, y: 34))
        p.closeSubpath()
    }
    private static let dark = Color(red: 0.06, green: 0.13, blue: 0.11)
    private static let leather = Color(red: 0.35, green: 0.22, blue: 0.14)

    private static func disk(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ tall: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - tall, width: r * 2, height: tall * 2))
    }

    var body: some View {
        Canvas { ctx, _ in
            ctx.scaleBy(x: size / 100, y: size / 100)
            ctx.translateBy(x: -2, y: 2)
            let yellow = Color(red: 1, green: 0.82, blue: 0.25)
            ctx.fill(Self.beak, with: .color(Look.orange))
            ctx.fill(Self.duck, with: .color(yellow))
            ctx.fill(Self.disk(61, 34, 21, 21), with: .color(yellow))
            ctx.fill(Self.wing, with: .color(Color(red: 0.94, green: 0.71, blue: 0.16)))
            ctx.fill(Self.helmet, with: .color(Color(red: 0.85, green: 0.26, blue: 0.16)))
            ctx.fill(Self.stripe, with: .color(Color(red: 0.95, green: 0.94, blue: 0.9)))
            ctx.fill(Self.strap, with: .color(Self.leather))
            ctx.fill(Self.disk(71, 32, 13, 11), with: .color(Self.leather))
            ctx.fill(Self.disk(71, 32, 10, 8), with: .color(Color(red: 0.65, green: 0.87, blue: 0.92)))
            ctx.fill(Self.disk(73, 32.5, 3.6, 3.6), with: .color(Self.dark))
            ctx.fill(Self.disk(66, 28.5, 2.2, 1.7), with: .color(.white))
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Las montañas del menú del tablero.
struct Hills: Shape {
    var top: CGFloat = 0
    private static let ridge: [(CGFloat, CGFloat)] = [
        (0, 0.46), (0.15, 0.34), (0.26, 0.42), (0.42, 0.22), (0.55, 0.38), (0.65, 0.31), (0.8, 0.44), (0.92, 0.3), (1, 0.4),
    ]

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let from = rect.height * top
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for (x, y) in Self.ridge { p.addLine(to: CGPoint(x: rect.minX + x * rect.width, y: rect.minY + from + y * (rect.height - from))) }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: Piezas de las tarjetas

extension View {
    func card(_ look: Look) -> some View {
        background(look.surface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(look.hairline, lineWidth: 1))
    }
}

/// Un botón de texto en una píldora: naranja si es lo principal.
struct Pill: View {
    let text: String
    var main = true
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        Button(action: action) {
            Text(text).font(.cleo(15, .bold)).padding(.horizontal, 18).frame(minHeight: 48)
                .foregroundColor(main ? Look.deep : look.words)
                .background(Capsule().fill(main ? Look.orange : Color.clear))
                .overlay(Capsule().strokeBorder(main ? Color.clear : look.quiet, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Un botón de solo letras, para lo que se hace poco.
struct WordButton: View {
    let text: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Text(text).font(.cleo(14, .bold)).foregroundColor(Look(scheme).accent).padding(.horizontal, 12).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }
}

/// Los botones de modo: uno de pocos, con el elegido en naranja.
struct Segments<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var chosen: T
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        HStack(spacing: 8) {
            ForEach(Array(options.enumerated()), id: \.offset) { item in
                let on = item.element.0 == chosen
                Button { chosen = item.element.0 } label: {
                    Text(item.element.1).font(.cleo(14, .bold)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundColor(on ? Look.deep : look.words)
                        .background(RoundedRectangle(cornerRadius: 12).fill(on ? Look.orange : look.quiet.opacity(look.dark ? 0.55 : 0.35)))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
    }
}

/// Un grupo de renglones en una tarjeta, con su título.
struct Group2<Content: View>: View {
    var title: String?
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        VStack(alignment: .leading, spacing: 10) {
            if let title = title {
                Text(title).font(.cleo(16, .bold)).foregroundColor(look.words).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading).card(look)
        }
    }
}

struct Line: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(Look(scheme).hairline).frame(height: 1).padding(.horizontal, 16) }
}

/// Título y explicación de un renglón.
struct RowWords: View {
    let title: String
    var sub: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.cleo(16, .bold)).foregroundColor(look.words)
            if let sub = sub { Text(sub).font(.cleo(14)).foregroundColor(look.soft) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SwitchRow: View {
    let title: String
    var sub: String?
    @Binding var on: Bool

    var body: some View {
        Toggle(isOn: $on) { RowWords(title: title, sub: sub) }
            .tint(Look.orange).padding(.horizontal, 16).padding(.vertical, 12)
    }
}

/// Un renglón que abre o hace algo.
struct TapRow: View {
    var icon: CleoIcon?
    let title: String
    var sub: String?
    var mark = "chevron.right"
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = Look(scheme)
        Button(action: action) {
            HStack(spacing: 14) {
                if let icon = icon { Icon(icon: icon, size: 24, color: look.accent) }
                RowWords(title: title, sub: sub)
                Image(systemName: mark).font(.system(size: 13, weight: .semibold)).foregroundColor(look.soft).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 13).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Un renglón con los botones de modo debajo.
struct SegmentRow<T: Hashable>: View {
    let title: String
    var sub: String?
    let options: [(T, String)]
    @Binding var chosen: T

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowWords(title: title, sub: sub)
            Segments(options: options, chosen: $chosen)
        }
        .padding(16)
    }
}
