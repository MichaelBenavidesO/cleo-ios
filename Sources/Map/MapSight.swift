import Foundation

// Portado de maps/MapView.kt de Cleo Baquiano (AGPL-3.0).

/// Desde dónde se ve el mapa: `eye` queda en (`cx`, `cy`) de una imagen de `w`×`h`, `heading` va hacia arriba y `scale` son
/// los píxeles de un metro. Con `depth` el suelo se aleja como en la carretera; sin él, el mapa es plano.
struct MapSight {
    let eye: Spot
    let heading: Double
    let scale: Double
    let w: Int, h: Int
    let cx: Double, cy: Double
    let depth: Double?

    private let world: Double, ex: Double, ey: Double, c: Double, s: Double

    init(eye: Spot, heading: Double, scale: Double, w: Int, h: Int, cx: Double, cy: Double, depth: Double?) {
        self.eye = eye; self.heading = heading; self.scale = scale
        self.w = w; self.h = h; self.cx = cx; self.cy = cy; self.depth = depth
        world = World.metres(eye.lat)
        ex = World.x(eye.lng)
        ey = World.y(eye.lat)
        c = cos(heading * .pi / 180)
        s = sin(heading * .pi / 180)
    }

    struct Seen { let x: Double, y: Double, far: Double }

    /// Pasa puntos de un cuadro (en unidades `unit` desde su esquina) a la imagen.
    struct Lens {
        fileprivate let side0: Double, up0: Double, c: Double, s: Double, u: Double, cx: Double, cy: Double
        /// 1/depth, o 0 en el mapa plano.
        fileprivate let lean: Double

        /// nil cuando el punto está demasiado atrás del motociclista. `far` es cuánto más pequeño se ve allí.
        @inline(__always)
        func see(_ px: Double, _ py: Double) -> Seen? {
            let side = side0 + (px * c + py * s) * u
            let up = up0 + (px * s - py * c) * u
            let away = 1 + up * lean
            if away < 0.35 { return nil }
            return Seen(x: cx + side / away, y: cy - up / away, far: away)
        }
    }

    private func lens(west: Double, north: Double, unit: Double) -> Lens {
        let east0 = (west - ex) * world * scale
        let north0 = (ey - north) * world * scale
        return Lens(side0: east0 * c - north0 * s, up0: east0 * s + north0 * c, c: c, s: s, u: unit * world * scale,
                    cx: cx, cy: cy, lean: depth.map { 1 / $0 } ?? 0)
    }

    func lens(_ tile: TileKey) -> Lens {
        lens(west: Double(tile.x) * tile.side, north: Double(tile.y) * tile.side, unit: tile.side / Double(MapTile.extent))
    }

    /// El lugar en la imagen, o nil detrás del motociclista.
    func at(_ spot: Spot) -> Seen? { lens(west: 0, north: 0, unit: 1).see(World.x(spot.lng), World.y(spot.lat)) }

    /// Los cuadros de tamaño `z` que muestra la imagen.
    func tiles(_ z: Int) -> [TileKey] {
        var west = 1.0, north = 1.0, east = 0.0, south = 0.0
        for px in [0, Double(w)] {
            for py in [0, Double(h)] {
                let t = cy - py
                let away = depth.map { 1 / (1 - t / $0) } ?? 1
                let up = t * away / scale
                let side = (px - cx) * away / scale
                let x = ex + (side * c + up * s) / world
                let y = ey - (up * c - side * s) / world
                west = min(west, x); east = max(east, x); north = min(north, y); south = max(south, y)
            }
        }
        return Tiles.inside(west: west, north: north, east: east, south: south, z: z)
    }

    /// El tamaño de cuadro que va con esta escala.
    var level: Int { scale >= 0.1 ? Tiles.near : (scale >= 0.022 ? Tiles.middle : Tiles.far) }

    static let dashW = 526, dashH = 300

    /// El mapa del tablero: el motociclista abajo en el centro y la vía hacia arriba.
    static func dash(eye: Spot, heading: Double, scale: Double) -> MapSight {
        MapSight(eye: eye, heading: heading, scale: scale, w: dashW, h: dashH, cx: 263, cy: 226, depth: 560)
    }

    /// Todos los puntos en un mapa plano con el norte arriba.
    static func whole(_ points: [Spot], w: Int, h: Int, margin: Int) -> MapSight {
        let xs = points.map { World.x($0.lng) }, ys = points.map { World.y($0.lat) }
        let west = xs.min() ?? 0.5, east = xs.max() ?? 0.5, north = ys.min() ?? 0.5, south = ys.max() ?? 0.5
        let middle = Spot(lat: World.lat((north + south) / 2), lng: World.lng((west + east) / 2))
        let metres = World.metres(middle.lat)
        let scale = min(Double(w - 2 * margin) / max((east - west) * metres, 300), Double(h - 2 * margin) / max((south - north) * metres, 300))
        return MapSight(eye: middle, heading: 0, scale: scale, w: w, h: h, cx: Double(w) / 2, cy: Double(h) / 2, depth: nil)
    }

    static let stepsRange = -4...2

    /// La escala según la velocidad (m/s): más rápido, más vía por delante; más cerca si viene un giro; y los pasos del joystick.
    static func scale(speed: Double, toStep: Double?, steps: Int) -> Double {
        let part = min(1, max(0, (speed - 7) / 20))
        let own = 0.42 * pow(0.13 / 0.42, part)
        let turn = (toStep ?? .infinity) < 260 ? max(own, 0.5) : own
        return turn * pow(1.45, Double(min(max(steps, stepsRange.lowerBound), stepsRange.upperBound)))
    }

    /// Un paso de `now` hacia `wanted`, para que el mapa no salte.
    static func ease(_ now: Double, _ wanted: Double, _ part: Double) -> Double {
        abs(wanted - now) < now * 0.01 ? wanted : now + (wanted - now) * part
    }
}
