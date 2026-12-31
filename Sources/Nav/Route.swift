import Foundation
import CoreLocation

struct RouteStep {
    /// El número de maniobra de Valhalla.
    let type: Int
    /// La salida de la glorieta; 0 si no es una.
    let exit: Int
    let glyph: Int
    let instruction: String
    /// Lo que dice la voz: más corto que la instrucción.
    let say: String
    let street: String
    let beginIndex: Int
    let lengthM: Double
    let timeS: Double
    let isArrival: Bool

    /// Falso cuando no hay nada que hacer: la calle solo cambia de nombre o se sigue derecho.
    var matters: Bool { ![0, 1, 2, 3, 7, 8, 17, 22, 25].contains(type) }
}

struct Route {
    let id = UUID()
    let points: [CLLocationCoordinate2D]
    /// Distancia acumulada (m) hasta cada punto.
    let cumulative: [Double]
    let steps: [RouteStep]
    let lengthM: Double
    let timeS: Double
    let destinationName: String
}

enum Glyphs {
    static let straight = 0x09
    static let depart = 0x3C
    static let arrive = 0x00
    static let arriveLeft = 0x01
    static let arriveRight = 0x02
    static let recalculating = 0x1C

    /// Tipo de maniobra de Valhalla → glifo del tablero (DashManeuverGlyphs.kt).
    static func forValhalla(type: Int, roundaboutExit: Int?) -> Int {
        switch type {
        case 1, 2, 3: return depart
        case 4: return arrive
        case 5: return arriveRight
        case 6: return arriveLeft
        case 7, 8, 17, 22: return straight
        case 9: return 0x19          // ligeramente a la derecha
        case 10: return 0x15         // derecha
        case 11: return 0x17         // cerrada a la derecha
        case 12: return 0x1A         // U a la derecha
        case 13: return 0x3D         // U a la izquierda
        case 14: return 0x16         // cerrada a la izquierda
        case 15: return 0x14         // izquierda
        case 16: return 0x18         // ligeramente a la izquierda
        case 18: return 0x1D         // rampa a la derecha
        case 19: return 0x1E         // rampa a la izquierda
        case 20: return 0x07         // salida a la derecha
        case 21: return 0x08         // salida a la izquierda
        case 23: return 0x05         // mantener derecha
        case 24: return 0x06         // mantener izquierda
        case 25, 37: return 0x03     // incorporarse (por la derecha)
        case 38: return 0x04         // incorporarse por la izquierda
        case 26: return roundabout(exit: roundaboutExit ?? 1, clockwise: false)
        case 27: return straight
        default: return straight
        }
    }

    /// Glorieta: salidas 0..9 y 10..19, en sentido antihorario (se circula por la derecha).
    static func roundabout(exit: Int, clockwise: Bool) -> Int {
        let n = min(max(exit, 0), 19)
        let (low, high) = clockwise ? (0x0A, 0x50) : (0x31, 0x46)
        return n < 10 ? low + n : high + (n - 10)
    }
}

/// Rutas en moto con Valhalla (el mismo servidor que usa Cleo Baquiano en Android).
enum Valhalla {
    static let endpoint = URL(string: "https://valhalla1.openstreetmap.de/route")!

    static func route(from: CLLocationCoordinate2D, heading: Double?, to: CLLocationCoordinate2D,
                      destinationName: String, avoidHighways: Bool, excludeUnpaved: Bool) async throws -> Route {
        var start: [String: Any] = ["lat": from.latitude, "lon": from.longitude]
        if let h = heading, h >= 0 {
            start["heading"] = Int(h)
            start["heading_tolerance"] = 60
        }
        var options: [String: Any] = ["use_tolls": 1, "toll_booth_cost": 0]
        if avoidHighways { options["use_highways"] = 0 }
        if excludeUnpaved { options["exclude_unpaved"] = true }
        let body: [String: Any] = [
            "locations": [start, ["lat": to.latitude, "lon": to.longitude]],
            "costing": "motorcycle",
            "costing_options": ["motorcycle": options],
            "units": "kilometers",
            "language": "es-ES",
        ]
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await Net.fetch(req, timeout: 12)
        let reply = try JSONDecoder().decode(VReply.self, from: data)
        return build(reply.trip, destinationName: destinationName)
    }

