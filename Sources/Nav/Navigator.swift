import Foundation
import CoreLocation

/// Lo que se muestra en el teléfono de la guía actual.
struct GuidanceInfo {
    var instruction: String
    var street: String
    var distanceToTurnM: Double
    var remainingM: Double
    var remainingS: Double
    var glyph: Int
    var offRoute: Bool
    var arrived: Bool
    /// Metros de la ruta ya recorridos (para el mapa: el tramo gris y la cámara que sigue la ruta).
    var progressM: Double = 0
    /// El metro de la ruta donde está la próxima maniobra (la flecha blanca del mapa).
    var turnAtM: Double = 0
    /// Qué tan lejos de la ruta está el teléfono, en metros.
    var offM: Double = 0
    /// Lo próximo que hay que hacer.
    var step: RouteStep?
}

/// Sigue la posición sobre la ruta y calcula la próxima maniobra.
final class Navigator {
    let route: Route
    private var segment = 0
    private var offCount = 0
    private(set) var arrived = false

    init(route: Route) {
        self.route = route
    }

    /// Devuelve la guía para esta posición. `offRoute` pide recalcular.
    func update(_ location: CLLocation) -> GuidanceInfo? {
        let pts = route.points
        guard pts.count >= 2, !route.steps.isEmpty else { return nil }
        let p = location.coordinate

        // Busca el segmento más cercano cerca del último conocido.
        let from = max(0, segment - 5)
        let to = min(pts.count - 2, segment + 300)
        var best = (index: segment, dist: Double.greatestFiniteMagnitude, t: 0.0)
        for i in from...to {
            let (d, t) = Geo.project(p, pts[i], pts[i + 1])
            if d < best.dist { best = (i, d, t) }
        }
        // Si está lejos, busca en toda la ruta (por ejemplo, tras un túnel).
        if best.dist > 80 {
            for i in 0..<(pts.count - 1) {
                let (d, t) = Geo.project(p, pts[i], pts[i + 1])
                if d < best.dist { best = (i, d, t) }
            }
        }

        let tolerance = max(45.0, location.horizontalAccuracy * 1.5)
        if best.dist > tolerance { offCount += 1 } else { offCount = 0; segment = best.index }

        let segLen = route.cumulative[best.index + 1] - route.cumulative[best.index]
        let progress = route.cumulative[best.index] + segLen * best.t
        let remaining = max(0, route.lengthM - progress)

        // La próxima maniobra es la primera que pide hacer algo más adelante del punto actual.
        let next = route.steps.first { $0.beginIndex > best.index && $0.matters } ?? route.steps.last!
        let turnAt = route.cumulative[min(next.beginIndex, route.cumulative.count - 1)]
        let toTurn = max(0, turnAt - progress)

        if remaining < 25 || (next.isArrival && toTurn < 25) { arrived = true }

        let remainingTime = route.lengthM > 0 ? route.timeS * remaining / route.lengthM : 0
        return GuidanceInfo(
            instruction: next.instruction,
            street: next.street,
            distanceToTurnM: toTurn,
            remainingM: remaining,
            remainingS: remainingTime,
            glyph: offCount >= 3 ? Glyphs.recalculating : next.glyph,
            offRoute: offCount >= 3,
            arrived: arrived,
            progressM: progress,
            turnAtM: turnAt,
            offM: best.dist,
            step: next)
    }

    /// La guía como la espera el tablero.
    static func dashNav(_ g: GuidanceInfo, destination: String) -> DashNav {
        let (primary, primaryUnit) = dashDistance(g.distanceToTurnM)
        let (total, totalUnit) = dashDistance(g.remainingM)
        let eta = Date().addingTimeInterval(g.remainingS)
        let c = Calendar.current.dateComponents([.hour, .minute], from: eta)
        let etaText = String(format: "%02d%02d", c.hour ?? 0, c.minute ?? 0)
        let keep = g.glyph == 0x05 || g.glyph == 0x06
        return DashNav(
            maneuver: g.arrived ? Glyphs.arrive : g.glyph,
            primaryDist: primary,
            primaryUnit: primaryUnit,
            totalDist: total,
            totalUnit: totalUnit,
            road: g.street.isEmpty ? destination : g.street,
            remainingSeconds: Int(g.remainingS),
            etaHHMM: etaText,
            proximity: DashCommands.proximityLevel(meters: Int(g.distanceToTurnM), keep: keep),
            nextManeuver: nil)
    }

    /// Metros por debajo de 1 km (de 10 en 10), décimas de km por encima.
    static func dashDistance(_ meters: Double) -> (Int, Int) {
        if meters < 1000 {
            let m = meters < 100 ? Int(meters.rounded()) : Int((meters / 10).rounded()) * 10
            return (min(m, 999), DashCommands.unitMeters)
        }
        return (min(Int((meters / 100).rounded()), 0xFFFF), DashCommands.unitKmTenths)
    }

    static func distanceText(_ meters: Double) -> String {
        if meters < 1000 { return "\(Int((meters / 10).rounded()) * 10) m" }
        return String(format: "%.1f km", meters / 1000).replacingOccurrences(of: ".", with: ",")
    }

    static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds / 60)
        if total < 60 { return "\(max(total, 1)) min" }
        return "\(total / 60) h \(total % 60) min"
    }
}
