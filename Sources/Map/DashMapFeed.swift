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
    /// Lo que Cleo pone encima del mapa, y si van la hora de llegada y la distancia que falta al pie.
    var cards = DashCards()
    var feet = true
}

/// El mapa propio de Cleo en el tablero: sigue al teléfono sobre la ruta y arma cada cuadro.
/// Portado de `service/OwnMapDash.kt` (la parte de la escena). Se usa solo desde la cola de dibujo.
final class DashMapFeed {
    private let tiles = TileKeeper.shared
    private let clock = DayNight.Clock()
    private var steps = 0
    private(set) var eye: Spot?
    private var metres = 0.0
    private var heading = 0.0
    private var scale = MapViewport.scale(speed: 0, toStep: nil, steps: 0)
    private var nightNow = false
    private var nightAt = Date.distantPast
    private var nightTheme: MapTheme?
    private var openedAt = Date()
    private var lastId: UUID?
    private var movedAt: Date?

    private static let creditS: TimeInterval = 8
    private static let nightEveryS: TimeInterval = 60
    private static let camerasM = 6000.0
    private static let onRouteM = 30.0
    private static let onMostS = 2.0
    private static let jumpM = 80.0
    private static let lookM = 18.0
    private static let placeEase = 0.6
    private static let turnEase = 0.65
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

    /// Por qué no hay todavía ni una calle que dibujar; nil cuando las hay.
    private(set) var bare: String?
    private var bareAt: Date?

    /// Mira si llegaron las calles; con unos segundos de espera antes de decir que el mapa no responde.
    private func look(_ here: Int, _ now: Date) {
        guard here == 0 else {
            bare = nil
            bareAt = nil
            return
        }
        let since = now.timeIntervalSince(bareAt ?? now)
        if bareAt == nil { bareAt = now }
        switch tiles.trouble {
        case .noNetwork?: bare = "Sin internet: no hay mapa"
        case .noAnswer? where since > 12: bare = "El mapa no responde"
        default: bare = "Bajando el mapa"
        }
    }

    /// La escena del próximo cuadro.
    func scene(_ input: MapInput) -> MapScene {
        let now = Date()
        let route = input.route
        if let r = route, r.id != lastId {
            metres = input.guidance?.progressM ?? 0
        }
        lastId = route?.id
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
        look(here.count, now)

        var left = "", right = ""
        if let d = done, !d.arrived, input.feet {
            left = Self.clock.string(from: now.addingTimeInterval(d.remainingS))
            right = RouteCards.distance(d.remainingM, comma: input.comma)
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
        scene.taken = input.cards.taken
        return scene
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
        // Primero avanza lo que la moto anduvo desde el cuadro anterior y luego corrige: solo suavizar deja el mapa siempre atrás.
        let went = since < Self.onMostS ? speed * min(max(now.timeIntervalSince(movedAt ?? now), 0), 1) : 0
        movedAt = now
        var aim: Double?
        if let route = route, let on = on, !on.offRoute, on.offM < Self.onRouteM {
            let wanted = min(on.progressM + speed * since, route.metres)
            let moved = min(metres + went, route.metres)
            metres = abs(wanted - moved) > Self.jumpM ? wanted : moved + (wanted - moved) * Self.placeEase
            let spot = route.at(metres).0
            eye = spot
            aim = route.metres - metres > Self.lookM ? Merc.bearing(spot, route.at(metres + Self.lookM).0) : nil
        } else {
            let here = at.coordinate
            let towards: Double? = at.course >= 0 && at.speed > 1.5 ? at.course : nil
            let wanted = towards.map { Merc.ahead(here, $0, speed * since) } ?? here
            if let old = eye, Merc.metres(old, wanted) <= Self.jumpM {
                let last = towards.map { Merc.ahead(old, $0, went) } ?? old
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
    private var last: CGImage?
    private var mark = ""

    /// Arma y dibuja un cuadro en la cola del mapa. Si el anterior no terminó, este se salta.
    /// Un cuadro que saldría igual al último no se vuelve a dibujar: `fresh` dice si cambió.
    @discardableResult
    func draw(_ input: MapInput, done: @escaping (_ image: CGImage, _ fresh: Bool) -> Void) -> Bool {
        var skip = false
        busy.update { b in
            if b { skip = true } else { b = true }
        }
        if skip { return false }
        queue.async { [weak self] in
            guard let self = self else { return }
            defer { self.busy.set(false) }
            let start = Date()
            if self.ctx == nil { self.ctx = MapInk.bitmap(width: Self.width, height: Self.height) }
            guard let ctx = self.ctx else { return }
            let scene = self.feed.scene(input)
            var cards = input.cards
            if cards.camera == nil, cards.hint == nil { cards.hint = self.feed.bare }
            let mark = scene.mark + "\(cards) \(TileKeeper.shared.arrived)"
            if mark == self.mark, let last = self.last {
                done(last, false)
                return
            }
            ctx.saveGState()
            MapInk.render(scene, in: ctx, fill: CGSize(width: Self.width, height: Self.height))
            DashCardInk.draw(cards, night: scene.night, in: ctx)
            ctx.restoreGState()
            guard let image = ctx.makeImage() else { return }
            let took = Date().timeIntervalSince(start)
            if took > 0.15 && !self.slowLogged {
                self.slowLogged = true
                dlog("mapa", String(format: "un cuadro tardó %.0f ms en dibujarse (%d cuadros del mapa)", took * 1000, scene.tiles.count))
            }
            self.mark = mark
            self.last = image
            done(image, true)
        }
        return true
    }
}
