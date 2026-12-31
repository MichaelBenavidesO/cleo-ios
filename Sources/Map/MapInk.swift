import Foundation
import CoreGraphics

// Portado de maps/MapInk.kt de Cleo Baquiano (AGPL-3.0).

/// Todo lo que muestra una imagen del mapa. `gone` es lo ya recorrido de la ruta y `turn` el metro donde se hace lo próximo.
struct MapScene {
    var sight: MapSight
    var tiles: [(TileKey, MapTile)]
    var night: Bool
    var route: Route?
    var gone = 0.0
    var turn: Double?
    var goal: Spot?
    var cameras: [Spot] = []
    var rider = true
    var left = "", right = "", foot = ""
    /// Las partes que ocupan las tarjetas de Cleo: ahí no se escribe ningún nombre.
    var taken: [CGRect] = []
}

/// Dibuja el mapa. Colores planos y líneas gruesas: al tablero le llega como video, pocos cuadros por segundo.
enum MapInk {
    private struct Inks {
        let ground, green, water, edge, street, main, big, dirt, words, halo, route, routeEdge, gone, plate: Tint
    }

    private static let day = Inks(
        ground: 0xFFEDEAE0, green: 0xFFCFE3C0, water: 0xFFA9CFE8, edge: 0xFFC9C3B2, street: 0xFFFFFFFF, main: 0xFFFFFFFF, big: 0xFFFFD98A,
        dirt: 0xFFE3CFA8, words: 0xFF26332C, halo: 0xFFFAF8F2, route: 0xFF2F6FE4, routeEdge: 0xFF163E8C, gone: 0xFF9FA8A2, plate: 0xE6FAF8F2)
    private static let night = Inks(
        ground: 0xFF10211B, green: 0xFF173329, water: 0xFF183C52, edge: 0xFF0A1612, street: 0xFF486459, main: 0xFF759685, big: 0xFFC09B4E,
        dirt: 0xFF55503A, words: 0xFFF2F0E6, halo: 0xFF10211B, route: 0xFF4C8DFF, routeEdge: 0xFF0B2350, gone: 0xFF48584F, plate: 0xE610211B)
    private static let orange: Tint = 0xFFF2812E, orangeDark: Tint = 0xFFD0661A, white: Tint = 0xFFFFFFFF, red: Tint = 0xFFD8322A, fuel: Tint = 0xFF3F7D5E

    /// El ancho de cada clase de vía donde está el motociclista; más lejos es menor.
    private static let widths: [CGFloat] = [13, 12, 11, 9.5, 8, 6, 3.4]
    private static let bands: [Double] = [1.12, 1.4, .infinity]
    private static let thin: [CGFloat] = [1, 0.78, 0.58]
    private static let edge: CGFloat = 2.6
    private static let routeWidth: CGFloat = 11
    private static let streetsFrom = 0.15
    private static let serviceFrom = 0.33
    private static let margin = 30.0

    /// Dibuja en un contexto con el origen arriba a la izquierda.
    static func draw(_ scene: MapScene, _ ctx: CGContext) {
        let brush = Brush(ctx: ctx)
        let inks = scene.night ? night : day
        // También los bordes que el cuadro de video tiene de más.
        brush.fill(CGRect(x: -8, y: -8, width: scene.sight.w + 16, height: scene.sight.h + 16), inks.ground)
        areas(brush, scene, inks)
        roads(brush, scene, inks)
        route(brush, scene, inks)
        things(brush, scene)
        names(brush, scene, inks)
        if scene.rider { rider(brush, CGFloat(scene.sight.cx), CGFloat(scene.sight.cy)) }
        feet(brush, scene, inks)
    }

    // MARK: Líneas de los cuadros

    /// Una línea vista una sola vez: sus puntos, su caja y su punto más cercano.
    private struct Trace {
        var points: [CGPoint?] = []
        var west = Double.infinity, east = -Double.infinity, north = Double.infinity, south = -Double.infinity
        var nearest = Double.infinity

