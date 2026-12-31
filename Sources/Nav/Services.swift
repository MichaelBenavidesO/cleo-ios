import Foundation
import CoreLocation
import CallKit
import UIKit
import MapKit
import AVFoundation

/// Ubicación del teléfono (GPS) para la guía y el mapa.
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onLocation: ((CLLocation) -> Void)?
    var onAuthorization: ((CLAuthorizationStatus) -> Void)?
    private(set) var last: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .otherNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
    }

    func allowBackground(_ on: Bool) {
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
    }

    var authorized: Bool {
        let s = manager.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, loc.horizontalAccuracy >= 0 else { return }
        last = loc
        onLocation?(loc)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorization?(manager.authorizationStatus)
        if authorized { manager.startUpdatingLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        dlog("gps", "error: \(error.localizedDescription)")
    }
}

/// Estado de las llamadas (CallKit). iOS no deja leer el nombre de quien llama.
final class CallWatcher: NSObject, CXCallObserverDelegate {
    private let observer = CXCallObserver()
    let state = Locked<CallState>(.none)

    override init() {
        super.init()
        observer.setDelegate(self, queue: nil)
    }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        var now: CallState = .none
        for c in callObserver.calls where !c.hasEnded {
            if c.hasConnected { now = .inCall; break }
            now = c.isOutgoing ? .callingOut : .ringing
        }
        state.set(now)
    }
}

/// El clima de ahora: lo que muestra el tablero en su franja y lo que dibuja el anillo de Cleo.
struct WeatherNow {
    let dash: DashWeather
    let code: Int
    let dark: Bool
}

/// Clima para el tablero (Open-Meteo, sin clave). La ubicación va redondeada.
enum WeatherService {
    static func fetch(_ coord: CLLocationCoordinate2D) async throws -> WeatherNow {
        let lat = String(format: "%.2f", coord.latitude)
        let lon = String(format: "%.2f", coord.longitude)
        let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,weather_code,is_day")!
        let data = try await Net.fetch(URLRequest(url: url), timeout: 10)
        struct Reply: Decodable {
            struct Current: Decodable {
                let temperature_2m: Double
                let weather_code: Int
                let is_day: Int?
            }
            let current: Current
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        let now = reply.current
        return WeatherNow(dash: DashWeather(tempC: Int(now.temperature_2m.rounded()), icon: icon(for: now.weather_code)),
                          code: now.weather_code, dark: now.is_day == 0)
    }

    /// Código WMO → icono del tablero (1 nublado, 2 tormenta, 3 lluvia, 4 nieve, 5 sol).
    static func icon(for code: Int) -> Int {
        switch code {
        case 0, 1: return 5
        case 2, 3, 45, 48: return 1
        case 51...67, 80...82: return 3
        case 71...77, 85, 86: return 4
        case 95...99: return 2
        default: return 1
        }
    }
}

struct Place: Identifiable {
    let id = UUID()
    let name: String
    let detail: String
    let coordinate: CLLocationCoordinate2D
}

/// Búsqueda de lugares con el buscador de Apple Maps.
enum PlaceSearch {
    /// Si el error solo dice que no hay ningún lugar con ese nombre.
    static func nothing(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == MKErrorDomain && e.code == Int(MKError.placemarkNotFound.rawValue)
    }

    static func search(_ text: String, near: CLLocationCoordinate2D?) async throws -> [Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let c = near {
            request.region = MKCoordinateRegion(center: c, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        }
        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems.prefix(10).map { item in
            let mark = item.placemark
            let detail = [mark.thoroughfare, mark.subThoroughfare, mark.locality, mark.administrativeArea]
                .compactMap { $0 }.joined(separator: ", ")
            return Place(name: item.name ?? detail, detail: detail, coordinate: mark.coordinate)
        }
    }
}

/// Las gasolineras de alrededor, la más cercana primero.
enum FuelSearch {
    static func near(_ here: CLLocationCoordinate2D) async throws -> [Place] {
        let request = MKLocalPointsOfInterestRequest(center: here, radius: 10_000)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation])
        let items = try await MKLocalSearch(request: request).start().mapItems
        return items.map { ($0, Merc.metres(here, $0.placemark.coordinate)) }.sorted { $0.1 < $1.1 }.prefix(12).map { item, metres in
            Place(name: item.name ?? "Gasolinera", detail: RouteCards.distance(metres, comma: AppSettings.shared.decimalComma), coordinate: item.placemark.coordinate)
        }
    }
}

enum PhoneInfo {
    static func status(gpsOn: Bool, bearing: Double?) -> PhoneStatus {
        let device = UIDevice.current
        let level = device.batteryLevel
        let percent = level < 0 ? 62 : Int((level * 100).rounded())
        let charging = device.batteryState == .charging || device.batteryState == .full
        let b = bearing.map { Int($0) % 360 } ?? -1
        return PhoneStatus(batteryPercent: percent, charging: charging, gpsOn: gpsOn, signalPresent: true, bearingDeg: b)
    }

    /// El casco o intercomunicador conectado por Bluetooth, si hay uno.
    static var helmet: String? {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .first { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }?.portName
    }
}
