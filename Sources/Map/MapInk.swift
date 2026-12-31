import Foundation
import CoreGraphics

/// Todo lo que muestra un cuadro del mapa propio de Cleo. `gone` es cuánto de la ruta quedó atrás,
/// `turn` el metro de la ruta donde se hace lo próximo. Portado de `MapScene` en `maps/MapInk.kt`.
struct MapScene {
    let view: MapViewport
    let tiles: [(TileKey, MapTile)]
    let night: Bool
    var route: Route?
    var gone: Double = 0
    var turn: Double?
    var goal: Spot?
    var cameras: [Spot] = []
    var rider = true
    var left = ""
    var right = ""
    var foot = ""
    /// Las partes del cuadro que ocupan las tarjetas de Cleo, donde no se escribe ningún nombre.
    var taken: [CGRect] = []
}

extension MapScene {
    /// Lo que distingue este cuadro de otro: con la misma marca, el dibujo sale igual.
    var mark: String {
        String(format: "%.6f %.6f %.0f %.3f %.0f ", view.eye.latitude, view.eye.longitude, view.heading, view.scale, gone)
            + "\(route?.id.uuidString ?? "") \(turn ?? 0) \(goal?.latitude ?? 0) \(cameras.count) \(night) \(left) \(right) \(foot) \(tiles.count) "
    }
}

/// Dibuja el mapa. Colores planos y líneas gruesas: el tablero lo recibe como video, pocos cuadros por segundo.
/// Portado de `maps/MapInk.kt`, con CoreGraphics en un contexto con y hacia abajo.
enum MapInk {
    struct Inks {
        let ground, green, water, edge, street, main, big, dirt, words, halo, route, routeEdge, gone, plate: CGColor
    }

    static let day = Inks(
        ground: ink(0xFFEDEAE0), green: ink(0xFFCFE3C0), water: ink(0xFFA9CFE8), edge: ink(0xFFC9C3B2), street: ink(0xFFFFFFFF),
        main: ink(0xFFFFFFFF), big: ink(0xFFFFD98A), dirt: ink(0xFFE3CFA8), words: ink(0xFF26332C), halo: ink(0xFFFAF8F2),
        route: ink(0xFF2F6FE4), routeEdge: ink(0xFF163E8C), gone: ink(0xFF9FA8A2), plate: ink(0xE6FAF8F2))
    static let night = Inks(
        ground: ink(0xFF10211B), green: ink(0xFF173329), water: ink(0xFF183C52), edge: ink(0xFF0A1612), street: ink(0xFF486459),
        main: ink(0xFF759685), big: ink(0xFFC09B4E), dirt: ink(0xFF55503A), words: ink(0xFFF2F0E6), halo: ink(0xFF10211B),
        route: ink(0xFF4C8DFF), routeEdge: ink(0xFF0B2350), gone: ink(0xFF48584F), plate: ink(0xE610211B))

    static let orange = ink(0xFFF2812E)
    static let orangeDark = ink(0xFFD0661A)
    static let white = ink(0xFFFFFFFF)
    static let red = ink(0xFFD8322A)
    private static let fuelInk = ink(0xFF3F7D5E)

    /// El ancho de cada clase de calle donde está el motociclista; más lejos, menos.
    private static let widths: [CGFloat] = [13, 12, 11, 9.5, 8, 6, 3.4]
    private static let bands: [CGFloat] = [1.12, 1.4, .greatestFiniteMagnitude]
    private static let thin: [CGFloat] = [1, 0.78, 0.58]
    private static let edgeW: CGFloat = 2.6
    private static let routeW: CGFloat = 11
    private static let streetsFrom = 0.15
    private static let serviceFrom = 0.33
    private static let margin: CGFloat = 30
    private static let namesMost = 6
    private static let placesMost = 6
    private static let unit = 60.0
    private static let riverW: CGFloat = 5
    private static let flatW: CGFloat = 0.34
    private static let widthsAt = 0.42
    private static let leastW = 0.55
    private static let mostW = 1.25
    private static let flatRoute: CGFloat = 0.55
    private static let aheadPx = 3000.0
    private static let behindPx = 160.0
    private static let goneW: CGFloat = 0.8
    private static let arrowPx = 26.0
    private static let arrowW: CGFloat = 5
    private static let arrowHead: CGFloat = 11
    private static let arrowOpen: CGFloat = 2.2
    private static let namesFar: CGFloat = 1.5
    private static let aimY: CGFloat = 150
    private static let nameSize: CGFloat = 16
    private static let base: CGFloat = 0.36
    private static let whole = 1000.0
    private static let placeSize: CGFloat = 20
    static let footUp: CGFloat = 22
    static let footX: CGFloat = 96
    static let footSize: CGFloat = 23
    private static let footHalf: CGFloat = 56

