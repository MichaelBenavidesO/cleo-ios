import Foundation
import SwiftUI
import MapKit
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
    private weak var map: MKMapView?
    private var captureTimer: Timer?
    private var reconnectWork: DispatchWorkItem?
    private var destination: Place?
    private var destinationPin: MKPointAnnotation?

    private let zoomLevels: [Double] = [250, 400, 650, 1000, 1600, 2600, 4200]
    private var zoomIndex = 2
    private var lastHeading: Double = 0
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
        dlog("app", "Cleo para iPhone iniciada (iOS \(UIDevice.current.systemVersion), \(UIDevice.current.model))")
    }

    func attach(map: MKMapView) {
        self.map = map
        if let loc = location.last { moveCamera(loc, animated: false) }
        if let route = route { showRouteOnMap(route) }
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
        let interval = 1.0 / Double(max(1, settings.fps))
        let timer = Timer(timeInterval: interval, target: self, selector: #selector(captureFrame), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        captureTimer = timer
    }

    private func stopVideo() {
        captureTimer?.invalidate()
        captureTimer = nil
        encoder?.stop()
        encoder = nil
    }

    @objc private func captureFrame() {
        guard appActive, let map = map, let encoder = encoder, map.bounds.width > 0 else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = CGFloat(H264Encoder.width) / map.bounds.width
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: map.bounds, format: format)
        let image = renderer.image { _ in
            _ = map.drawHierarchy(in: map.bounds, afterScreenUpdates: false)
        }
        guard let cg = image.cgImage else { return }
        encoder.encode(image: cg, timeMs: nowMs(), forceKeyframe: frameCount == 0)
        frameCount += 1
        if frameCount == 1 { dlog("video", "primer cuadro capturado (\(cg.width)x\(cg.height))") }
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
        case 0x14: zoom(by: -1)
        case 0x13: zoom(by: 1)
        default: break
        }
    }

    func zoom(by step: Int) {
        zoomIndex = min(max(zoomIndex + step, 0), zoomLevels.count - 1)
        if let loc = location.last { moveCamera(loc, animated: true) }
    }

    // MARK: Ubicación y guía

    private func locationChanged(_ loc: CLLocation) {
        locationAllowed = true
        if loc.course >= 0 && loc.speed > 1.5 { lastHeading = loc.course }
        moveCamera(loc, animated: true)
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

    private func moveCamera(_ loc: CLLocation, animated: Bool) {
        guard let map = map else { return }
        let distance = zoomLevels[zoomIndex]
        let center = Geo.offset(loc.coordinate, meters: distance * 0.22, bearing: lastHeading)
        let camera = MKMapCamera(lookingAtCenter: center, fromDistance: distance, pitch: 35, heading: lastHeading)
        map.setCamera(camera, animated: animated)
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
        showRouteOnMap(r)
    }

    private func showRouteOnMap(_ r: Route) {
        guard let map = map else { return }
        map.removeOverlays(map.overlays)
        if let pin = destinationPin { map.removeAnnotation(pin) }
        let line = MKPolyline(coordinates: r.points, count: r.points.count)
        map.addOverlay(line)
        if let last = r.points.last {
            let pin = MKPointAnnotation()
            pin.coordinate = last
            pin.title = r.destinationName
            map.addAnnotation(pin)
            destinationPin = pin
        }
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
        route = nil
        arrivedAt = nil
        navShared.set(nil)
        titleShared.set("Cleo")
        if let map = map {
            map.removeOverlays(map.overlays)
            if let pin = destinationPin { map.removeAnnotation(pin) }
        }
        destinationPin = nil
        if !wantConnected {
            location.allowBackground(false)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        dlog("guía", "guía terminada")
    }

    func cancelRoute() {
        if guiding { stopGuidance() } else {
            route = nil
            if let map = map {
                map.removeOverlays(map.overlays)
                if let pin = destinationPin { map.removeAnnotation(pin) }
            }
            destinationPin = nil
        }
    }
}
