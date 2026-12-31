import Foundation
import SwiftUI
import CoreLocation
import UIKit

/// El centro de la app: une GPS, rutas, mapa, video y la sesión con el Tripper.
final class AppModel: NSObject, ObservableObject {
    @Published var dashState: DashState = .idle
    @Published var wantConnected = false
    @Published var query = ""
    @Published var results: [Place] = []
    @Published var searching = false
    @Published var computingRoute = false
    @Published var route: Route?
    @Published var guiding = false
    @Published var guidance: GuidanceInfo?
    @Published var message: String?
    @Published var weather: DashWeather?
    @Published var appActive = true
    @Published var locationAllowed = false

    let settings = AppSettings.shared
    let location = LocationService()
    let calls = CallWatcher()

    private var session: DashSession?
    private var encoder: H264Encoder?
    private var navigator: Navigator?
    /// El mapa propio de Cleo: qué se ve, y quién lo dibuja.
    let painter = DashPainter()
    private let follower = MapFollower()
    private var frameTimer: Timer?
    private var tileWork: Task<Void, Never>?
    private var nearbyAt: Spot?
    private var nearbyAsked = Date.distantPast
    @Published var mapLoad: TileKeeper.Load?
    private var reconnectWork: DispatchWorkItem?
    private var destination: Place?
    private var frameCount = 0
    private var lastReroute = Date.distantPast
    private var lastWeatherFetch = Date.distantPast
    private var arrivedAt: Date?

    // Copias para los hilos del tablero.
    private let navShared = Locked<DashNav?>(nil)
    private let statusShared = Locked<PhoneStatus?>(nil)
    private let weatherShared = Locked<DashWeather?>(nil)
    private let titleShared = Locked<String>("Cleo")

    override init() {
        super.init()
        UIDevice.current.isBatteryMonitoringEnabled = true
        location.onLocation = { [weak self] loc in self?.locationChanged(loc) }
        location.onAuthorization = { [weak self] _ in
            guard let self = self else { return }
            self.locationAllowed = self.location.authorized
        }
        location.start()
        startFrames()
        dlog("app", "Cleo para iPhone iniciada (iOS \(UIDevice.current.systemVersion), \(UIDevice.current.model))")
    }

    // MARK: Conexión con el Tripper

    func toggleConnection() {
        if wantConnected { disconnect() } else { connect() }
    }