        mutating func look(_ sight: MapSight, _ lens: MapSight.Lens, _ line: [Int16]) {
            points.removeAll(keepingCapacity: true)
            west = .infinity; east = -.infinity; north = .infinity; south = -.infinity; nearest = .infinity
            let bottom = Double(sight.h) + margin
            var i = 0
            while i + 1 < line.count {
                if let p = lens.see(Double(line[i]), Double(line[i + 1])) {
                    west = min(west, p.x); east = max(east, p.x); north = min(north, p.y); south = max(south, p.y)
                    if p.y < bottom && p.far < nearest { nearest = p.far }
                    points.append(CGPoint(x: p.x, y: p.y))
                } else {
                    points.append(nil)
                }
                i += 2
            }
        }

        func near(_ sight: MapSight) -> Bool {
            west < Double(sight.w) + margin && east > -margin && north < Double(sight.h) + margin && south > -margin
        }

        func add(to path: CGMutablePath, close: Bool = false) {
            var drawing = false
            for p in points {
                guard let p = p else {
                    if !close { drawing = false }
                    continue
                }
                if drawing { path.addLine(to: p) } else { path.move(to: p) }
                drawing = true
            }
            if close && drawing { path.closeSubpath() }
        }
    }

    private static func areas(_ brush: Brush, _ scene: MapScene, _ inks: Inks) {
        var trace = Trace()
        for kind in [AreaKind.green, .water] {
            for (key, tile) in scene.tiles {
                let lens = scene.sight.lens(key)
                for area in tile.areas where area.kind == kind {
                    guard let outer = area.rings.first else { continue }
                    trace.look(scene.sight, lens, outer)
                    if !trace.near(scene.sight) { continue }
                    let path = CGMutablePath()
                    trace.add(to: path, close: true)
                    for ring in area.rings.dropFirst() {
                        trace.look(scene.sight, lens, ring)
                        trace.add(to: path, close: true)
                    }
                    brush.fill(path, kind == .water ? inks.water : inks.green, evenOdd: true)
                }
            }
        }
        let rivers = CGMutablePath()
        for (key, tile) in scene.tiles {
            let lens = scene.sight.lens(key)
            for r in tile.rivers {
                trace.look(scene.sight, lens, r)
                if trace.near(scene.sight) { trace.add(to: rivers) }
            }
        }
        if !rivers.isEmpty { brush.stroke(rivers, inks.water, 5) }
    }

    private static func roads(_ brush: Brush, _ scene: MapScene, _ inks: Inks) {
        let sight = scene.sight
        let flat = sight.depth == nil
        // Una sola figura por clase y cercanía: donde se cruzan dos calles, ningún borde queda sobre la otra.
        var paths = [CGMutablePath?](repeating: nil, count: RoadKind.allCases.count * 2 * bands.count)
        var trace = Trace()
        for (key, tile) in scene.tiles {
            let lens = sight.lens(key)
            for road in tile.roads {
                if road.kind == .service && sight.scale < serviceFrom { continue }
                if road.kind == .street && sight.scale < streetsFrom && !flat { continue }
                trace.look(sight, lens, road.line)
                if !trace.near(sight) { continue }
                let band = bands.firstIndex { trace.nearest <= $0 } ?? bands.count - 1
                let slot = (road.kind.rawValue * 2 + (road.dirt ? 1 : 0)) * bands.count + band
                let path = paths[slot] ?? CGMutablePath()
                paths[slot] = path
                trace.add(to: path)
            }
        }
        let size: CGFloat = flat ? 0.34 : CGFloat(min(1.25, max(0.55, sight.scale / 0.42)))
        for edging in [true, false] {
            for kind in RoadKind.allCases.reversed() {
                for dirt in [true, false] {
                    for band in bands.indices.reversed() {
                        guard let path = paths[(kind.rawValue * 2 + (dirt ? 1 : 0)) * bands.count + band] else { continue }
                        let width = widths[kind.rawValue] * size * thin[band]
                        let ink: Tint
                        if edging { ink = inks.edge }
                        else if dirt { ink = inks.dirt }
                        else if kind.rawValue <= RoadKind.trunk.rawValue { ink = inks.big }
                        else if kind.rawValue <= RoadKind.tertiary.rawValue { ink = inks.main }
                        else { ink = inks.street }
                        brush.stroke(path, ink, edging ? width + edge : width)
                    }
                }
            }
        }
    }

