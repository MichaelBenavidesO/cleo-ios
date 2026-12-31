import Foundation
import CoreLocation

// Portado de maps/Geo.kt, maps/Route.kt y maps/Tiles.kt de Cleo Baquiano (AGPL-3.0).

typealias Spot = CLLocationCoordinate2D

extension CLLocationCoordinate2D {
    var lat: Double { latitude }
    var lng: Double { longitude }
    init(lat: Double, lng: Double) { self.init(latitude: lat, longitude: lng) }
}

/// Las cuentas del globo que necesita el mapa. El "mundo cuadrado" va de 0 a 1, de oeste a este y de norte a sur.
enum World {
    static let metresPerDegree = 111_320.0
    private static let round = 40_075_016.686

    static func x(_ lng: Double) -> Double { (lng + 180) / 360 }
    static func y(_ lat: Double) -> Double { (1 - asinh(tan(lat * .pi / 180)) / .pi) / 2 }
    static func lng(_ x: Double) -> Double { x * 360 - 180 }
    static func lat(_ y: Double) -> Double { atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi }
    /// Los metros que mide todo el ancho del mundo a esa latitud.
    static func metres(_ lat: Double) -> Double { round * cos(lat * .pi / 180) }

    /// Metros entre dos lugares cercanos (rápida, suficiente para una vía).
    static func distance(_ a: Spot, _ b: Spot) -> Double {
        let east = (b.lng - a.lng) * metresPerDegree * cos((a.lat + b.lat) / 2 * .pi / 180)
        return hypot(east, (b.lat - a.lat) * metresPerDegree)
    }

    static func bearing(_ a: Spot, _ b: Spot) -> Double {
        let east = (b.lng - a.lng) * cos((a.lat + b.lat) / 2 * .pi / 180)
        return (atan2(east, b.lat - a.lat) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// El giro más corto del rumbo `a` al `b`; negativo a la izquierda.
    static func turn(_ a: Double, _ b: Double) -> Double {
        let raw = (b - a).truncatingRemainder(dividingBy: 360)
        return raw > 180 ? raw - 360 : (raw < -180 ? raw + 360 : raw)
    }

    static func ahead(_ from: Spot, heading: Double, metres: Double) -> Spot {
        let h = heading * .pi / 180
        return Spot(lat: from.lat + metres * cos(h) / metresPerDegree,
                    lng: from.lng + metres * sin(h) / (metresPerDegree * cos(from.lat * .pi / 180)))
    }
}

extension Route {
    /// El tramo que contiene el metro `m`.
    func segment(at m: Double) -> Int {
        guard cumulative.count >= 2 else { return 0 }
        var low = 0
        var high = cumulative.count - 2
        while low < high {
            let middle = (low + high + 1) / 2
            if cumulative[middle] <= m { low = middle } else { high = middle - 1 }
        }
        while low > 0 && cumulative[low + 1] == cumulative[low] { low -= 1 }
        return low
    }

    /// El lugar que está a `m` metros del comienzo.
    func spot(at m: Double) -> Spot {
        guard points.count >= 2 else { return points.first ?? Spot(lat: 0, lng: 0) }
        let i = segment(at: m)
        let length = cumulative[i + 1] - cumulative[i]
        let part = length > 0 ? min(1, max(0, (m - cumulative[i]) / length)) : 0
        let a = points[i], b = points[i + 1]
        return Spot(lat: a.lat + (b.lat - a.lat) * part, lng: a.lng + (b.lng - a.lng) * part)
    }
}

/// Qué cuadros del mapa hacen falta para una vista, una ruta o una zona.
enum Tiles {
    /// Con las calles, con las vías entre pueblos y con las vías entre ciudades.
    static let near = 14, middle = 12, far = 10
    /// Lo máximo que se baja de una vez de OpenFreeMap.
    static let most = 3_000
    static let mostBytes = 50_000_000
    private static let beside = 700.0
    private static let step = 500.0

    static func inside(west: Double, north: Double, east: Double, south: Double, z: Int) -> [TileKey] {
        let n = 1 << z
        func cell(_ v: Double) -> Int { min(max(Int((v * Double(n)).rounded(.down)), 0), n - 1) }
        var all: [TileKey] = []
        for y in cell(north)...max(cell(north), cell(south)) {
            for x in cell(west)...max(cell(west), cell(east)) { all.append(TileKey(z: z, x: x, y: y)) }
        }
        return all
    }

    /// Los cuadros de la ruta: primero los grandes, que son pocos y dan mapa enseguida.
    static func along(_ route: Route) -> [TileKey] {
        var seen = Set<TileKey>()
        var all: [TileKey] = []
        for z in [far, middle, near] {
            var m = 0.0
            while true {
                let spot = route.spot(at: min(m, route.lengthM))
                for east in [0, -beside, beside] {
                    for north in [0, -beside, beside] {
                        let at = Spot(lat: spot.lat + north / World.metresPerDegree, lng: World.ahead(spot, heading: 90, metres: east).lng)
                        let key = TileKey.of(at, z)
                        if key.real && seen.insert(key).inserted { all.append(key) }
                    }
                }
                if m >= route.lengthM { break }
                m += step
            }
        }
        return all
    }

    /// Los cuadros a `km` de un lugar, primero los más cercanos.
    static func around(_ centre: Spot, km: Int) -> [TileKey] {
        var all: [TileKey] = []
        for z in [far, middle, near] {
            let mid = TileKey.of(centre, z)
            let reach = Int((Double(km) * 1000 / (World.metres(centre.lat) / Double(1 << z))).rounded(.up))
            var ring: [(Int, Int)] = []
            for dy in -reach...reach { for dx in -reach...reach { ring.append((dx, dy)) } }
            ring.sort { max(abs($0.0), abs($0.1)) < max(abs($1.0), abs($1.1)) }
            all += ring.map { TileKey(z: z, x: mid.x + $0.0, y: mid.y + $0.1) }
        }
        return Array(all.filter { $0.real }.prefix(most))
    }
}
