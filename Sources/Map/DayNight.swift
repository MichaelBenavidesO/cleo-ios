import Foundation

// Portado de service/DayNight.kt, service/SunPlace.kt y data/SolarClock.kt de Cleo Baquiano (AGPL-3.0).

enum MapTheme: String, CaseIterable, Identifiable {
    case auto, day, night
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Automático"
        case .day: return "Día"
        case .night: return "Noche"
        }
    }
    var about: String {
        switch self {
        case .auto: return "Claro de día, oscuro de noche, según el sol"
        case .day: return "Siempre claro"
        case .night: return "Siempre oscuro"
        }
    }
}

/// Dónde está el teléfono, solo para el sol: se guarda redondeado a una décima de grado (unos 11 km).
enum SunPlace {
    static func save(_ spot: Spot) {
        let lat = (spot.lat * 10).rounded() / 10, lng = (spot.lng * 10).rounded() / 10
        let d = UserDefaults.standard
        if d.object(forKey: "sunLat") as? Double == lat && d.object(forKey: "sunLng") as? Double == lng { return }
        d.set(lat, forKey: "sunLat")
        d.set(lng, forKey: "sunLng")
    }

    static var saved: Spot? {
        let d = UserDefaults.standard
        guard let lat = d.object(forKey: "sunLat") as? Double, let lng = d.object(forKey: "sunLng") as? Double else { return nil }
        return Spot(lat: lat, lng: lng)
    }
}

enum DayNight {
    /// ¿Es de noche para este tema? Sin lugar conocido, la zona horaria hace de lugar (15° por hora).
    static func isNight(_ theme: MapTheme, place: Spot? = SunPlace.saved, at date: Date = Date()) -> Bool {
        switch theme {
        case .day: return false
        case .night: return true
        case .auto:
            let where_ = place ?? Spot(lat: 0, lng: Double(TimeZone.current.secondsFromGMT(for: date)) / 3600 * 15)
            // Entre 0° y 6° bajo el horizonte todavía es de día.
            return elevation(where_, date) < -6
        }
    }

    /// La altura del sol en grados (ecuaciones de la calculadora solar de la NOAA, de dominio público).
    static func elevation(_ place: Spot, _ date: Date) -> Double {
        func rad(_ d: Double) -> Double { d * .pi / 180 }
        func wrap(_ v: Double, _ p: Double) -> Double { (v.truncatingRemainder(dividingBy: p) + p).truncatingRemainder(dividingBy: p) }
        let seconds = date.timeIntervalSince1970
        let t = (seconds / 86_400 + 2_440_587.5 - 2_451_545) / 36_525
        let longitude = rad(wrap(280.46646 + t * (36000.76983 + 0.0003032 * t), 360))
        let anomaly = rad(wrap(357.52911 + t * (35999.05029 - 0.0001537 * t), 360))
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let c1 = sin(anomaly) * (1.914602 - t * (0.004817 + 0.000014 * t))
        let c2 = sin(2 * anomaly) * (0.019993 - 0.000101 * t)
        let c3 = sin(3 * anomaly) * 0.000289
        let node = rad(125.04 - 1934.136 * t)
        let apparent = rad(longitude * 180 / .pi + c1 + c2 + c3 - 0.00569 - 0.00478 * sin(node))
        let mean = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let tilt = rad(mean + 0.00256 * cos(node))
        let declination = asin(sin(tilt) * sin(apparent))
        let y = tan(tilt / 2) * tan(tilt / 2)
        let e1 = y * sin(2 * longitude) - 2 * e * sin(anomaly)
        let e2 = 4 * e * y * sin(anomaly) * cos(2 * longitude)
        let e3 = 0.5 * y * y * sin(4 * longitude) + 1.25 * e * e * sin(2 * anomaly)
        let equation = 4 * (e1 + e2 - e3) * 180 / .pi
        let minutes = seconds.truncatingRemainder(dividingBy: 86_400) / 60
        let hour = rad(wrap(minutes + equation + 4 * place.lng, 1440) / 4 - 180)
        let lat = rad(place.lat)
        let height = sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(hour)
        return asin(min(1, max(-1, height))) * 180 / .pi
    }
}