    // MARK: Ruta

    private static func route(_ brush: Brush, _ scene: MapScene, _ inks: Inks) {
        guard let route = scene.route, route.points.count >= 2 else { return }
        let sight = scene.sight
        let flat = sight.depth == nil
        let size: CGFloat = flat ? 0.55 : 1
        let reach = flat ? route.lengthM : 3_000 / sight.scale
        if !flat, let behind = stretch(sight, route, scene.gone - 160 / sight.scale, scene.gone) {
            brush.stroke(behind, inks.gone, routeWidth * 0.8)
        }
        if let ahead = stretch(sight, route, scene.gone, scene.gone + reach) {
            brush.stroke(ahead, inks.routeEdge, (routeWidth + edge * 2) * size)
            brush.stroke(ahead, inks.route, routeWidth * size)
        }
        if let turn = scene.turn { arrow(brush, sight, route, turn) }
        if let goal = scene.goal, let p = sight.at(goal) { pin(brush, CGFloat(p.x), CGFloat(p.y)) }
    }

    /// La ruta de un metro a otro como se ve, o nil si no hay nada.
    private static func stretch(_ sight: MapSight, _ route: Route, _ from: Double, _ to: Double) -> CGPath? {
        let a = min(max(from, 0), route.lengthM), b = min(max(to, 0), route.lengthM)
        if b <= a { return nil }
        let path = CGMutablePath()
        var drawing = false
        func point(_ spot: Spot) {
            guard let p = sight.at(spot) else { drawing = false; return }
            let at = CGPoint(x: p.x, y: p.y)
            if drawing { path.addLine(to: at) } else { path.move(to: at) }
            drawing = true
        }
        point(route.spot(at: a))
        let first = route.segment(at: a) + 1, last = route.segment(at: b)
        if first <= last { for i in first...last where route.cumulative[i] > a && route.cumulative[i] < b { point(route.points[i]) } }
        point(route.spot(at: b))
        return path
    }

    /// La flecha blanca sobre la ruta donde se hace lo próximo.
    private static func arrow(_ brush: Brush, _ sight: MapSight, _ route: Route, _ at: Double) {
        let metres = 26 / sight.scale
        let end = min(at + metres, route.lengthM)
        guard end - at >= metres / 2, let tip = sight.at(route.spot(at: end)), let back = sight.at(route.spot(at: end - metres / 2)),
              inside(sight, tip.x, tip.y), let path = stretch(sight, route, at - metres, end) else { return }
        let size = 1 / tip.far
        brush.stroke(path, white, CGFloat(5 * size))
        let angle = atan2(tip.y - back.y, tip.x - back.x)
        let head = 11 * size
        var corners: [CGFloat] = []
        for open in [0, 2.2, -2.2] {
            corners.append(CGFloat(tip.x + head * cos(angle + open)))
            corners.append(CGFloat(tip.y + head * sin(angle + open)))
        }
        brush.fill(Brush.path(corners, close: true), white)
    }

    private static func pin(_ brush: Brush, _ x: CGFloat, _ y: CGFloat) {
        brush.shape(orange, x - 11, y - 21, x + 11, y - 21, x, y)
        brush.circle(x, y - 26, 13, orange)
        brush.circle(x, y - 26, 5.5, white)
    }

    // MARK: Gasolineras y cámaras

    private static func things(_ brush: Brush, _ scene: MapScene) {
        let sight = scene.sight
        if sight.depth != nil && sight.scale > streetsFrom {
            for (key, tile) in scene.tiles {
                let lens = sight.lens(key)
                for f in tile.fuel where MapTile.inside(f.x, f.y) {
                    if let p = lens.see(Double(f.x), Double(f.y)), inside(sight, p.x, p.y) { pump(brush, CGFloat(p.x), CGFloat(p.y), CGFloat(1 / p.far)) }
                }
            }
        }
        for camera in scene.cameras {
            if let p = sight.at(camera), inside(sight, p.x, p.y) { lens(brush, CGFloat(p.x), CGFloat(p.y)) }
        }
    }

