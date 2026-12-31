import Foundation
import CoreLocation
import CoreGraphics

/// Lo que el mapa del tablero necesita saber de la app en cada cuadro (se copia en el hilo principal).
struct MapInput {
    var fix: CLLocation?
    var route: Route?
    var guidance: GuidanceInfo?
    var goal: Spot?
    var cameras: [Spot] = []
    var theme: MapTheme = .auto
    var comma = true
    /// Las tarjetas de Cleo ocupan esta parte del cuadro: allí no se escriben nombres.
    var taken: CGRect?
}

/// El mapa propio de Cleo en el tablero: sigue al teléfono sobre la ruta y arma cada cuadro.
/// Portado de `service/OwnMapDash.kt` (la parte de la escena). Se usa solo desde la cola de dibujo.
final class DashMapFeed {
    private let tiles = TileKeeper.shared
    private let clock = DayNight.Clock()
    private var steps = 0
    private var eye: Spot?
    private var metres = 0.0
    private var heading = 0.0
    private var scale = MapViewport.scale(speed: 0, toStep: nil, steps: 0)
    private var nightNow = false
    private var nightAt = Date.distantPast
    private var nightTheme: MapTheme?
    private var openedAt = Date()
    private var lastRoute: Route?
    private var lastPoints = 0

    private static let creditS: TimeInterval = 8
    private static let nightEveryS: TimeInterval = 60
    private static let camerasM = 6000.0
    private static let onRouteM = 30.0
    private static let onMostS = 2.0
    private static let jumpM = 80.0
    private static let lookM = 18.0
    private static let placeEase = 0.6
    private static let turnEase = 0.45
    private static let scaleEase = 0.2
    static let credit = "© OpenMapTiles © OpenStreetMap"
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "H:mm"
        return f
    }()

    /// El mapa llega al vidrio: de quién es se dice unos segundos.
    func opened() { openedAt = Date() }

    /// Pasos del motociclista más cerca o más lejos; nil deja el zoom otra vez a la velocidad y los giros.
    func zoom(by: Int?) {
        steps = by.map { MapViewport.steps(steps, by: $0) } ?? 0
    }

    var zoomSteps: Int { steps }

    /// Si es de noche en el mapa ahora (con el tema pedido).
    var isNight: Bool { nightNow }

    /// La escena del próximo cuadro.
    func scene(_ input: MapInput) -> MapScene {
        let now = Date()
        let route = input.route
        if let r = route, lastRoute == nil || lastPoints != r.points.count {
            metres = input.guidance?.progressM ?? 0
        }
        lastRoute = route
        lastPoints = route?.points.count ?? 0
        follow(input.fix, route, input.guidance, now)
        if nightTheme != input.theme || now.timeIntervalSince(nightAt) > Self.nightEveryS {
            nightAt = now
            nightTheme = input.theme
            nightNow = clock.isNight(input.theme)
        }
        guard let seen = eye else { return waiting() }
        let speed = max(0, input.fix?.speed ?? 0)
        let done = route != nil ? input.guidance : nil
        let toStep = done.flatMap { $0.offRoute ? nil : $0.distanceToTurnM }
        scale = MapViewport.ease(scale, MapViewport.scale(speed: speed, toStep: toStep, steps: steps), Self.scaleEase)
        let view = MapViewport.dash(seen, heading, scale)
        let here = squares(view)

        var left = "", right = ""
        if let d = done, !d.arrived {
            left = Self.clock.string(from: now.addingTimeInterval(d.remainingS))
            right = Self.distance(d.remainingM, comma: input.comma)
        }
        let credit = now.timeIntervalSince(openedAt) < Self.creditS
        let near = input.cameras.filter { Merc.metres($0, seen) < Self.camerasM }
        var scene = MapScene(view: view, tiles: here, night: nightNow)
        scene.route = route
        scene.gone = done.map { $0.offRoute ? $0.progressM : metres } ?? 0
        if let d = done, !d.offRoute, !d.arrived { scene.turn = d.turnAtM }
        scene.goal = input.goal
        scene.cameras = near
        scene.left = left
        scene.right = right
        scene.foot = credit ? Self.credit : ""
        scene.taken = input.taken
        return scene
    }

    /// "2,5 km" o "350 m", como las tarjetas de ruta de Cleo.
    static func distance(_ m: Double, comma: Bool) -> String {
        if m < 1000 {
            let r = m < 100 ? Int((m / 10).rounded()) * 10 : Int((m / 50).rounded()) * 50
            return "\(max(r, 0)) m"
        }
        let text = m < 10_000 ? String(format: "%.1f km", m / 1000) : "\(Int((m / 1000).rounded())) km"
        return comma ? text.replacingOccurrences(of: ".", with: ",") : text
    }

    /// Los cuadros a mano para la vista; donde falta uno con calles, el de las vías grandes lo reemplaza.
    private func squares(_ view: MapViewport) -> [(TileKey, MapTile)] {
        let wanted = view.tiles(view.level)
        let here = wanted.compactMap { key in tiles.tile(key).map { (key, $0) } }
        if here.count == wanted.count || view.level == Tiles.far { return here }
        let rough = view.tiles(view.level - 2).compactMap { key in tiles.tile(key).map { (key, $0) } }
        return rough + here
    }

    /// Mueve el ojo desde la última posición mientras la moto avanza entre dos de ellas: sobre la ruta por ella, si no derecho.
    private func follow(_ at: CLLocation?, _ route: Route?, _ on: GuidanceInfo?, _ now: Date) {
        guard let at = at else { return }
        let speed = max(0, at.speed)
        let since = min(max(now.timeIntervalSince(at.timestamp), 0), Self.onMostS)
        var aim: Double?
        if let route = route, let on = on, !on.offRoute, on.offM < Self.onRouteM {
            let wanted = min(on.progressM + speed * since, route.metres)
            metres = abs(wanted - metres) > Self.jumpM ? wanted : metres + (wanted - metres) * Self.placeEase
            let spot = route.at(metres).0
            eye = spot
            aim = route.metres - metres > Self.lookM ? Merc.bearing(spot, route.at(metres + Self.lookM).0) : nil
        } else {
            let here = at.coordinate
            let towards: Double? = at.course >= 0 && at.speed > 1.5 ? at.course : nil
            let wanted = towards.map { Merc.ahead(here, $0, speed * since) } ?? here
            if let last = eye, Merc.metres(last, wanted) <= Self.jumpM {
                eye = Spot(latitude: last.latitude + (wanted.latitude - last.latitude) * Self.placeEase,
                           longitude: last.longitude + (wanted.longitude - last.longitude) * Self.placeEase)
            } else {
                eye = wanted
            }
            aim = towards
        }
        // Quieta, la moto no sabe hacia dónde apunta: el mapa se queda como estaba.
        if let aim = aim {
            heading = (heading + Merc.turn(heading, aim) * Self.turnEase + 360).truncatingRemainder(dividingBy: 360)
        }
    }

    /// Sin posición todavía no hay mapa: el vidrio lo dice.
    private func waiting() -> MapScene {
        var scene = MapScene(view: MapViewport.dash(Spot(latitude: 0, longitude: 0), 0, scale), tiles: [], night: true)
        scene.rider = false
        scene.foot = "Esperando el GPS…"
        return scene
    }
}

