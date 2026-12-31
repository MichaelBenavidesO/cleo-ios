import Foundation
import CoreGraphics

/// Qué cuadros del mapa necesita una vista, una ruta o una zona. Portado de `maps/Tiles.kt`.
enum Tiles {
    /// Los cuadros que se guardan: con las calles, las vías entre pueblos y las vías entre ciudades.
    static let near = 14
    static let middle = 12
    static let far = 10
    static let levels = [near, middle, far]

    private static let besideM = 700.0
    private static let stepM = 500.0

    /// Los cuadros que toca un rectángulo del mundo cuadrado.
    static func inside(west: Double, north: Double, east: Double, south: Double, z: Int) -> [TileKey] {
        let n = 1 << z
        func cell(_ v: Double) -> Int {
            guard v.isFinite else { return 0 }
            return min(max(Int(floor(v * Double(n))), 0), n - 1)
        }
        let x0 = cell(west), x1 = cell(east), y0 = cell(north), y1 = cell(south)
        guard x1 >= x0, y1 >= y0, (x1 - x0 + 1) * (y1 - y0 + 1) <= 64 else { return [] }
        var out: [TileKey] = []
        for y in y0...y1 { for x in x0...x1 { out.append(TileKey(z: z, x: x, y: y)) } }
        return out
    }

    /// Los cuadros de la ruta, en el orden en que pasa por ellos: los grandes primero, que son pocos y dan un mapa enseguida.
    static func along(_ route: Route) -> [TileKey] {
        var seen = Set<TileKey>()
        var all: [TileKey] = []
        let total = route.metres
        for z in levels.reversed() {
            var m = 0.0
            while true {
                let (spot, _) = route.at(min(m, total))
                for east in [0.0, -besideM, besideM] {
                    for north in [0.0, -besideM, besideM] {
                        let s = Spot(latitude: spot.latitude + north / Merc.metresPerDegree,
                                     longitude: Merc.ahead(spot, 90, east).longitude)
                        let key = TileKey.of(s, z)
                        if key.real && seen.insert(key).inserted { all.append(key) }
                    }
                }
                if m >= total { break }
                m += stepM
            }
        }
        return all
    }

    /// Los cuadros a menos de `km` de `centre`, los más cercanos primero, como mucho `most`.
    static func around(_ centre: Spot, km: Double, most: Int = 3000) -> [TileKey] {
        var all: [TileKey] = []
        for z in levels.reversed() {
            let middle = TileKey.of(centre, z)
            let reach = Int(ceil(km * 1000 / (Merc.worldMetres(centre.latitude) / Double(1 << z))))
            var ring: [(Int, Int)] = []
            for dy in -reach...reach { for dx in -reach...reach { ring.append((dx, dy)) } }
            ring.sort { max(abs($0.0), abs($0.1)) < max(abs($1.0), abs($1.1)) }
            for (dx, dy) in ring {
                let key = TileKey(z: z, x: middle.x + dx, y: middle.y + dy)
                if key.real { all.append(key) }
            }
        }
        return Array(all.prefix(most))
    }
}

/// Desde dónde se ve el mapa: `eye` se dibuja en (`cx`, `cy`) de un cuadro de `w` por `h`, `heading` va arriba
/// y `scale` son los píxeles de un metro allí. Con `depth` el suelo se aleja del motociclista como en la vía
/// (más grande, más plano); sin él el mapa es plano, como en papel. Portado de `maps/MapView.kt`.
final class MapViewport {
    let eye: Spot
    let heading: Double
    let scale: Double
    let w: Int
    let h: Int
    let cx: CGFloat
    let cy: CGFloat
    let depth: Double?

    fileprivate let world: Double
    fileprivate let ex: Double
    fileprivate let ey: Double
    fileprivate let c: Double
    fileprivate let s: Double

    init(eye: Spot, heading: Double, scale: Double, w: Int, h: Int, cx: CGFloat, cy: CGFloat, depth: Double?) {
        self.eye = eye
        self.heading = heading
        self.scale = scale
        self.w = w
        self.h = h
        self.cx = cx
        self.cy = cy
        self.depth = depth
        world = Merc.worldMetres(eye.latitude)
        ex = Merc.x(eye.longitude)
        ey = Merc.y(eye.latitude)
        c = cos(heading * .pi / 180)
        s = sin(heading * .pi / 180)
    }

    /// Convierte puntos dados en unidades `unit` del mundo cuadrado, desde su esquina (`west`, `north`), al cuadro;
    /// la respuesta queda en `x`, `y` y `far`.
    final class Lens {
        private let cx: Double, cy: Double, c: Double, s: Double, depth: Double?
        private let side0: Double, up0: Double, u: Double
        private(set) var x: CGFloat = 0
        private(set) var y: CGFloat = 0
        /// Cuánto más chico se ve allí que bajo el motociclista: 1 allí, más lejos más.
        private(set) var far: CGFloat = 1

        fileprivate init(_ v: MapViewport, west: Double, north: Double, unit: Double) {
            cx = Double(v.cx); cy = Double(v.cy); c = v.c; s = v.s; depth = v.depth
            let east0 = (west - v.ex) * v.world * v.scale
            let north0 = (v.ey - north) * v.world * v.scale
            u = unit * v.world * v.scale
            side0 = east0 * v.c - north0 * v.s
            up0 = east0 * v.s + north0 * v.c
        }

