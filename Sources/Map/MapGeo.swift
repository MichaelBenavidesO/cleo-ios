import Foundation
import CoreLocation

/// Un lugar de la tierra, en grados (como `Spot` en Cleo de Android).
typealias Spot = CLLocationCoordinate2D

/// Las cuentas del mapa cuadrado de la web (Mercator): de 0 a 1 de oeste a este y de norte a sur.
/// Portado de `maps/Geo.kt`.
enum Merc {
    static let metresPerDegree = 111_320.0
    private static let roundM = 40_075_016.686

    static func x(_ lng: Double) -> Double { (lng + 180) / 360 }
    static func y(_ lat: Double) -> Double { (1 - asinh(tan(lat * .pi / 180)) / .pi) / 2 }
    static func lng(_ x: Double) -> Double { x * 360 - 180 }
    static func lat(_ y: Double) -> Double { atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi }

    /// Los metros que mide todo el ancho del mundo cuadrado en la latitud `lat`.
    static func worldMetres(_ lat: Double) -> Double { roundM * cos(lat * .pi / 180) }

    /// Metros entre dos lugares, suficiente para una calle.
    static func metres(_ a: Spot, _ b: Spot) -> Double {
        let east = (b.longitude - a.longitude) * metresPerDegree * cos((a.latitude + b.latitude) / 2 * .pi / 180)
        return hypot(east, (b.latitude - a.latitude) * metresPerDegree)
    }

    /// El rumbo de `a` a `b`, en grados desde el norte.
    static func bearing(_ a: Spot, _ b: Spot) -> Double {
        let east = (b.longitude - a.longitude) * cos((a.latitude + b.latitude) / 2 * .pi / 180)
        let deg = atan2(east, b.latitude - a.latitude) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    /// El giro más corto de un rumbo a otro, negativo a la izquierda.
    static func turn(_ a: Double, _ b: Double) -> Double {
        let raw = (b - a).truncatingRemainder(dividingBy: 360)
        if raw > 180 { return raw - 360 }
        if raw < -180 { return raw + 360 }
        return raw
    }

    /// El lugar a `metres` de `from` hacia `heading`.
    static func ahead(_ from: Spot, _ heading: Double, _ metres: Double) -> Spot {
        let h = heading * .pi / 180
        let lat = from.latitude + metres * cos(h) / metresPerDegree
        return Spot(latitude: lat, longitude: from.longitude + metres * sin(h) / (metresPerDegree * cos(from.latitude * .pi / 180)))
    }
}

extension Route {
    /// Los metros de toda la ruta.
    var metres: Double { cumulative.last ?? 0 }

    /// El índice del tramo que contiene el metro `m`; los tramos sin largo se saltan.
    func segment(_ m: Double) -> Int {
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

    /// El lugar a `m` metros del comienzo y el rumbo de la calle allí.
    func at(_ m: Double) -> (Spot, Double) {
        guard points.count >= 2 else { return (points.first ?? Spot(latitude: 0, longitude: 0), 0) }
        let i = segment(m)
        let length = cumulative[i + 1] - cumulative[i]
        let part = length > 0 ? min(max((m - cumulative[i]) / length, 0), 1) : 0
        let a = points[i], b = points[i + 1]
        let spot = Spot(latitude: a.latitude + (b.latitude - a.latitude) * part,
                        longitude: a.longitude + (b.longitude - a.longitude) * part)
        return (spot, Merc.bearing(a, b))
    }
}
