import Foundation
import CoreLocation

// Portado de service/OwnMapDash.kt de Cleo Baquiano (AGPL-3.0).

/// Lleva el mapa detrás del motociclista: mueve el ojo entre una posición y la siguiente, gira y acerca sin saltos,
/// y dice qué hay que dibujar en cada cuadro. Se usa desde el hilo principal.
final class MapFollower {
    /// Qué decir mientras no hay ni una calle que dibujar; nil cuando las hay.
    enum Bare { case coming, noNetwork, noAnswer }

    struct Look {
        var location: CLLocation?
        var route: Route?
        var guidance: GuidanceInfo?
        var goal: Spot?
        var night = false
        var cameras: [Spot] = []
        var left = "", right = ""
        var taken: [CGRect] = []
    }

    private(set) var steps = 0
    private(set) var bare: Bare?
    private let keeper: TileKeeper
    private var eye: Spot?
    private var metres = 0.0
    private var heading = 0.0
    private var scale = MapSight.scale(speed: 0, toStep: nil, steps: 0)
    private var routeId: UUID?
    private var openedAt = Date()
    private var bareAt = Date()
    private var drawn = ""

    init(keeper: TileKeeper = .shared) { self.keeper = keeper }

    /// El mapa llega al tablero: unos segundos se dice de quién es, y se dibuja aunque nada haya cambiado.
    func opened() {
        openedAt = Date()
        drawn = ""
    }

    func redraw() { drawn = "" }

    /// Más cerca o más lejos; nil deja el zoom otra vez a la velocidad y los giros.
    func zoom(by step: Int?) {
        steps = step.map { min(max(steps + $0, MapSight.stepsRange.lowerBound), MapSight.stepsRange.upperBound) } ?? 0
    }

    /// Lo próximo que hay que dibujar, o nil si sería igual a lo último.
    func scene(_ look: Look, now: Date = Date()) -> MapScene? {
        follow(look, now)
        guard let seen = eye else {
            if drawn == "waiting" { return nil }
            drawn = "waiting"
            return MapScene(sight: .dash(eye: Spot(lat: 0, lng: 0), heading: 0, scale: scale), tiles: [], night: true, rider: false,
                            foot: "Esperando el GPS")
        }
        let guide = look.route == nil ? nil : look.guidance
        let lost = guide?.offRoute ?? false
        let speed = max(0, look.location?.speed ?? 0)
        scale = MapSight.ease(scale, MapSight.scale(speed: speed, toStep: lost ? nil : guide?.distanceToTurnM, steps: steps), 0.2)
        let sight = MapSight.dash(eye: seen, heading: heading, scale: scale)
        let here = squares(sight)
        if here.isEmpty {
            if bare == nil { bareAt = now }
            switch keeper.trouble {
            case .noNetwork?: bare = .noNetwork
            case .noAnswer?: bare = now.timeIntervalSince(bareAt) > 12 ? .noAnswer : .coming
            case nil: bare = .coming
            }
        } else {
            bare = nil
        }
        let credit = now.timeIntervalSince(openedAt) < 8
        let near = look.cameras.filter { World.distance($0, seen) < 6_000 }
        let mark = String(format: "%.6f %.6f %.0f %.3f ", seen.lat, seen.lng, heading, scale)
            + "\(look.left) \(look.right) \(keeper.arrived) \(look.night) \(credit) \(look.taken) \(near.count) \(look.route?.id.uuidString ?? "")"
        if mark == drawn { return nil }
        drawn = mark
        return MapScene(sight: sight, tiles: here, night: look.night, route: look.route, gone: lost ? guide?.progressM ?? metres : metres,
                        turn: guide?.turnAtM, goal: look.goal, cameras: near, left: look.left, right: look.right,
                        foot: credit ? "© OpenMapTiles © OpenStreetMap" : "", taken: look.taken)
    }

    /// Los cuadros a la mano; donde falta uno con las calles, el que solo tiene las vías hace de suplente.
    private func squares(_ sight: MapSight) -> [(TileKey, MapTile)] {
        func at(_ level: Int) -> (all: Int, here: [(TileKey, MapTile)]) {
            let wanted = sight.tiles(level)
            return (wanted.count, wanted.compactMap { key in keeper.tile(key).map { (key, $0) } })
        }
        let fine = at(sight.level)
        if fine.here.count == fine.all || sight.level == Tiles.far { return fine.here }
        return at(sight.level - 2).here + fine.here
    }

    /// Avanza el ojo desde la última posición: por la ruta si va en ella; si no, en línea recta.
    private func follow(_ look: Look, _ now: Date) {
        guard let at = look.location else { return }
        if look.route?.id != routeId {
            routeId = look.route?.id
            metres = 0
        }
        let speed = max(0, at.speed)
        let since = min(2, max(0, now.timeIntervalSince(at.timestamp)))
        let here = at.coordinate
        var aim: Double?
        if let route = look.route, let on = look.guidance, !on.offRoute, on.offM < 30 {
            let wanted = min(on.progressM + speed * since, route.lengthM)
            metres = abs(wanted - metres) > 80 ? wanted : metres + (wanted - metres) * 0.6
            let spot = route.spot(at: metres)
            eye = spot
            if route.lengthM - metres > 18 { aim = World.bearing(spot, route.spot(at: metres + 18)) }
        } else {
            let towards: Double? = at.course >= 0 && speed > 1.5 ? at.course : nil
            let wanted = towards.map { World.ahead(here, heading: $0, metres: speed * since) } ?? here
            if let last = eye, World.distance(last, wanted) <= 80 {
                eye = Spot(lat: last.lat + (wanted.lat - last.lat) * 0.6, lng: last.lng + (wanted.lng - last.lng) * 0.6)
            } else {
                eye = wanted
            }
            aim = towards
        }
        // Quieto, el teléfono no sabe hacia dónde apunta: el mapa se queda como estaba.
        if let aim = aim { heading = (heading + World.turn(heading, aim) * 0.45 + 360).truncatingRemainder(dividingBy: 360) }
    }
}