    /// Dibuja la escena en `ctx`, que ya tiene y hacia abajo y el origen arriba a la izquierda.
    /// `fill` es el tamaño real del contexto (el video de 528×304 extiende el cuadro de 526×300).
    static func render(_ scene: MapScene, in ctx: CGContext, fill: CGSize? = nil) {
        let inks = scene.night ? night : day
        ctx.setFillColor(inks.ground)
        ctx.fill(CGRect(origin: .zero, size: fill ?? CGSize(width: scene.view.w, height: scene.view.h)))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        areas(ctx, scene, inks)
        roads(ctx, scene, inks)
        route(ctx, scene, inks)
        things(ctx, scene)
        names(ctx, scene, inks)
        if scene.rider { rider(ctx, scene.view.cx, scene.view.cy) }
        feet(ctx, scene, inks)
    }

    /// Un contexto de mapa de bits con y hacia abajo, del tamaño pedido.
    static func bitmap(width: Int, height: Int) -> CGContext? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .medium
        ctx.setShouldAntialias(true)
        return ctx
    }

    // MARK: Pinceles

    private static func stroke(_ ctx: CGContext, _ path: CGPath, _ color: CGColor, _ width: CGFloat) {
        ctx.addPath(path)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.strokePath()
    }

    private static func fillPath(_ ctx: CGContext, _ path: CGPath, _ color: CGColor, evenOdd: Bool = false) {
        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath(using: evenOdd ? .evenOdd : .winding)
    }

    private static func circle(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    private static func shape(_ p: [CGFloat], close: Bool = true) -> CGPath {
        let path = CGMutablePath()
        var i = 0
        while i + 1 < p.count {
            if i == 0 { path.move(to: CGPoint(x: p[0], y: p[1])) } else { path.addLine(to: CGPoint(x: p[i], y: p[i + 1])) }
            i += 2
        }
        if close { path.closeSubpath() }
        return path
    }

    // MARK: Áreas y ríos

    private static func areas(_ ctx: CGContext, _ scene: MapScene, _ inks: Inks) {
        for kind in [AreaKind.green, AreaKind.water] {
            let color = kind == .water ? inks.water : inks.green
            for (key, tile) in scene.tiles {
                let lens = scene.view.lens(key)
                for area in tile.areas where area.kind == kind {
                    guard let first = area.rings.first, near(scene.view, lens, first) else { continue }
                    let path = CGMutablePath()
                    for ring in area.rings { trace(path, lens, ring, close: true) }
                    fillPath(ctx, path, color, evenOdd: true)
                }
            }
        }
        let rivers = CGMutablePath()
        for (key, tile) in scene.tiles {
            let lens = scene.view.lens(key)
            for r in tile.rivers where near(scene.view, lens, r.line) { trace(rivers, lens, r.line) }
        }
        if !rivers.isEmpty { stroke(ctx, rivers, inks.water, riverW) }
    }

    /// Si alguna parte de la línea puede caer en el cuadro: su caja, vista punto por punto, toca la del cuadro.
    private static func near(_ view: MapViewport, _ lens: MapViewport.Lens, _ line: [Int16]) -> Bool {
        var west = CGFloat.greatestFiniteMagnitude, east = -CGFloat.greatestFiniteMagnitude
        var north = CGFloat.greatestFiniteMagnitude, south = -CGFloat.greatestFiniteMagnitude
        var i = 0
        while i + 1 < line.count {
            if lens.see(Double(line[i]), Double(line[i + 1])) {
                west = min(west, lens.x); east = max(east, lens.x)
                north = min(north, lens.y); south = max(south, lens.y)
            }
            i += 2
        }
        return west < CGFloat(view.w) + margin && east > -margin && north < CGFloat(view.h) + margin && south > -margin
    }

    private static func trace(_ path: CGMutablePath, _ lens: MapViewport.Lens, _ line: [Int16], close: Bool = false) {
        var drawing = false
        var i = 0
        while i + 1 < line.count {
            defer { i += 2 }
            if !lens.see(Double(line[i]), Double(line[i + 1])) {
                if !close { drawing = false }
                continue
            }
            let p = CGPoint(x: lens.x, y: lens.y)
            if drawing { path.addLine(to: p) } else { path.move(to: p) }
            drawing = true
        }
        if close && drawing { path.closeSubpath() }
    }

    // MARK: Calles

    private static let groupPoints = 120

    /// Como `trace`, sin los tramos que quedan fuera del cuadro ni los puntos pegados al anterior.
    private static func traceRoad(_ path: CGMutablePath, _ view: MapViewport, _ lens: MapViewport.Lens, _ line: [Int16]) {
        let least = -margin, right = CGFloat(view.w) + margin, bottom = CGFloat(view.h) + margin
        var last: CGPoint?
        var drawing = false
        var i = 0
        while i + 1 < line.count {
            defer { i += 2 }
            guard lens.see(Double(line[i]), Double(line[i + 1])) else {
                last = nil
                drawing = false
                continue
            }
            let p = CGPoint(x: lens.x, y: lens.y)
            guard let a = last else {
                last = p
                continue
            }
            if abs(p.x - a.x) + abs(p.y - a.y) < 1.2 && i + 3 < line.count { continue }
            last = p
            if (a.x < least && p.x < least) || (a.x > right && p.x > right) || (a.y < least && p.y < least) || (a.y > bottom && p.y > bottom) {
                drawing = false
                continue
            }
            if !drawing { path.move(to: a) }
            path.addLine(to: p)
            drawing = true
        }
    }

    private static func roads(_ ctx: CGContext, _ scene: MapScene, _ inks: Inks) {
        let view = scene.view
        let kinds = RoadKind.allCases.count
        // Un trazo por clase y cercanía: donde dos calles se cruzan, ningún borde queda encima de la otra.
        // En grupos pequeños: CoreGraphics tarda mucho más en un trazo de miles de calles que en muchos de unas pocas,
        // y con colores sólidos el dibujo es el mismo.
        var paths = [[CGMutablePath]](repeating: [], count: kinds * 2 * bands.count)
        var points = [Int](repeating: 0, count: kinds * 2 * bands.count)
        let flat = view.depth == nil
        for (key, tile) in scene.tiles {
            let lens = view.lens(key)
            for road in tile.roads {
                if road.kind == .service && view.scale < serviceFrom { continue }
                if road.kind == .street && view.scale < streetsFrom && !flat { continue }
                if !near(view, lens, road.line) { continue }
                let n = nearest(view, lens, road.line)
                let band = bands.firstIndex { n <= $0 } ?? (bands.count - 1)
                let slot = (road.kind.rawValue * 2 + (road.dirt ? 1 : 0)) * bands.count + band
                if paths[slot].isEmpty || points[slot] > groupPoints {
                    paths[slot].append(CGMutablePath())
                    points[slot] = 0
                }
                points[slot] += road.line.count / 2
                traceRoad(paths[slot][paths[slot].count - 1], view, lens, road.line)
            }
        }
        let size: CGFloat = flat ? flatW : CGFloat(min(max(view.scale / widthsAt, leastW), mostW))
        for edge in [true, false] {
            for kind in RoadKind.allCases.reversed() {
                for dirt in [true, false] {
                    for band in (0..<bands.count).reversed() {
                        let group = paths[(kind.rawValue * 2 + (dirt ? 1 : 0)) * bands.count + band]
                        if group.isEmpty { continue }
                        let width = widths[kind.rawValue] * size * thin[band]
                        let color: CGColor
                        if edge { color = inks.edge } else if dirt { color = inks.dirt } else if kind <= .trunk { color = inks.big } else if kind <= .tertiary { color = inks.main } else { color = inks.street }
                        for path in group { stroke(ctx, path, color, edge ? width + edgeW : width) }
                    }
                }
            }
        }
    }

    /// Qué tan lejos está el punto más cercano de la línea en el cuadro.
    private static func nearest(_ view: MapViewport, _ lens: MapViewport.Lens, _ line: [Int16]) -> CGFloat {
        var least = CGFloat.greatestFiniteMagnitude
        let bottom = CGFloat(view.h) + margin
        var i = 0
        while i + 1 < line.count {
            if lens.see(Double(line[i]), Double(line[i + 1])) && lens.y < bottom && lens.far < least { least = lens.far }
            i += 2
        }
        return least
    }

    // MARK: Ruta

    private static func route(_ ctx: CGContext, _ scene: MapScene, _ inks: Inks) {
        guard let route = scene.route, route.points.count >= 2 else { return }
        let view = scene.view
        let flat = view.depth == nil
        let size: CGFloat = flat ? flatRoute : 1
        let reach = flat ? route.metres : aheadPx / view.scale
        if !flat, let behind = stretch(view, route, scene.gone - behindPx / view.scale, scene.gone) {
            stroke(ctx, behind, inks.gone, routeW * goneW)
        }
        if let ahead = stretch(view, route, scene.gone, scene.gone + reach) {
            stroke(ctx, ahead, inks.routeEdge, (routeW + edgeW * 2) * size)
            stroke(ctx, ahead, inks.route, routeW * size)
        }
        if let t = scene.turn { arrow(ctx, view, route, t) }
        if let g = scene.goal, let p = view.at(g) { goal(ctx, p.0, p.1) }
    }

    /// La ruta de un metro a otro como se ve, o nil si no hay nada de ella.
    private static func stretch(_ view: MapViewport, _ route: Route, _ from: Double, _ to: Double) -> CGPath? {
        let a = min(max(from, 0), route.metres)
        let b = min(max(to, 0), route.metres)
        if b <= a { return nil }
        let path = CGMutablePath()
        var drawing = false
        func point(_ spot: Spot) {
            guard let p = view.at(spot) else { drawing = false; return }
            let pt = CGPoint(x: p.0, y: p.1)
            if drawing { path.addLine(to: pt) } else { path.move(to: pt) }
            drawing = true
        }
        point(route.at(a).0)
        let sa = route.segment(a), sb = route.segment(b)
        if sb >= sa + 1 {
            for i in (sa + 1)...sb where route.cumulative[i] > a && route.cumulative[i] < b { point(route.points[i]) }
        }
        point(route.at(b).0)
        return path.isEmpty ? nil : path
    }

    /// La flecha blanca sobre la ruta donde se hace lo próximo.
    private static func arrow(_ ctx: CGContext, _ view: MapViewport, _ route: Route, _ at: Double) {
        let metres = arrowPx / view.scale
        let end = min(at + metres, route.metres)
        if end - at < metres / 2 { return }
        guard let tip = view.at(route.at(end).0), let back = view.at(route.at(end - metres / 2).0) else { return }
        if tip.1 < 0 || tip.1 > CGFloat(view.h) || tip.0 < 0 || tip.0 > CGFloat(view.w) { return }
        guard let path = stretch(view, route, at - metres, end) else { return }
        let size = 1 / tip.2
        stroke(ctx, path, white, arrowW * size)
        let angle = atan2(tip.1 - back.1, tip.0 - back.0)
        let head = arrowHead * size
        let tri = shape([
            tip.0 + head * cos(angle), tip.1 + head * sin(angle),
            tip.0 + head * cos(angle + arrowOpen), tip.1 + head * sin(angle + arrowOpen),
            tip.0 + head * cos(angle - arrowOpen), tip.1 + head * sin(angle - arrowOpen),
        ])
        fillPath(ctx, tri, white)
    }

    private static func goal(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat) {
        fillPath(ctx, shape([x - 11, y - 21, x + 11, y - 21, x, y]), orange)
        circle(ctx, x, y - 26, 13, orange)
        circle(ctx, x, y - 26, 5.5, white)
    }

    // MARK: Gasolineras y cámaras

    private static func things(_ ctx: CGContext, _ scene: MapScene) {
        let view = scene.view
        if view.depth != nil && view.scale > streetsFrom {
            for (key, tile) in scene.tiles {
                let lens = view.lens(key)
                for f in tile.fuel where Int(f.x) >= 0 && Int(f.x) < MapTile.extent && Int(f.y) >= 0 && Int(f.y) < MapTile.extent {
                    if lens.see(Double(f.x), Double(f.y)) && inside(view, lens.x, lens.y) { pump(ctx, lens.x, lens.y, 1 / lens.far) }
                }
            }
        }
        for camera in scene.cameras {
            if let p = view.at(camera), inside(view, p.0, p.1) { cameraMark(ctx, p.0, p.1) }
        }
    }

    private static func inside(_ view: MapViewport, _ x: CGFloat, _ y: CGFloat) -> Bool {
        x >= 0 && x <= CGFloat(view.w) && y >= 0 && y <= CGFloat(view.h)
    }

    private static func pump(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: size, y: size)
        fillPath(ctx, CGPath(roundedRect: CGRect(x: -10, y: -10, width: 20, height: 20), cornerWidth: 5, cornerHeight: 5, transform: nil), fuelInk)
        ctx.setFillColor(white)
        ctx.fill(CGRect(x: -5.5, y: -6, width: 7.5, height: 12.5))
        ctx.setFillColor(fuelInk)
        ctx.fill(CGRect(x: -3.8, y: -4, width: 4.1, height: 3.2))
        stroke(ctx, shape([2, 1, 5, 1, 5, -3, 3.5, -5], close: false), white, 1.8)
        ctx.restoreGState()
    }

    /// El aviso de una cámara de velocidad: un círculo rojo con una cámara blanca.
    static func cameraMark(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat) {
        circle(ctx, x, y, 13, white)
        circle(ctx, x, y, 11, red)
        fillPath(ctx, CGPath(roundedRect: CGRect(x: x - 6.5, y: y - 4, width: 13, height: 9), cornerWidth: 1.6, cornerHeight: 1.6, transform: nil), white)
        circle(ctx, x, y + 0.5, 2.6, red)
    }

    // MARK: Nombres

    private static func names(_ ctx: CGContext, _ scene: MapScene, _ inks: Inks) {
        let view = scene.view
        let w = CGFloat(view.w), h = CGFloat(view.h)
        var used: [CGRect] = []
        used += scene.taken
        if scene.rider { used.append(CGRect(x: view.cx - 24, y: view.cy - 30, width: 48, height: 54)) }
        if !scene.left.isEmpty { used.append(CGRect(x: footX - footHalf, y: h - footUp - 26, width: footHalf * 2, height: footUp + 26)) }
        if !scene.right.isEmpty { used.append(CGRect(x: w - footX - footHalf, y: h - footUp - 26, width: footHalf * 2, height: footUp + 26)) }
        if !scene.foot.isEmpty { used.append(CGRect(x: view.cx - footX, y: h - 24, width: footX * 2, height: 24)) }
        places(ctx, scene, inks, &used)
        if view.depth == nil || view.scale < streetsFrom / 2 { return }
        var seen: [(RoadName, CGFloat, CGFloat, CGFloat, CGFloat)] = []
        for (key, tile) in scene.tiles {
            let lens = view.lens(key)
            for n in tile.names {
                if n.kind == .service || (n.kind == .street && view.scale < streetsFrom * 2) { continue }
                guard Int(n.x) >= 0 && Int(n.x) < MapTile.extent && Int(n.y) >= 0 && Int(n.y) < MapTile.extent,
                      lens.see(Double(n.x), Double(n.y)) else { continue }
                let x = lens.x, y = lens.y
                if !inside(view, x, y) || lens.far > namesFar { continue }
                if lens.see(Double(n.x) + Double(n.dx) * unit / whole, Double(n.y) + Double(n.dy) * unit / whole) {
                    seen.append((n, x, y, lens.x - x, lens.y - y))
                }
            }
        }
        // Las vías grandes primero, y de una calle el nombre más cerca del medio de la vía de adelante.
        seen.sort { a, b in
            if a.0.kind != b.0.kind { return a.0.kind < b.0.kind }
            return abs(a.1 - view.cx) + abs(a.2 - aimY) < abs(b.1 - view.cx) + abs(b.2 - aimY)
        }
        var written = Set<String>()
        for (name, x, y, dx, dy) in seen {
            if written.count >= namesMost { break }
            if written.contains(name.name) { continue }
            let wide = Letters.width(name.name, .bold, nameSize)
            var angle = atan2(dy, dx)
            if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
            let b = box(x, y, wide, nameSize, angle)
            if !shown(view, b) || used.contains(where: { $0.intersects(b) }) { continue }
            used.append(b)
            written.insert(name.name)
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.rotate(by: angle)
            Letters.draw(ctx, name.name, x: 0, y: nameSize * base, size: nameSize, color: inks.words, halo: inks.halo)
            ctx.restoreGState()
        }
    }

    private static func places(_ ctx: CGContext, _ scene: MapScene, _ inks: Inks, _ used: inout [CGRect]) {
        let view = scene.view
        var seen: [(PlaceName, CGFloat, CGFloat)] = []
        for (key, tile) in scene.tiles {
            let lens = view.lens(key)
            for p in tile.places {
                let wanted = view.scale > streetsFrom * 2 ? p.kind != .city : p.kind != .suburb
                guard wanted, !p.name.isEmpty, Int(p.x) >= 0 && Int(p.x) < MapTile.extent && Int(p.y) >= 0 && Int(p.y) < MapTile.extent else { continue }
                if lens.see(Double(p.x), Double(p.y)) && inside(view, lens.x, lens.y) { seen.append((p, lens.x, lens.y)) }
            }
        }
        var written = 0
        for (place, x, y) in seen.sorted(by: { $0.0.kind < $1.0.kind }) {
            if written >= placesMost { break }
            let size = place.kind == .suburb ? nameSize : placeSize
            let b = box(x, y, Letters.width(place.name, .bold, size), size, 0)
            if !shown(view, b) || used.contains(where: { $0.intersects(b) }) { continue }
            used.append(b)
            written += 1
            Letters.draw(ctx, place.name, x: x, y: y + size * base, size: size, color: inks.words, halo: inks.halo)
        }
    }

    /// La caja de un texto de `wide` por `high` girado `angle`.
    private static func box(_ x: CGFloat, _ y: CGFloat, _ wide: CGFloat, _ high: CGFloat, _ angle: CGFloat) -> CGRect {
        let w = (abs(cos(angle)) * wide + abs(sin(angle)) * high) / 2 + 3
        let h = (abs(sin(angle)) * wide + abs(cos(angle)) * high) / 2 + 3
        return CGRect(x: x - w, y: y - h, width: 2 * w, height: 2 * h)
    }

    /// Si toda la caja está en el cuadro; en el tablero, dentro de su vidrio redondo.
    private static func shown(_ view: MapViewport, _ b: CGRect) -> Bool {
        if b.minX < 0 || b.maxX > CGFloat(view.w) { return false }
        if view.depth == nil { return true }
        let r = CGFloat(view.w) / 2
        return [b.minX, b.maxX].allSatisfy { hypot($0 - r, b.minY - r) < r }
    }

    // MARK: Motociclista y pie

    /// La flecha naranja del motociclista, con borde blanco.
    static func rider(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat) {
        let p = shape([x, y - 25, x + 20, y + 19, x, y + 9, x - 20, y + 19])
        stroke(ctx, p, white, 7)
        fillPath(ctx, p, orange)
        fillPath(ctx, shape([x, y - 25, x, y + 9, x - 20, y + 19]), orangeDark)
    }

    /// La hora de llegada, la distancia que falta y de quién es el mapa, al pie del vidrio.
    private static func feet(_ ctx: CGContext, _ scene: MapScene, _ inks: Inks) {
        let y = CGFloat(scene.view.h) - footUp
        for (text, x) in [(scene.left, footX), (scene.right, CGFloat(scene.view.w) - footX)] where !text.isEmpty {
            let half = Letters.width(text, .bold, footSize) / 2 + 13
            fillPath(ctx, CGPath(roundedRect: CGRect(x: x - half, y: y - 24, width: half * 2, height: 33), cornerWidth: 16.5, cornerHeight: 16.5, transform: nil), inks.plate)
            Letters.draw(ctx, text, x: x, y: y, size: footSize, color: inks.words)
        }
        if !scene.foot.isEmpty {
            Letters.draw(ctx, scene.foot, x: CGFloat(scene.view.w) / 2, y: CGFloat(scene.view.h) - 8, size: 13, color: inks.words, halo: inks.halo)
        }
    }
}