    func connect() {
        wantConnected = true
        UIApplication.shared.isIdleTimerDisabled = true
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
            message = "No se pudo iniciar el video: \(error.localizedDescription)"
            return
        }
        frameCount = 0
        session?.startStreaming()
        follower.opened()
        startFrames()
    }

    private func startFrames() {
        frameTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / Double(max(1, settings.fps)), target: self, selector: #selector(captureFrame),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func stopVideo() {
        encoder?.stop()
        encoder = nil
    }

    /// Un cuadro: se decide aquí qué se ve y se dibuja en otro hilo. Sin nada nuevo, el video repite el último.
    @objc private func captureFrame() {
        guard appActive else { return }
        var look = MapFollower.Look()
        look.location = location.last
        look.route = route
        look.guidance = guiding ? guidance : nil
        look.goal = destination?.coordinate
        look.night = DayNight.isNight(settings.mapTheme)
        let scene = follower.scene(look)
        guard let encoder = encoder else {
            if let scene = scene { painter.paint({ MapInk.draw(scene, $0) }, then: nil) }
            return
        }
        let key = frameCount == 0
        frameCount += 1
        painter.paint(scene.map { scene in { MapInk.draw(scene, $0) } }) { image in
            encoder.encode(image: image, timeMs: nowMs(), forceKeyframe: key)
            if key { dlog("video", "primer cuadro dibujado (\(image.width)x\(image.height))") }
        }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        let active = phase == .active
        if active != appActive {
            appActive = active
            if active {
                dlog("app", "la app volvió al frente")
                frameCount = 0 // el próximo cuadro sale como clave
            } else if wantConnected {
                dlog("app", "la app pasó a segundo plano: iOS no deja dibujar el mapa; deja la app abierta en la pantalla")
            }
        }
    }

    private func dashButton(_ code: UInt8) {
        switch code {
        case 0x14: zoom(by: 1)
        case 0x13: zoom(by: -1)
        default: break
        }
    }

    /// Positivo acerca, negativo aleja; nil vuelve al zoom automático.
    func zoom(by step: Int?) { follower.zoom(by: step) }

    // MARK: Ubicación y guía

    private func locationChanged(_ loc: CLLocation) {
        locationAllowed = true
        SunPlace.save(loc.coordinate)
        if route == nil { keepNearby(loc.coordinate) }
        refreshStatus(loc)

        if guiding, let navigator = navigator {
            if let g = navigator.update(loc) {
                guidance = g
                navShared.set(Navigator.dashNav(g, destination: destination?.name ?? "Destino"))
                if g.offRoute && Date().timeIntervalSince(lastReroute) > 12 {
                    lastReroute = Date()
                    dlog("guía", "fuera de la ruta: recalculando")
                    reroute(from: loc)
                }
                if g.arrived {
                    if arrivedAt == nil {
                        arrivedAt = Date()
                        dlog("guía", "llegaste a \(destination?.name ?? "tu destino")")
                    } else if let t = arrivedAt, Date().timeIntervalSince(t) > 20 {
                        stopGuidance()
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
                        self.weatherShared.set(w)
                        dlog("clima", "\(w.tempC) °C, icono \(w.icon)")
                    }
                } catch {
                    dlog("clima", "no se pudo leer el clima: \(error.localizedDescription)")
                    await MainActor.run { self.lastWeatherFetch = Date().addingTimeInterval(-780) }
                }
            }
        }
    }

    private func refreshStatus(_ loc: CLLocation? = nil) {
        let l = loc ?? location.last
        let bearing: Double? = (l?.course ?? -1) >= 0 && (l?.speed ?? 0) > 1.5 ? l?.course : nil
        statusShared.set(PhoneInfo.status(gpsOn: location.authorized, bearing: bearing))
        if !settings.showWeather { weatherShared.set(nil) }
    }

    /// Guarda solas las calles de alrededor: así hay mapa desde el primer momento, antes del tablero y sin señal.
    private func keepNearby(_ here: Spot) {
        guard tileWork == nil, Date().timeIntervalSince(nearbyAsked) > 30 else { return }
        if let at = nearbyAt, World.distance(at, here) < 1_200 { return }
        nearbyAsked = Date()
        let keys = Tiles.around(here, km: 2)
        tileWork = Task { [weak self] in
            await TileKeeper.shared.download(keys) { _ in }
            if Task.isCancelled { return }
            let whole = keys.allSatisfy { TileKeeper.shared.has($0) }
            await MainActor.run {
                if whole { self?.nearbyAt = here }
                self?.tileWork = nil
            }
        }
    }

    /// Trae al teléfono el mapa de toda la ruta.
    private func keepMap(of r: Route) {
        tileWork?.cancel()
        mapLoad = nil
        tileWork = Task { [weak self] in
            await TileKeeper.shared.download(Tiles.along(r)) { load in
                DispatchQueue.main.async { if self?.route?.id == r.id { self?.mapLoad = load } }
            }
            if Task.isCancelled { return }
            await MainActor.run { self?.tileWork = nil }
        }
    }

    // MARK: Búsqueda y ruta

    func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        message = nil
        let near = location.last?.coordinate
        Task {
            do {
                let found = try await PlaceSearch.search(text, near: near)
                await MainActor.run {
                    self.results = found
                    self.searching = false
                    if found.isEmpty { self.message = "No encontré \"\(text)\"." }
                }
            } catch {
                await MainActor.run {
                    self.searching = false
                    self.message = "No se pudo buscar: \(error.localizedDescription)"
                }
            }
        }
    }

    func choose(_ place: Place) {
        guard let from = location.last else {
            message = "Todavía no tengo tu ubicación (GPS)."
            return
        }
        destination = place
        results = []
        computeRoute(from: from, to: place, thenGuide: false)
    }

    private func computeRoute(from: CLLocation, to place: Place, thenGuide: Bool) {
        computingRoute = true
        message = nil
        let heading: Double? = from.course >= 0 && from.speed > 1.5 ? from.course : nil
        let avoid = settings.avoidHighways, unpaved = settings.excludeUnpaved
        Task {
            do {
                let r = try await Valhalla.route(from: from.coordinate, heading: heading, to: place.coordinate,
                                                 destinationName: place.name, avoidHighways: avoid, excludeUnpaved: unpaved)
                await MainActor.run {
                    self.computingRoute = false
                    self.applyRoute(r)
                    dlog("ruta", "\(Navigator.distanceText(r.lengthM)), \(Navigator.durationText(r.timeS)), \(r.steps.count) maniobras")
                    if thenGuide { self.startGuidance() }
                }
            } catch {
                await MainActor.run {
                    self.computingRoute = false
                    self.message = "No se pudo calcular la ruta: \(error.localizedDescription)"
                    dlog("ruta", "error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func reroute(from loc: CLLocation) {
        guard let place = destination else { return }
        navShared.update { nav in nav?.maneuver = Glyphs.recalculating }
        computeRoute(from: loc, to: place, thenGuide: true)
    }

    private func applyRoute(_ r: Route) {
        route = r
        if guiding { navigator = Navigator(route: r) }
        keepMap(of: r)
    }

    /// Quita la ruta y para la descarga de su mapa.
    private func dropRoute() {
        route = nil
        destination = nil
        mapLoad = nil
        tileWork?.cancel()
        tileWork = nil
    }

    func startGuidance() {
        guard let r = route else { return }
        navigator = Navigator(route: r)
        guiding = true
        arrivedAt = nil
        titleShared.set(destination?.name ?? "Cleo")
        location.allowBackground(true)
        UIApplication.shared.isIdleTimerDisabled = true
        if let loc = location.last { locationChanged(loc) }
        dlog("guía", "guía iniciada hacia \(r.destinationName)")
    }

    func stopGuidance() {
        guiding = false
        navigator = nil
        guidance = nil
        dropRoute()
        arrivedAt = nil
        navShared.set(nil)
        titleShared.set("Cleo")
        if !wantConnected {
            location.allowBackground(false)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        dlog("guía", "guía terminada")
    }

    func cancelRoute() {
        if guiding { stopGuidance() } else { dropRoute() }
    }
}
