import Foundation
import SwiftUI
import CoreLocation
import UIKit

/// La imagen del mapa para la vista previa del teléfono: aparte, para que solo ella se redibuje 4 veces por segundo.
final class MapPreview: ObservableObject {
    @Published var image: UIImage?
    @Published var night = false
}

/// El centro de la app: une GPS, rutas, mapa, video y la sesión con el Tripper.
final class AppModel: NSObject, ObservableObject {
    @Published var dashState: DashState = .idle
    @Published var wantConnected = false
    @Published var computingRoute = false
    @Published var route: Route?
    @Published var guiding = false
    @Published var guidance: GuidanceInfo?
    @Published private(set) var destination: Place?
    /// Por qué no hay ruta todavía, para la tarjeta del destino.
    @Published var routeTrouble: String?
    @Published var mapLoad: MapLoad?
    /// Desde cuándo está el mapa en el tablero.
    @Published private(set) var onSince: Date?
    @Published var weather: WeatherNow?
    @Published var appActive = true
    @Published var locationAllowed = false
    /// El saludo de los primeros segundos con el tablero.
    @Published private(set) var welcoming = false
    /// La prueba de la pantalla apagada: lo que va diciendo, y si está corriendo.
    @Published private(set) var screenTest: String?
    @Published private(set) var testingScreen = false

    let settings = AppSettings.shared
    let location = LocationService()
    let calls = CallWatcher()
    let preview = MapPreview()
    let garage = Garage()
    let trips = TripKeeper()
    private let cameraKeeper = CameraKeeper()
    private var cameras: [SpeedCamera] = []
    private var cameraCard: CameraCard?
    private var cameraTold: SpeedCamera?
    private let voice = HelmetVoice()
    private var prompts = Prompts()

    private var session: DashSession?
    private var encoder: H264Encoder?
    private var testEncoder: H264Encoder?
    private var darkSince: Date?
    private var darkMade = 0
    private var menu = DashMenu()
    private let music = AppleMusic()
    /// Un aviso corto en el tablero, como la canción que empieza.
    private var notice: (text: String, until: Date)?
    private var navigator: Navigator?
    private let frames = MapFrames()
    private var mapTimer: Timer?
    private var mapTimerFps = 0
    private var reconnectWork: DispatchWorkItem?
    private var mapWork: Task<Void, Never>?
    private var waitingPlace = false
    private var lastNearby: CLLocation?
    private var lastNearbyAt = Date.distantPast
    private var frameCount = 0
    private var lastReroute = Date.distantPast
    private var lastWeatherFetch = Date.distantPast
    private var arrivedAt: Date?

    // Copias para los hilos del tablero.
    private let navShared = Locked<DashNav?>(nil)
    private let statusShared = Locked<PhoneStatus?>(nil)
    private let weatherShared = Locked<DashWeather?>(nil)
    private let titleShared = Locked<String>("Pato")

    override init() {
        super.init()
        UIDevice.current.isBatteryMonitoringEnabled = true
        location.onLocation = { [weak self] loc in self?.locationChanged(loc) }
        location.onAuthorization = { [weak self] _ in
            guard let self = self else { return }
            self.locationAllowed = self.location.authorized
        }
        location.start()
        startMapTimer()
        TileKeeper.shared.tidy()
        dlog("app", "Pato para iPhone iniciada (iOS \(UIDevice.current.systemVersion), \(UIDevice.current.model))")
    }

    // MARK: Conexión con el Tripper

    func toggleConnection() {
        if wantConnected { disconnect() } else { connect() }
    }

    func connect() {
        endScreenTest(nil)
        wantConnected = true
        UIApplication.shared.isIdleTimerDisabled = !settings.darkWorks
        location.allowBackground(true)
        startSession()
    }

    func disconnect() {
        wantConnected = false
        reconnectWork?.cancel()
        reconnectWork = nil
        stopVideo()
        session?.disconnect()
        session = nil
        dashState = .idle
        onSince = nil
        welcoming = false
        if !guiding { trips.finish() }
        UIApplication.shared.isIdleTimerDisabled = false
        if !guiding { location.allowBackground(false) }
    }

