import Foundation
import CoreGraphics
import CoreLocation

// Lo que la app pone en cada cuadro además del mapa.

/// Las cámaras de verdad de la ciudad que se dibuja.
var cameras: [SpeedCamera] = []

func readCameras(_ at: Spot, _ city: String) async {
    for _ in 0..<3 {
        if let text = try? await CameraKeeper.ask(SpeedCameras.Square(at)) {
            cameras = SpeedCameras.parse(text)
            break
        }
        try? await Task.sleep(nanoseconds: 5_000_000_000)
    }
    check(!cameras.isEmpty, "\(city): \(cameras.count) cámaras en el cuadro, \(cameras.filter { $0.limit != nil }.count) con límite")
}

/// Lo que se puede comprobar sin red.
func rules() {
    let list = SpeedCameras.parse("6.2500000;-75.5700000;60\n6.2600000;-75.5700000;\nmal\n6.2400000;-75.5700000;35 mph\n")
    check(list.count == 3 && list[0].limit == 60 && list[1].limit == nil && list[2].limit == 56, "lee la lista de cámaras")
    let at = Spot(latitude: 6.2470, longitude: -75.5700)
    check(SpeedCameras.ahead(at, heading: 0, list)?.camera == list[0], "yendo al norte, avisa la del norte")
    check(SpeedCameras.ahead(at, heading: 90, list) == nil, "yendo al oriente, no avisa ninguna")
    check(!SpeedCameras.looksRight("<html>error</html>"), "una página de error no es una lista")
    // El mapa no se queda atrás de la moto: 15 m/s derecho al norte, a 4 cuadros por segundo.
    let feed = DashMapFeed(), from = Spot(latitude: 6.25, longitude: -75.57), began = Date()
    var behind = 0.0
    for _ in 0..<8 {
        let gone = Date().timeIntervalSince(began)
        var input = MapInput()
        input.fix = CLLocation(coordinate: Merc.ahead(from, 0, 15 * gone.rounded(.down)), altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                               course: 0, speed: 15, timestamp: began.addingTimeInterval(gone.rounded(.down)))
        _ = feed.scene(input)
        if let eye = feed.eye { behind = Merc.metres(eye, Merc.ahead(from, 0, 15 * gone)) }
        Thread.sleep(forTimeInterval: 0.25)
    }
    check(behind < 1, String(format: "el mapa va a %.1f m de la moto a 54 km/h", behind))

    var menu = DashMenu()
    let t = Date(), offer: () -> [DashMenu.Entry] = { [.stop, .own("Casa"), .fuel] }
    check(menu.press(.left, t, offer: offer) == .zoomOut && menu.press(.right, t, offer: offer) == .zoomIn && menu.press(.centre, t, offer: offer) == .none, "joystick: izquierda aleja y derecha acerca")
    _ = menu.press(.down, t, offer: offer); _ = menu.press(.right, t, offer: offer)
    check(menu.card(t)?.title == "Casa" && menu.press(.centre, t, offer: offer) == .chosen(.own("Casa")) && !menu.open(t), "joystick: abajo, derecha y centro eligen Casa")
    _ = menu.press(.down, t, offer: offer)
    check(DashMenu.music(0x09) == .next && DashMenu.music(0x0A) == .previous && DashMenu.music(0x05) == .play && DashMenu.music(0x13) == nil && DashMenu.music(0x14) == nil, "joystick: en modo de música los lados cambian la canción y en el de mapa no")
    check(menu.card(t.addingTimeInterval(9)) == nil && menu.press(.centre, t.addingTimeInterval(9), offer: offer) == .none, "joystick: el menú se cierra solo y no elige nada")
    let step = RouteStep(type: 10, exit: 0, glyph: 0, instruction: "Gire a la derecha.", say: "Gire a la derecha.", street: "", beginIndex: 5, lengthM: 0, timeS: 0, isArrival: false)
    var voice = Prompts()
    var said: [String] = []
    for m in stride(from: 400.0, through: 0, by: -10) { if let k = voice.due(step, metres: m, speed: 10) { said.append(Prompts.words(k, step, metres: m)) } }
    check(said == ["En 250 metros, gire a la derecha.", "Gire a la derecha."], "la voz avisa dos veces: \(said)")
}