    private static func build(_ trip: VTrip, destinationName: String) -> Route {
        var points: [CLLocationCoordinate2D] = []
        var steps: [RouteStep] = []
        for leg in trip.legs {
            let offset = max(0, points.count - (points.isEmpty ? 0 : 1))
            var legPoints = decodePolyline6(leg.shape)
            if !points.isEmpty && !legPoints.isEmpty { legPoints.removeFirst() }
            points += legPoints
            for m in leg.maneuvers {
                let street = m.street_names?.first ?? m.begin_street_names?.first ?? ""
                steps.append(RouteStep(
                    type: m.type,
                    exit: m.roundabout_exit_count ?? 0,
                    glyph: Glyphs.forValhalla(type: m.type, roundaboutExit: m.roundabout_exit_count),
                    instruction: m.instruction,
                    say: m.verbal_transition_alert_instruction ?? m.instruction,
                    street: street,
                    beginIndex: m.begin_shape_index + offset,
                    lengthM: m.length * 1000,
                    timeS: m.time,
                    isArrival: (4...6).contains(m.type)))
            }
        }
        var cumulative: [Double] = [0]
        if points.count > 1 {
            for i in 1..<points.count {
                cumulative.append(cumulative[i - 1] + Geo.distance(points[i - 1], points[i]))
            }
        }
        return Route(points: points, cumulative: cumulative, steps: steps,
                     lengthM: cumulative.last ?? trip.summary.length * 1000,
                     timeS: trip.summary.time, destinationName: destinationName)
    }

    static func decodePolyline6(_ text: String) -> [CLLocationCoordinate2D] {
        var coords: [CLLocationCoordinate2D] = []
        let bytes = Array(text.utf8)
        var index = 0
        var lat = 0
        var lon = 0
        func next() -> Int? {
            var result = 0
            var shift = 0
            while index < bytes.count {
                let b = Int(bytes[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : (result >> 1) }
            }
            return nil
        }
        while index < bytes.count {
            guard let dLat = next(), let dLon = next() else { break }
            lat += dLat
            lon += dLon
            coords.append(CLLocationCoordinate2D(latitude: Double(lat) / 1e6, longitude: Double(lon) / 1e6))
        }
        return coords
    }

    private struct VReply: Decodable { let trip: VTrip }
    private struct VTrip: Decodable {
        let legs: [VLeg]
        let summary: VSummary
    }
    private struct VSummary: Decodable {
        let length: Double
        let time: Double
    }
    private struct VLeg: Decodable {
        let shape: String
        let maneuvers: [VManeuver]
    }
    private struct VManeuver: Decodable {
        let type: Int
        let instruction: String
        let verbal_transition_alert_instruction: String?
        let street_names: [String]?
        let begin_street_names: [String]?
        let length: Double
        let time: Double
        let begin_shape_index: Int
        let roundabout_exit_count: Int?
    }
}

enum Geo {
    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = 6_371_000.0
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    /// Punto más cercano de un segmento AB a P, en metros locales. Devuelve (distancia, fracción 0..1).
    static func project(_ p: CLLocationCoordinate2D, _ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> (Double, Double) {
        let k = cos(p.latitude * .pi / 180) * 111_320.0
        let ax = (a.longitude - p.longitude) * k, ay = (a.latitude - p.latitude) * 110_540.0
        let bx = (b.longitude - p.longitude) * k, by = (b.latitude - p.latitude) * 110_540.0
        let dx = bx - ax, dy = by - ay
        let len2 = dx * dx + dy * dy
        var t = len2 > 0 ? -(ax * dx + ay * dy) / len2 : 0
        t = min(1, max(0, t))
        let cx = ax + t * dx, cy = ay + t * dy
        return (sqrt(cx * cx + cy * cy), t)
    }

    /// Un punto a `meters` metros de `from` en el rumbo `bearing`.
    static func offset(_ from: CLLocationCoordinate2D, meters: Double, bearing: Double) -> CLLocationCoordinate2D {
        let r = 6_371_000.0
        let d = meters / r
        let br = bearing * .pi / 180
        let lat1 = from.latitude * .pi / 180
        let lon1 = from.longitude * .pi / 180
        let lat2 = asin(sin(lat1) * cos(d) + cos(lat1) * sin(d) * cos(br))
        let lon2 = lon1 + atan2(sin(br) * sin(d) * cos(lat1), cos(d) - sin(lat1) * sin(lat2))
        return CLLocationCoordinate2D(latitude: lat2 * 180 / .pi, longitude: lon2 * 180 / .pi)
    }
}
