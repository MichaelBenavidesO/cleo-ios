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

/// Sigue la posición sobre la ruta y calcula la próxima maniobra. Portado de `Guide` en `maps/Guide.kt`.
final class Navigator {
    let route: Route
    private var metres = 0.0
    private var started = false
    private var bad = 0
    private var arrived = false

    private struct Near { let metres: Double, off: Double, heading: Double }

    init(route: Route) {
        self.route = route
    }

    /// Devuelve la guía para esta posición. `offRoute` pide recalcular.
    func update(_ location: CLLocation) -> GuidanceInfo? {
        guard route.points.count >= 2, !route.steps.isEmpty else { return nil }
        let at = location.coordinate
        let speed = max(0, location.speed)
        let course: Double? = location.course >= 0 && speed > 1.5 ? location.course : nil
        // Primero el tramo que sigue: así una vía que pasa dos veces por el mismo lugar no confunde.
        let near = started ? nearest(at, metres - 60, metres + max(250, speed * 12)) : nil
        let allowed = min(max(35, location.horizontalAccuracy * 1.6), 90)
        func fits(_ n: Near) -> Bool { n.off <= allowed && !against(n, speed, course) }
        var chosen = near.flatMap { fits($0) ? $0 : nil }
        var shown = chosen ?? near
        if chosen == nil {
            let anywhere = nearest(at, 0, route.metres)
            if fits(anywhere) { chosen = anywhere }
            shown = chosen ?? near ?? anywhere
        }
        if let chosen = chosen {
            metres = chosen.metres
            started = true
            bad = 0
        } else {
            bad += 1
        }
        let off = shown?.off ?? 0
        let lost = bad >= 5
        func metre(_ step: RouteStep) -> Double { route.cumulative[min(max(step.beginIndex, 0), route.cumulative.count - 1)] }
        // La próxima maniobra es la primera que pide hacer algo más adelante.
        let next = route.steps.first { metre($0) > metres + 6 && $0.matters } ?? route.steps.last!
        let turnAt = metre(next)
        let remaining = max(0, route.metres - metres)
        if started && remaining < 30 && off < 40 { arrived = true }
        return GuidanceInfo(
            instruction: next.instruction,
            street: next.street,
            distanceToTurnM: max(0, turnAt - metres),
            remainingM: remaining,
            remainingS: route.metres > 0 ? route.timeS * remaining / route.metres : 0,
            glyph: lost ? Glyphs.recalculating : next.glyph,
            offRoute: lost && !arrived,
            arrived: arrived,
            progressM: metres,
            turnAtM: turnAt,
            offM: off,
            step: next)
    }

    /// Va por la ruta, pero en sentido contrario.
    private func against(_ n: Near, _ speed: Double, _ course: Double?) -> Bool {
        guard let course = course, speed > 4 else { return false }
        return abs(Merc.turn(n.heading, course)) > 110
    }

    /// El punto de la ruta más cercano entre dos de sus metros.
    private func nearest(_ at: Spot, _ from: Double, _ to: Double) -> Near {
        let first = route.segment(min(max(from, 0), route.metres)), last = route.segment(min(max(to, 0), route.metres))
        var best = (i: first, off: Double.greatestFiniteMagnitude, t: 0.0)
        for i in first...max(first, last) {
            let (d, t) = Geo.project(at, route.points[i], route.points[i + 1])
            if d < best.off { best = (i, d, t) }
        }
        let a = route.cumulative[best.i], b = route.cumulative[best.i + 1]
        return Near(metres: a + (b - a) * best.t, off: best.off, heading: Merc.bearing(route.points[best.i], route.points[best.i + 1]))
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