    private static func inside(_ sight: MapSight, _ x: Double, _ y: Double) -> Bool {
        x >= 0 && x <= Double(sight.w) && y >= 0 && y <= Double(sight.h)
    }

    private static func pump(_ brush: Brush, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
        brush.ctx.saveGState()
        brush.ctx.translateBy(x: x, y: y)
        brush.ctx.scaleBy(x: size, y: size)
        brush.round(CGRect(x: -10, y: -10, width: 20, height: 20), 5, fuel)
        brush.fill(CGRect(x: -5.5, y: -6, width: 7.5, height: 12.5), white)
        brush.fill(CGRect(x: -3.8, y: -4, width: 4.1, height: 3.2), fuel)
        brush.line(white, 1.8, 2, 1, 5, 1, 5, -3, 3.5, -5)
        brush.ctx.restoreGState()
    }

    private static func lens(_ brush: Brush, _ x: CGFloat, _ y: CGFloat) {
        brush.circle(x, y, 13, white)
        brush.circle(x, y, 11, red)
        brush.round(CGRect(x: x - 6.5, y: y - 4, width: 13, height: 9), 1.6, white)
        brush.circle(x, y + 0.5, 2.6, red)
    }

    // MARK: Nombres

    private static let nameSize: CGFloat = 16
    private static let footUp: CGFloat = 22, footX: CGFloat = 96, footHalf: CGFloat = 56

    private static func names(_ brush: Brush, _ scene: MapScene, _ inks: Inks) {
        let sight = scene.sight
        let w = CGFloat(sight.w), h = CGFloat(sight.h), cx = CGFloat(sight.cx), cy = CGFloat(sight.cy)
        var used = scene.taken
        if scene.rider { used.append(CGRect(x: cx - 24, y: cy - 30, width: 48, height: 54)) }
        if !scene.left.isEmpty { used.append(CGRect(x: footX - footHalf, y: h - footUp - 26, width: 2 * footHalf, height: footUp + 26)) }
        if !scene.right.isEmpty { used.append(CGRect(x: w - footX - footHalf, y: h - footUp - 26, width: 2 * footHalf, height: footUp + 26)) }
        if !scene.foot.isEmpty { used.append(CGRect(x: cx - footX, y: h - 24, width: 2 * footX, height: 24)) }
        places(brush, scene, inks, &used)
        if sight.depth == nil || sight.scale < streetsFrom / 2 { return }

        struct Found { let name: RoadName; let x, y, dx, dy, away: Double }
        var seen: [Found] = []
        for (key, tile) in scene.tiles {
            let lens = sight.lens(key)
            for n in tile.names {
                if n.kind == .service || n.kind == .street && sight.scale < streetsFrom * 2 || !MapTile.inside(n.x, n.y) { continue }
                guard let p = lens.see(Double(n.x), Double(n.y)), inside(sight, p.x, p.y), p.far <= 1.5,
                      let q = lens.see(Double(n.x) + Double(n.dx) * 0.06, Double(n.y) + Double(n.dy) * 0.06) else { continue }
                seen.append(Found(name: n, x: p.x, y: p.y, dx: q.x - p.x, dy: q.y - p.y, away: abs(p.x - sight.cx) + abs(p.y - 150)))
            }
        }
        // Primero las vías grandes; de una calle, el nombre más cercano a la mitad de la vía por delante.
        seen.sort { $0.name.kind.rawValue != $1.name.kind.rawValue ? $0.name.kind.rawValue < $1.name.kind.rawValue : $0.away < $1.away }
        var written = Set<String>()
        for f in seen {
            if written.count >= 6 { break }
            if written.contains(f.name.name) { continue }
            var angle = atan2(f.dy, f.dx)
            if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
            let x = CGFloat(f.x), y = CGFloat(f.y)
            let box = turned(x, y, Brush.width(f.name.name, nameSize), nameSize, CGFloat(angle))
            if !shown(sight, box) || used.contains(where: { $0.intersects(box) }) { continue }
            used.append(box)
            written.insert(f.name.name)
            brush.ctx.saveGState()
            brush.ctx.translateBy(x: x, y: y)
            brush.ctx.rotate(by: CGFloat(angle))
            brush.text(f.name.name, 0, nameSize * 0.36, nameSize, inks.words, halo: inks.halo)
            brush.ctx.restoreGState()
        }
    }