        /// Falso cuando el punto queda tan atrás del motociclista que no cabe en el cuadro.
        @inline(__always)
        func see(_ px: Double, _ py: Double) -> Bool {
            let side = side0 + (px * c + py * s) * u
            let up = up0 + (px * s - py * c) * u
            let away = depth.map { 1 + up / $0 } ?? 1
            if away < MapViewport.behind { return false }
            x = CGFloat(cx + side / away)
            y = CGFloat(cy - up / away)
            far = CGFloat(away)
            return true
        }
    }

    func lens(_ tile: TileKey) -> Lens {
        Lens(self, west: Double(tile.x) * tile.side, north: Double(tile.y) * tile.side, unit: tile.side / Double(MapTile.extent))
    }

    private lazy var whole = Lens(self, west: 0, north: 0, unit: 1)

    /// El lugar de `spot` en el cuadro (x, y, far), o nil detrás del motociclista.
    func at(_ spot: Spot) -> (CGFloat, CGFloat, CGFloat)? {
        let l = whole
        guard l.see(Merc.x(spot.longitude), Merc.y(spot.latitude)) else { return nil }
        return (l.x, l.y, l.far)
    }

    /// Los cuadros de tamaño `z` que muestra el cuadro.
    func tiles(_ z: Int) -> [TileKey] {
        var west = 1.0, north = 1.0, east = 0.0, south = 0.0
        for px in [0.0, Double(w)] {
            for py in [0.0, Double(h)] {
                let t = Double(cy) - py
                let away = depth.map { 1 / (1 - t / $0) } ?? 1
                let up = t * away / scale
                let side = (px - Double(cx)) * away / scale
                let x = ex + (side * c + up * s) / world
                let y = ey - (up * c - side * s) / world
                west = min(west, x); east = max(east, x)
                north = min(north, y); south = max(south, y)
            }
        }
        return Tiles.inside(west: west, north: north, east: east, south: south, z: z)
    }

    /// El tamaño de cuadro que va con esta escala.
    var level: Int {
        if scale >= Self.nearFrom { return Tiles.near }
        if scale >= Self.middleFrom { return Tiles.middle }
        return Tiles.far
    }

    static let behind = 0.35
    static let nearFrom = 0.1
    private static let middleFrom = 0.022
    private static let dashDepth = 560.0
    /// El cuadro propio del tablero: 526×300 (el video de 528×304 lo extiende arriba a la izquierda, 1:1).
    static let dashW = 526
    static let dashH = 300
    static let dashX: CGFloat = 263
    static let dashY: CGFloat = 226
    private static let step = 1.45
    static let mostSteps = 4

    /// El mapa del tablero: el motociclista abajo en el medio, la vía de adelante hacia arriba.
    static func dash(_ eye: Spot, _ heading: Double, _ scale: Double) -> MapViewport {
        MapViewport(eye: eye, heading: heading, scale: scale, w: dashW, h: dashH, cx: dashX, cy: dashY, depth: dashDepth)
    }

    /// Todos los `points` en un mapa plano con el norte arriba.
    static func whole(_ points: [Spot], w: Int, h: Int, margin: Int) -> MapViewport {
        let xs = points.map { Merc.x($0.longitude) }
        let ys = points.map { Merc.y($0.latitude) }
        let west = xs.min() ?? 0, east = xs.max() ?? 0, north = ys.min() ?? 0, south = ys.max() ?? 0
        let middle = Spot(latitude: Merc.lat((north + south) / 2), longitude: Merc.lng((west + east) / 2))
        let metres = Merc.worldMetres(middle.latitude)
        let scale = min(Double(w - 2 * margin) / max((east - west) * metres, 300),
                        Double(h - 2 * margin) / max((south - north) * metres, 300))
        return MapViewport(eye: middle, heading: 0, scale: scale, w: w, h: h, cx: CGFloat(w) / 2, cy: CGFloat(h) / 2, depth: nil)
    }

    /// La escala para una velocidad en m/s: más rápido, más vía adelante; más cerca cuando hay un giro a
    /// `toStep` metros; y los pasos del motociclista con el joystick.
    static func scale(speed: Double, toStep: Double?, steps: Int) -> Double {
        let part = min(max((speed - slow) / (quick - slow), 0), 1)
        let own = close * pow(wide / close, part)
        let turn = (toStep.map { $0 < turnM } ?? false) ? max(own, turnScale) : own
        return turn * pow(step, Double(min(max(steps, -mostSteps), 2)))
    }

    static func steps(_ now: Int, by: Int) -> Int { min(max(now + by, -mostSteps), 2) }

    /// Un paso de `now` a `wanted`, para que el mapa no salte.
    static func ease(_ now: Double, _ wanted: Double, _ part: Double) -> Double {
        abs(wanted - now) < now * calm ? wanted : now + (wanted - now) * part
    }

    private static let slow = 7.0
    private static let quick = 27.0
    private static let close = 0.42
    private static let wide = 0.13
    private static let turnM = 260.0
    private static let turnScale = 0.5
    private static let calm = 0.01
}