/// Recorre la ruta entera como la recorre una moto, con el GPS temblando, y mira que la guía no se pierda ni salte.
func rideWhole(_ route: Route, _ city: String) {
    let navigator = Navigator(route: route)
    var last = 0.0, jumps = 0, lost = 0, turns = Set<Int>(), end = false
    for i in 0...Int(route.metres / 12) {
        let m = Double(i) * 12
        let (spot, heading) = route.at(m)
        let shake = Merc.ahead(spot, Double(i * 137 % 360), Double(i * 7 % 13))
        let fix = CLLocation(coordinate: shake, altitude: 0, horizontalAccuracy: 8, verticalAccuracy: 8, course: heading, speed: 12, timestamp: Date())
        guard let g = navigator.update(fix) else { continue }
        if g.offRoute { lost += 1 }
        if abs(g.progressM - m) > 60 { jumps += 1 }
        if g.progressM < last - 40 { jumps += 1 }
        last = g.progressM
        if let s = g.step { turns.insert(s.beginIndex) }
        end = end || g.arrived
    }
    check(lost == 0 && jumps == 0 && end, "\(city): guía de punta a punta, \(turns.count) maniobras, \(lost) veces perdida, \(jumps) saltos, \(end ? "llegó" : "no llegó")")
    let away = Merc.ahead(route.at(route.metres / 2).0, route.at(route.metres / 2).1 + 90, 300)
    var off = false
    for _ in 0..<6 { off = navigator.update(CLLocation(coordinate: away, altitude: 0, horizontalAccuracy: 8, verticalAccuracy: 8, course: 0, speed: 12, timestamp: Date()))?.offRoute ?? false }
    check(off || end, "\(city): a 300 m de la ruta, pide otra")
}

func decorate(_ input: inout MapInput) {
    input.cameras = cameras.map { $0.spot }
    if let fix = input.fix, let next = SpeedCameras.ahead(fix.coordinate, heading: fix.course, cameras) {
        input.cards.camera = CameraCard(distance: "Cámara \(Int(next.metres / 10) * 10) m", limit: next.camera.limit,
                                        fast: next.camera.limit.map { fix.speed * 3.6 > Double($0) + SpeedCameras.tolerance } ?? false)
    }
    if let g = input.guidance {
        input.cards.turn = RouteCards.of(g, comma: true)
    } else {
        input.cards.ring = .weather(tempC: 19, code: 2, dark: input.theme == .night)
    }
}

/// Todas las flechas, las pastillas y los dibujos del clima, en una hoja de día y otra de noche.
func extras() async {
    let shapes: [TurnShape] = [.straight, .slight, .turn, .sharp, .uturn, .fork, .roundabout, .arrive, .ferry, .wait]
    for night in [false, true] {
        guard let ctx = MapInk.bitmap(width: 1080, height: 900) else { return }
        ctx.setFillColor(night ? MapInk.night.ground : MapInk.day.ground)
        ctx.fill(CGRect(x: 0, y: 0, width: 1080, height: 900))
        for (i, shape) in shapes.enumerated() {
            var cards = DashCards()
            let words = shape == .wait
            cards.turn = TurnCard(shape: shape, right: i % 2 == 0, exit: shape == .roundabout ? 3 : 0, distance: words ? "Buscando la ruta" : "340 m",
                                  road: words ? "" : ["Calle 10", "Avenida Ciudad de Cali con Calle 13"][i % 2])
            if i % 3 == 0 { cards.camera = CameraCard(distance: "Cámara 180 m", limit: i == 0 ? 50 : 100, fast: i > 0) }
            if i % 3 == 1 { cards.hint = "Sin internet: no hay mapa" }
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i % 4) * 270 - 128, y: CGFloat(i / 4) * 125 - 30)
            DashCardInk.draw(cards, night: night, in: ctx)
            ctx.restoreGState()
        }
        let rings: [RingCard] = [.weather(tempC: 28, code: 0, dark: false), .weather(tempC: 14, code: 0, dark: true), .weather(tempC: 19, code: 2, dark: false),
                                 .weather(tempC: 12, code: 2, dark: true), .weather(tempC: 17, code: 3, dark: false), .weather(tempC: 9, code: 45, dark: false),
                                 .weather(tempC: 15, code: 51, dark: false), .weather(tempC: 13, code: 63, dark: false), .weather(tempC: -2, code: 73, dark: false),
                                 .weather(tempC: 16, code: 95, dark: false), .battery(percent: 18), .battery(percent: 7)]
        for (i, ring) in rings.enumerated() {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i % 6) * 170 - 370, y: CGFloat(i / 6) * 140 + 290)
            RingInk.draw(ring, night: night, in: ctx)
            ctx.restoreGState()
        }
        for (i, card) in [MenuCard(title: "Casa", at: 1, of: 4), MenuCard(title: "Anillo del clima", at: 3, of: 4)].enumerated() {
            ctx.saveGState()
            ctx.translateBy(x: 5 + CGFloat(i) * 280 - DashCardInk.x, y: 750 - DashCardInk.y)
            DashCardInk.draw(DashCards(menu: card), night: night, in: ctx)
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.translateBy(x: 565 - DashCardInk.x, y: 750 - DashCardInk.y)
        DashCardInk.draw(DashCards(welcome: Welcome()), night: night, in: ctx)
        ctx.restoreGState()
        if let image = ctx.makeImage() { save(image, night ? "hoja-noche" : "hoja-dia") }
    }
}
