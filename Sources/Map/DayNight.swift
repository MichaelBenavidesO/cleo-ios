import Foundation
import CoreLocation

/// El tema del mapa que eligió el motociclista.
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

/// Qué tan alto está el sol en un lugar y un instante (ecuaciones de la calculadora solar de NOAA).
/// Portado de `data/SolarClock.kt`.
enum SolarClock {
    private static func wrap(_ v: Double, _ period: Double) -> Double {
        let r = v.truncatingRemainder(dividingBy: period)
        return r < 0 ? r + period : r
    }

    private static func rad(_ d: Double) -> Double { d * .pi / 180 }
    private static func deg(_ r: Double) -> Double { r * 180 / .pi }

    /// La altura del sol en grados sobre el horizonte (negativa: debajo) en `lat`/`lng` (este positivo).
    static func elevationDeg(lat: Double, lng: Double, date: Date) -> Double {
        let epochMs = date.timeIntervalSince1970 * 1000
        let julianDay = epochMs / 86_400_000.0 + 2_440_587.5
        let t = (julianDay - 2_451_545.0) / 36_525.0

        let meanLongitude = rad(wrap(280.46646 + t * (36000.76983 + 0.0003032 * t), 360))
        let meanAnomaly = rad(wrap(357.52911 + t * (35999.05029 - 0.0001537 * t), 360))
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)

        let centre = sin(meanAnomaly) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2 * meanAnomaly) * (0.019993 - 0.000101 * t)
            + sin(3 * meanAnomaly) * 0.000289
        let trueLongitude = deg(meanLongitude) + centre
        let node = rad(125.04 - 1934.136 * t)
        let apparentLongitude = rad(trueLongitude - 0.00569 - 0.00478 * sin(node))

        let meanObliquity = 23.0 + (26.0 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60.0) / 60.0
        let obliquity = rad(meanObliquity + 0.00256 * cos(node))
        let declination = asin(sin(obliquity) * sin(apparentLongitude))

        let y = pow(tan(obliquity / 2), 2)
        var eq = y * sin(2 * meanLongitude)
        eq -= 2 * eccentricity * sin(meanAnomaly)
        eq += 4 * eccentricity * y * sin(meanAnomaly) * cos(2 * meanLongitude)
        eq -= 0.5 * y * y * sin(4 * meanLongitude)
        eq -= 1.25 * eccentricity * eccentricity * sin(2 * meanAnomaly)
        let equationOfTimeMin = 4.0 * deg(eq)

        let minutesUtc = wrap(epochMs, 86_400_000) / 60_000.0
        let trueSolarMin = wrap(minutesUtc + equationOfTimeMin + 4.0 * lng, 1440)
        let hourAngle = rad(trueSolarMin / 4.0 - 180)

        let latRad = rad(lat)
        let sinElevation = sin(latRad) * sin(declination) + cos(latRad) * cos(declination) * cos(hourAngle)
        return deg(asin(min(max(sinElevation, -1), 1)))
    }

    /// Luz u oscuridad, con una banda muerta para que el tema no salte en el atardecer y el amanecer:
    /// sobre 0° hay luz, bajo −6° está oscuro y en medio queda como estaba.
    static func isLight(elevationDeg: Double, previouslyLight: Bool) -> Bool {
        if elevationDeg > 0 { return true }
        if elevationDeg < -6 { return false }
        return previouslyLight
    }
}

/// Día o noche para el mapa. En Automático va por el sol donde está el teléfono; sin lugar conocido,
/// la zona horaria hace de lugar (15° por hora sobre el ecuador). Portado de `service/DayNight.kt`.
enum DayNight {
    static func isNight(theme: MapTheme, date: Date, place: Spot?, utcOffsetS: Int, wasNight: Bool) -> Bool {
        switch theme {
        case .day: return false
        case .night: return true
        case .auto:
            let where_ = place ?? standIn(utcOffsetS)
            let e = SolarClock.elevationDeg(lat: where_.latitude, lng: where_.longitude, date: date)
            return !SolarClock.isLight(elevationDeg: e, previouslyLight: !wasNight)
        }
    }

    /// El lugar que representa una zona horaria cuando no se sabe el del teléfono.
    static func standIn(_ utcOffsetS: Int) -> Spot {
        Spot(latitude: 0, longitude: Double(utcOffsetS) / 3600 * 15)
    }

    /// Pregunta cada vez, recordando la última respuesta para la regla del atardecer.
    final class Clock {
        private var wasNight = false
        func isNight(_ theme: MapTheme) -> Bool {
            let now = Date()
            let answer = DayNight.isNight(theme: theme, date: now, place: SunPlace.saved(),
                                          utcOffsetS: TimeZone.current.secondsFromGMT(for: now), wasNight: wasNight)
            wasNight = answer
            return answer
        }
    }
}

/// Dónde está el teléfono, solo para el sol, redondeado a una décima de grado (unos 11 km).
/// Se queda en el teléfono. Portado de `service/SunPlace.kt`.
enum SunPlace {
    private static let latKey = "sunPlaceLat"
    private static let lngKey = "sunPlaceLng"
    private static let lock = NSLock()
    private static var cached: Spot?
    private static var loaded = false

    static func rounded(_ c: Spot) -> Spot {
        Spot(latitude: (c.latitude * 10).rounded() / 10, longitude: (c.longitude * 10).rounded() / 10)
    }

    static func saved() -> Spot? {
        lock.lock(); defer { lock.unlock() }
        if !loaded {
            loaded = true
            let d = UserDefaults.standard
            if d.object(forKey: latKey) != nil {
                cached = Spot(latitude: d.double(forKey: latKey), longitude: d.double(forKey: lngKey))
            }
        }
        return cached
    }

    static func learn(_ c: Spot) {
        let r = rounded(c)
        lock.lock()
        let same = cached.map { $0.latitude == r.latitude && $0.longitude == r.longitude } ?? false
        cached = r
        loaded = true
        lock.unlock()
        guard !same else { return }
        UserDefaults.standard.set(r.latitude, forKey: latKey)
        UserDefaults.standard.set(r.longitude, forKey: lngKey)
    }
}