    private func startSession() {
        stopVideo()
        session?.disconnect()
        let s = DashSession(ssid: settings.ssid.trimmingCharacters(in: .whitespaces),
                            mode: settings.sendMode,
                            decimalComma: settings.decimalComma,
                            detailed: settings.detailedLog)
        let nav = navShared, status = statusShared, weatherBox = weatherShared, title = titleShared
        let callBox = calls.state
        s.navProvider = { nav.get() }
        s.statusProvider = { status.get() }
        s.weatherProvider = { weatherBox.get() }
        s.titleProvider = { title.get() }
        s.callProvider = { callBox.get() }
        s.onState = { [weak self, weak s] state in
            guard let self = self, let s = s, s === self.session else { return }
            self.sessionStateChanged(state)
        }
        s.onReady = { [weak self, weak s] in
            DispatchQueue.main.async {
                guard let self = self, let s = s, s === self.session else { return }
                self.startVideo()
            }
        }
        s.onButton = { [weak self] code in self?.dashButton(code) }
        session = s
        refreshStatus()
        dlog("app", "conectando con \(settings.ssid.isEmpty ? "(sin nombre)" : settings.ssid), modo \(settings.sendMode.label)")
        s.connect()
    }

    private func sessionStateChanged(_ state: DashState) {
        dashState = state
        if state == .streaming, onSince == nil {
            onSince = Date()
            welcoming = true
            DispatchQueue.main.asyncAfter(deadline: .now() + Welcome.seconds) { [weak self] in self?.welcoming = false }
        }
        if case .failed = state {
            stopVideo()
            guard wantConnected else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.wantConnected else { return }
                dlog("app", "reintentando la conexión…")
                self.startSession()
            }
            reconnectWork?.cancel()
            reconnectWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
        }
    }

    // MARK: Video

    private func startVideo() {
        stopVideo()
        do {
            let enc = try H264Encoder(fps: settings.fps, bitrate: settings.bitrateKbps * 1000)
            enc.onFrame = { [weak self] nals, key, time in
                self?.session?.sendVideo(nals: nals, keyframe: key, timeMs: time)
            }
            encoder = enc
        } catch {
            dlog("video", "no se pudo iniciar el codificador: \(error.localizedDescription)")
            return
        }
        frameCount = 0
        frames.queue.async { [frames] in frames.feed.opened() }
        session?.startStreaming()
        startMapTimer()
    }

    private func stopVideo() {
        encoder?.stop()
        encoder = nil
    }

    /// El reloj del mapa: dibuja cada cuadro con CoreGraphics (para el tablero y la vista previa) al ritmo del video.
    private func startMapTimer() {
        let fps = max(1, settings.fps)
        if mapTimer != nil && mapTimerFps == fps { return }
        mapTimer?.invalidate()
        mapTimerFps = fps
        let timer = Timer(timeInterval: 1.0 / Double(fps), target: self, selector: #selector(mapTick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        mapTimer = timer
    }

    /// Lo que el mapa necesita de la app, copiado en el hilo principal.
    private func mapInput() -> MapInput {
        var input = MapInput()
        input.fix = location.last
        input.route = route
        input.guidance = guiding ? guidance : nil
        input.goal = route?.points.last
        input.theme = settings.mapTheme
        input.comma = settings.decimalComma
        input.feet = settings.cardOnTop
        input.cards = cards()
        if settings.showCameras { input.cameras = cameras.map { $0.spot } }
        return input
    }

    /// Lo que va encima del mapa: el giro mientras hay guía; sin ella, el anillo del clima o de la batería baja.
    private func cards() -> DashCards {
        var cards = DashCards()
        if guiding {
            if settings.cardOnTop { cards.turn = guidance.flatMap { RouteCards.of($0, comma: settings.decimalComma) } }
        }
        cards.menu = menu.card(Date())
        if welcoming { cards.welcome = Welcome() }
        cards.camera = cameraCard
        if let n = notice, Date() < n.until { cards.hint = n.text }
        if guiding { return cards }
        guard settings.showRing else { return cards }
        let device = UIDevice.current
        let percent = Int((device.batteryLevel * 100).rounded())
        let low = device.batteryState == .unplugged && percent >= 0 && percent <= 20
        // Con la batería baja, el anillo cambia cada ocho segundos.
        if low && (weather == nil || Int(Date().timeIntervalSince1970 / 8) % 2 == 0) {
            cards.ring = .battery(percent: percent)
        } else if settings.showWeather, let w = weather {
            cards.ring = .weather(tempC: w.dash.tempC, code: w.code, dark: w.dark)
        }
        return cards
    }

    /// La guía para el tablero. Con la tarjeta de Cleo arriba, la burbuja del tablero se apaga: diría lo mismo y taparía la hora de llegada.
    private func dashNav(_ g: GuidanceInfo) -> DashNav {
        var nav = Navigator.dashNav(g, destination: destination?.name ?? "Destino")
        if settings.cardOnTop { nav.maneuver = DashCommands.maneuverNone }
        return nav
    }

    @objc private func mapTick() {
        // Con la pantalla apagada se sigue dibujando solo si el cuadro va para el tablero.
        let enc = encoder ?? testEncoder
        guard appActive || enc != nil else { return }
        if mapTimerFps != max(1, settings.fps) { startMapTimer() }
        let key = frameCount == 0
        let preview = self.preview
        let drawn = frames.draw(mapInput()) { [weak self] image, fresh in
            if let enc = enc {
                enc.encode(image: image, timeMs: nowMs(), forceKeyframe: key)
                if key { dlog("video", "primer cuadro del mapa propio (\(image.width)x\(image.height))") }
            }
            guard fresh else { return }
            let night = self?.frames.feed.isNight ?? false
            DispatchQueue.main.async {
                guard self?.appActive == true else { return }
                preview.image = UIImage(cgImage: image)
                if preview.night != night { preview.night = night }
            }
        }
        if drawn && enc != nil { frameCount += 1 }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        let active = phase == .active
        if active != appActive {
            appActive = active
            if active {
                dlog("app", "la app volvió al frente")
                frameCount = 0 // el próximo cuadro sale como clave
            } else if wantConnected {
                dlog("app", "la app pasó a segundo plano: el mapa se sigue mandando")
            }
        }
        if phase == .background { wentDark() } else if active { cameBack() }
    }

    // MARK: Pantalla apagada

    private func wentDark() {
        guard let enc = encoder ?? testEncoder else { return }
        darkSince = Date()
        darkMade = enc.made.get()
        dlog("pantalla", "en segundo plano; hasta aquí salieron \(darkMade) cuadros, error \(enc.trouble.get())")
        enc.trouble.set(0)
    }

    /// Cuenta los cuadros que salieron con la pantalla apagada: queda en el registro y, si era la prueba, se muestra.
    private func cameBack() {
        guard let since = darkSince else { return }
        darkSince = nil
        guard let enc = encoder ?? testEncoder else { return }
        let seconds = Date().timeIntervalSince(since)
        guard seconds >= 10 else {
            if testingScreen { screenTest = "Fue muy corto. Apaga la pantalla y espera 30 segundos." }
            return
        }
        let made = enc.made.get() - darkMade, wanted = Int(seconds * Double(max(1, settings.fps)))
        let error = enc.trouble.get()
        dlog("pantalla", "apagada \(Int(seconds)) s: salieron \(made) de \(wanted) cuadros, error \(error)")
        let part = made * 100 / max(wanted, 1)
        settings.darkWorks = part >= 70
        if wantConnected || guiding { UIApplication.shared.isIdleTimerDisabled = !settings.darkWorks }
        guard testingScreen else { return }
        if part >= 70 {
            endScreenTest("Funciona: con la pantalla apagada salió el \(min(part, 100)) % de los cuadros. Desde ahora Pato la deja apagar sola.")
        } else {
            endScreenTest("En este iPhone no: salió el \(part) % de los cuadros (error \(error)). Deja la pantalla prendida y envía el registro.")
        }
    }

    /// Prueba sin la moto si iOS deja dibujar y codificar el mapa con la pantalla apagada.
    func startScreenTest() {
        guard !wantConnected, !testingScreen else { return }
        guard location.authorized else {
            screenTest = "Falta el permiso de ubicación."
            return
        }
        guard let enc = try? H264Encoder(fps: settings.fps, bitrate: settings.bitrateKbps * 1000) else {
            screenTest = "No se pudo abrir el codificador de video."
            return
        }
        testEncoder = enc
        testingScreen = true
        frameCount = 0
        location.allowBackground(true)
        screenTest = "Ahora apaga la pantalla con el botón lateral, espera 30 segundos y vuelve a Pato."
        dlog("pantalla", "empieza la prueba de la pantalla apagada")
    }

    func endScreenTest(_ result: String?) {
        guard testingScreen else { return }
        testingScreen = false
        testEncoder?.stop()
        testEncoder = nil
        screenTest = result
        if !guiding && !wantConnected { location.allowBackground(false) }
    }

    private func dashButton(_ code: UInt8) {
        if settings.appleMusic, AppleMusic.allowed, !menu.open(Date()), let song = DashMenu.music(code) {
            choose(song)
            return
        }
        guard let button = DashMenu.Button(code: code) else { return }
        switch menu.press(button, Date(), offer: menuEntries) {
        case .zoomIn: zoom(by: -1)
        case .zoomOut: zoom(by: 1)
        case .chosen(let entry): choose(entry)
        case .changed, .none: break
        }
    }

    /// La canción nueva, unos segundos en el tablero: el reproductor tarda un momento en cambiarla.
    private func tellSong() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self else { return }
            dlog("música", "\(self.music.playing ? "sonando" : "en pausa"), \(self.music.ready ? "con canción" : "sin canción puesta en la app Música")")
            let words = self.music.song ?? (self.music.ready ? nil : "Pon una canción en Música")
            if let words = words { self.notice = (words, Date().addingTimeInterval(4)) }
        }
    }

    private func menuEntries() -> [DashMenu.Entry] {
        var out: [DashMenu.Entry] = []
        if destination != nil { out.append(.stop) }
        out += [garage.own(.home), garage.own(.work)].compactMap { $0.map { .own($0.name) } }
        out.append(.fuel)
        if settings.appleMusic && AppleMusic.allowed { out += [.next, music.playing ? .pause : .play, .previous] }
        if !guiding { out.append(.ring) }
        return out
    }

    private func choose(_ entry: DashMenu.Entry) {
        if case .own = entry { dlog("joystick", "menú: un lugar guardado") } else { dlog("joystick", "menú: \(entry.title)") }
        switch entry {
        case .own(let name):
            if let place = [garage.own(.home), garage.own(.work)].compactMap({ $0 }).first(where: { $0.name == name }) { go(to: place) }
        case .stop: stopRoute()
        case .ring: settings.showRing.toggle()
        case .pause, .play:
            music.toggle()
            tellSong()
        case .next:
            music.next()
            tellSong()
        case .previous:
            music.previous()
            tellSong()
        case .fuel:
            guard let here = location.last?.coordinate else { return }
            Task {
                let found = try? await FuelSearch.near(here)
                await MainActor.run {
                    if let place = found?.first { self.go(to: place) } else { dlog("joystick", "no encontré gasolineras") }
                }
            }
        }
    }

    /// `step` negativo acerca el mapa (como la lupa con +), positivo lo aleja.
    func zoom(by step: Int) {
        frames.queue.async { [frames] in frames.feed.zoom(by: -step) }
    }

    // MARK: Ubicación y guía

    private func locationChanged(_ loc: CLLocation) {
        locationAllowed = true
        SunPlace.learn(loc.coordinate)
        keepNearby(loc)
        if waitingPlace { findRoute() }
        if guiding || dashState == .streaming { trips.add(loc) }
        watchCameras(loc)
        refreshStatus(loc)

        if guiding, let navigator = navigator {
            if let g = navigator.update(loc) {
                guidance = g
                navShared.set(dashNav(g))
                speak(g, speed: max(0, loc.speed))
                if g.offRoute && Date().timeIntervalSince(lastReroute) > 12 {
                    lastReroute = Date()
                    dlog("guía", "fuera de la ruta: recalculando")
                    reroute(from: loc)
                }
                if g.arrived {
                    if arrivedAt == nil {
                        arrivedAt = Date()
                        if settings.helmetVoice { voice.say("Has llegado a tu destino") }
                        dlog("guía", "llegaste a \(destination?.name ?? "tu destino")")
                    } else if let t = arrivedAt, Date().timeIntervalSince(t) > 20 {
                        stopRoute()
                    }
                }
            }
        }

        if settings.showWeather && Date().timeIntervalSince(lastWeatherFetch) > 900 {
            lastWeatherFetch = Date()
            let coord = loc.coordinate
            Task {
                do {
                    let w = try await WeatherService.fetch(coord)
                    await MainActor.run {
                        self.weather = w
                        self.weatherShared.set(w.dash)
                        dlog("clima", "\(w.dash.tempC) °C, código \(w.code)")
                    }
                } catch {
                    dlog("clima", "no se pudo leer el clima: \(error.localizedDescription)")
                    await MainActor.run { self.lastWeatherFetch = Date().addingTimeInterval(-780) }
                }
            }
        }
    }

    /// La cámara que viene, para la tarjeta y la voz: una sola vez por cámara.
    private func watchCameras(_ loc: CLLocation) {
        guard settings.showCameras else {
            cameras = []
            cameraCard = nil
            return
        }
        cameras = cameraKeeper.around(loc.coordinate)
        // Quieta, la moto no sabe hacia dónde va: se queda lo último que se dijo.
        guard loc.speed >= SpeedCameras.moving, loc.course >= 0 else { return }
        guard let next = SpeedCameras.ahead(loc.coordinate, heading: loc.course, cameras) else {
            cameraCard = nil
            return
        }
        let metres = Int((next.metres / 10).rounded()) * 10
        let fast = next.camera.limit.map { loc.speed * 3.6 > Double($0) + SpeedCameras.tolerance } ?? false
        cameraCard = CameraCard(distance: "Cámara \(metres) m", limit: next.camera.limit, fast: fast)
        if cameraTold != next.camera {
            cameraTold = next.camera
            dlog("cámaras", "una a \(metres) m\(next.camera.limit.map { ", límite \($0)" } ?? "")")
            if settings.helmetVoice {
                voice.say("Cámara de velocidad a \(Prompts.spoken(next.metres)) metros" + (next.camera.limit.map { ". Límite, \($0)" } ?? ""))
            }
        }
    }

    private func speak(_ g: GuidanceInfo, speed: Double) {
        guard settings.helmetVoice, !g.offRoute, !g.arrived, let step = g.step else { return }
        if let kind = prompts.due(step, metres: g.distanceToTurnM, speed: speed) { voice.say(Prompts.words(kind, step, metres: g.distanceToTurnM)) }
    }

    private func refreshStatus(_ loc: CLLocation? = nil) {
        let l = loc ?? location.last
        let bearing: Double? = (l?.course ?? -1) >= 0 && (l?.speed ?? 0) > 1.5 ? l?.course : nil
        statusShared.set(PhoneInfo.status(gpsOn: location.authorized, bearing: bearing))
        if !settings.showWeather { weatherShared.set(nil) }
    }

    /// Guarda en el teléfono las calles de alrededor sin que se pida: así el mapa está desde el primer momento, también sin señal.
    private func keepNearby(_ loc: CLLocation) {
        guard Date().timeIntervalSince(lastNearbyAt) > 30 else { return }
        if let last = lastNearby, loc.distance(from: last) < 1200 { return }
        lastNearbyAt = Date()
        let keys = Tiles.around(loc.coordinate, km: 2)
        // Sin señal algunos no llegan: mientras falte uno, se vuelven a pedir.
        if keys.allSatisfy({ TileKeeper.shared.has($0) }) { lastNearby = loc } else { TileKeeper.shared.prefetch(keys) }
    }

    // MARK: Búsqueda y ruta

    /// Pone la ruta y arranca la guía; sin posición todavía, espera a que llegue.
    func go(to place: Place) {
        dlog("ruta", "nuevo destino")
        if guiding { endGuidance() }
        route = nil
        mapLoad = nil
        destination = place
        garage.gone(to: place)
        findRoute()
    }

    /// Busca la ruta al destino puesto (también es el botón Reintentar).
    func findRoute() {
        guard let place = destination else { return }
        guard location.authorized else {
            routeTrouble = "Pato no tiene permiso para ver tu ubicación. Elige «Mientras se usa la app» y «Ubicación exacta»."
            return
        }
        guard let from = location.last else {
            waitingPlace = true
            routeTrouble = "Buscando tu ubicación. Si tarda, sal a un sitio abierto."
            return
        }
        waitingPlace = false
        computeRoute(from: from, to: place)
    }

    private func computeRoute(from: CLLocation, to place: Place) {
        computingRoute = true
        routeTrouble = nil
        let heading: Double? = from.course >= 0 && from.speed > 1.5 ? from.course : nil
        let avoid = settings.avoidHighways, unpaved = settings.excludeUnpaved
        Task {
            do {
                let r = try await Valhalla.route(from: from.coordinate, heading: heading, to: place.coordinate,
                                                 destinationName: place.name, avoidHighways: avoid, excludeUnpaved: unpaved)
                await MainActor.run {
                    guard self.destination?.id == place.id else { return }
                    self.computingRoute = false
                    dlog("ruta", "\(Navigator.distanceText(r.lengthM)), \(Navigator.durationText(r.timeS)), \(r.steps.count) maniobras")
                    self.applyRoute(r)
                    if !self.guiding { self.startGuidance() }
                }
            } catch {
                await MainActor.run {
                    guard self.destination?.id == place.id else { return }
                    self.computingRoute = false
                    dlog("ruta", "error: \(error.localizedDescription)")
                    // Con una ruta puesta, la vieja sigue ahí y se vuelve a intentar sola.
                    guard self.route == nil else { return }
                    if let e = error as? NetError, case .http = e {
                        self.routeTrouble = "No encontré una ruta hasta ese lugar."
                    } else {
                        self.routeTrouble = "No hay conexión. Conéctate e intenta otra vez."
                    }
                }
            }
        }
    }

    private func reroute(from loc: CLLocation) {
        guard let place = destination else { return }
        navShared.update { nav in if nav?.maneuver != DashCommands.maneuverNone { nav?.maneuver = Glyphs.recalculating } }
        computeRoute(from: loc, to: place)
    }

    private func applyRoute(_ r: Route) {
        route = r
        if guiding {
            navigator = Navigator(route: r)
            prompts = Prompts()
        }
        // El pedazo del mapa de la ruta viene al teléfono, para la vía sin señal.
        keepMap(Tiles.along(r), zone: false)
        if settings.showCameras { cameraKeeper.bring(along: r) }
    }

    /// Guarda la zona: el mapa a 30 km a la redonda.
    func keepZone() {
        guard let here = location.last?.coordinate else { return }
        keepMap(Tiles.around(here, km: AppModel.zoneKm), zone: true)
    }

    static let zoneKm = 30.0

    /// Pide los cuadros y cuenta cuántos van; si dejan de llegar, los vuelve a pedir, y al rato dice que quedó en parte.
    private func keepMap(_ keys: [TileKey], zone: Bool) {
        mapWork?.cancel()
        mapLoad = MapLoad(zone: zone, done: 0, all: keys.count, over: false)
        mapWork = Task.detached(priority: .utility) { [weak self] in
            let keeper = TileKeeper.shared
            keeper.prefetch(keys)
            var before = -1, still = 0
            while !Task.isCancelled {
                let done = keys.filter { keeper.has($0) }.count
                still = done == before ? still + 1 : 0
                before = done
                if still > 0 && still % 10 == 0 { keeper.prefetch(keys) }
                let load = MapLoad(zone: zone, done: done, all: keys.count, over: done == keys.count || still > 40)
                await MainActor.run { [weak self] in if !Task.isCancelled { self?.mapLoad = load } }
                if load.over { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func startGuidance() {
        guard let r = route else { return }
        navigator = Navigator(route: r)
        prompts = Prompts()
        guiding = true
        arrivedAt = nil
        titleShared.set(destination?.name ?? "Pato")
        location.allowBackground(true)
        UIApplication.shared.isIdleTimerDisabled = !settings.darkWorks
        if let loc = location.last { locationChanged(loc) }
        dlog("guía", "guía iniciada")
    }

    private func endGuidance() {
        guiding = false
        navigator = nil
        guidance = nil
        arrivedAt = nil
        navShared.set(nil)
        titleShared.set("Pato")
        if !wantConnected {
            location.allowBackground(false)
            UIApplication.shared.isIdleTimerDisabled = false
            trips.finish()
        }
        dlog("guía", "guía terminada")
    }

    /// Quita la ruta y el destino.
    func stopRoute() {
        if guiding { endGuidance() }
        route = nil
        destination = nil
        routeTrouble = nil
        waitingPlace = false
        computingRoute = false
        mapLoad = nil
        mapWork?.cancel()
    }
}

/// Cuánto del mapa pedido está ya en el teléfono.
struct MapLoad: Equatable {
    let zone: Bool
    let done: Int, all: Int
    let over: Bool
    var full: Bool { done == all }

    var words: String {
        if over { return full ? "Mapa guardado: funciona sin señal" : "Mapa guardado en parte" }
        return done == 0 ? "Preparando el mapa sin conexión" : "Guardando el mapa: \(done * 100 / max(all, 1)) %"
    }
}