    private static func places(_ brush: Brush, _ scene: MapScene, _ inks: Inks, _ used: inout [CGRect]) {
        let sight = scene.sight
        var seen: [(PlaceName, CGFloat, CGFloat)] = []
        for (key, tile) in scene.tiles {
            let lens = sight.lens(key)
            for p in tile.places where !p.name.isEmpty && MapTile.inside(p.x, p.y) {
                if sight.scale > streetsFrom * 2 ? p.kind == .city : p.kind == .suburb { continue }
                if let at = lens.see(Double(p.x), Double(p.y)), inside(sight, at.x, at.y) { seen.append((p, CGFloat(at.x), CGFloat(at.y))) }
            }
        }
        seen.sort { $0.0.kind.rawValue < $1.0.kind.rawValue }
        var written = 0
        for (place, x, y) in seen {
            if written >= 6 { break }
            let size: CGFloat = place.kind == .suburb ? nameSize : 20
            let box = turned(x, y, Brush.width(place.name, size), size, 0)
            if !shown(sight, box) || used.contains(where: { $0.intersects(box) }) { continue }
            used.append(box)
            written += 1
            brush.text(place.name, x, y + size * 0.36, size, inks.words, halo: inks.halo)
        }
    }

    /// La caja de un texto girado.
    private static func turned(_ x: CGFloat, _ y: CGFloat, _ wide: CGFloat, _ high: CGFloat, _ angle: CGFloat) -> CGRect {
        let w = (abs(cos(angle)) * wide + abs(sin(angle)) * high) / 2 + 3
        let h = (abs(sin(angle)) * wide + abs(cos(angle)) * high) / 2 + 3
        return CGRect(x: x - w, y: y - h, width: 2 * w, height: 2 * h)
    }

    /// Si la caja se ve entera; en el tablero, dentro de su vidrio redondo.
    private static func shown(_ sight: MapSight, _ box: CGRect) -> Bool {
        if box.minX < 0 || box.maxX > CGFloat(sight.w) { return false }
        if sight.depth == nil { return true }
        let r = CGFloat(sight.w) / 2
        return [box.minX, box.maxX].allSatisfy { hypot($0 - r, box.minY - r) < r }
    }

    // MARK: Motociclista y pie

    private static func rider(_ brush: Brush, _ x: CGFloat, _ y: CGFloat) {
        let whole = Brush.path([x, y - 25, x + 20, y + 19, x, y + 9, x - 20, y + 19], close: true)
        brush.stroke(whole, white, 7)
        brush.fill(whole, orange)
        brush.shape(orangeDark, x, y - 25, x, y + 9, x - 20, y + 19)
    }

    /// La hora de llegada, lo que falta y de quién es el mapa.
    private static func feet(_ brush: Brush, _ scene: MapScene, _ inks: Inks) {
        let w = CGFloat(scene.sight.w), h = CGFloat(scene.sight.h)
        let y = h - footUp
        for (text, x) in [(scene.left, footX), (scene.right, w - footX)] where !text.isEmpty {
            let half = Brush.width(text, 23) / 2 + 13
            brush.round(CGRect(x: x - half, y: y - 24, width: 2 * half, height: 33), 16.5, inks.plate)
            brush.text(text, x, y, 23, inks.words)
        }
        if !scene.foot.isEmpty { brush.text(scene.foot, w / 2, h - 8, 13, inks.words, halo: inks.halo) }
    }
}