/// Dibuja los cuadros del mapa para el tablero (528×304, el cuadro de 526×300 arriba a la izquierda)
/// y para la vista previa del teléfono. Liviano: un solo contexto reutilizado, en su propia cola.
final class MapFrames {
    static let width = 528
    static let height = 304

    let queue = DispatchQueue(label: "cleo.mapa", qos: .userInitiated)
    let feed = DashMapFeed()
    private var ctx: CGContext?
    private let busy = Locked(false)
    private var slowLogged = false

    /// Arma y dibuja un cuadro en la cola del mapa. Si el anterior no terminó, este se salta.
    /// `extra` dibuja encima (lo que Cleo pone sobre el mapa del tablero).
    func draw(_ input: MapInput, extra: ((CGContext, MapScene) -> Void)? = nil, done: @escaping (CGImage) -> Void) {
        var skip = false
        busy.update { b in
            if b { skip = true } else { b = true }
        }
        if skip { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            defer { self.busy.set(false) }
            let start = Date()
            if self.ctx == nil { self.ctx = MapInk.bitmap(width: Self.width, height: Self.height) }
            guard let ctx = self.ctx else { return }
            let scene = self.feed.scene(input)
            ctx.saveGState()
            MapInk.render(scene, in: ctx, fill: CGSize(width: Self.width, height: Self.height))
            extra?(ctx, scene)
            ctx.restoreGState()
            guard let image = ctx.makeImage() else { return }
            let took = Date().timeIntervalSince(start)
            if took > 0.15 && !self.slowLogged {
                self.slowLogged = true
                dlog("mapa", String(format: "un cuadro tardó %.0f ms en dibujarse (%d cuadros del mapa)", took * 1000, scene.tiles.count))
            }
            done(image)
        }
    }
}
