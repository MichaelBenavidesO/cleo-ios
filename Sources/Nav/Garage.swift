import Foundation
import CoreLocation

/// Casa, trabajo y los últimos lugares, guardados en el teléfono.
final class Garage: ObservableObject {
    enum Own: String { case home, work }

    private struct Kept: Codable {
        let name: String, detail: String, lat: Double, lng: Double

        init(_ p: Place) {
            name = p.name
            detail = p.detail
            lat = p.coordinate.latitude
            lng = p.coordinate.longitude
        }

        var place: Place { Place(name: name, detail: detail, coordinate: Spot(latitude: lat, longitude: lng)) }
    }

    private let d = UserDefaults.standard
    @Published private(set) var recent: [Place] = []

    init() {
        if let data = d.data(forKey: "recent"), let all = try? JSONDecoder().decode([Kept].self, from: data) { recent = all.map { $0.place } }
    }

    func own(_ which: Own) -> Place? {
        d.data(forKey: which.rawValue).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }?.place
    }

    func keep(_ which: Own, _ place: Place?) {
        objectWillChange.send()
        d.set(place.flatMap { try? JSONEncoder().encode(Kept($0)) }, forKey: which.rawValue)
    }

    func gone(to place: Place) {
        recent = Array(([place] + recent.filter { Merc.metres($0.coordinate, place.coordinate) > 40 }).prefix(8))
        d.set(try? JSONEncoder().encode(recent.map(Kept.init)), forKey: "recent")
    }
}

/// Un viaje: cuándo, cuánto y por dónde. Se queda en el teléfono.
struct Trip: Codable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var metres = 0.0
    var topSpeed = 0.0
    /// Latitud y longitud, una tras otra.
    var line: [Double] = []

    var seconds: TimeInterval { end.timeIntervalSince(start) }
    var spots: [Spot] { stride(from: 0, to: line.count - 1, by: 2).map { Spot(latitude: line[$0], longitude: line[$0 + 1]) } }
}

/// Guarda los viajes mientras Cleo está con el tablero o guiando, y dónde quedó la moto.
final class TripKeeper: ObservableObject {
    @Published private(set) var trips: [Trip] = []
    @Published private(set) var parked: (spot: Spot, date: Date)?
    private var now: Trip?
    private var last: CLLocation?
    private var savedAt = Date.distantPast
    private let folder: URL
    private let d = UserDefaults.standard
    private static let least = 300.0, most = 100

    init() {
        folder = (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory()))
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        trips = read("viajes.json") ?? []
        // Un viaje que quedó a medias porque el teléfono cerró la app.
        if let half: Trip = read("viaje-actual.json") { keep(half) }
        if let at = d.object(forKey: "parkedAt") as? Date {
            parked = (Spot(latitude: d.double(forKey: "parkedLat"), longitude: d.double(forKey: "parkedLng")), at)
        }
    }

    private func read<T: Decodable>(_ name: String) -> T? {
        (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func write<T: Encodable>(_ value: T, _ name: String) {
        try? JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func add(_ at: CLLocation) {
        guard at.horizontalAccuracy <= 30 else { return }
        if now == nil {
            now = Trip(start: at.timestamp, end: at.timestamp)
            last = nil
        }
        now?.end = at.timestamp
        if at.speed > now?.topSpeed ?? 0 { now?.topSpeed = at.speed }
        let moved = last.map { at.distance(from: $0) } ?? .infinity
        guard moved >= 15 else { return }
        if last != nil { now?.metres += moved }
        last = at
        now?.line += [(at.coordinate.latitude * 1e5).rounded() / 1e5, (at.coordinate.longitude * 1e5).rounded() / 1e5]
        if Date().timeIntervalSince(savedAt) > 60, let now = now {
            savedAt = Date()
            write(now, "viaje-actual.json")
        }
    }

    /// Se acabó el viaje: ahí quedó la moto.
    func finish() {
        guard let done = now else { return }
        if let at = last {
            parked = (at.coordinate, at.timestamp)
            d.set(at.coordinate.latitude, forKey: "parkedLat")
            d.set(at.coordinate.longitude, forKey: "parkedLng")
            d.set(at.timestamp, forKey: "parkedAt")
        }
        now = nil
        last = nil
        keep(done)
    }

    private func keep(_ trip: Trip) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("viaje-actual.json"))
        guard trip.metres >= Self.least else { return }
        trips = Array(([trip] + trips).prefix(Self.most))
        write(trips, "viajes.json")
    }

    func delete(_ trip: Trip) {
        trips.removeAll { $0.id == trip.id }
        write(trips, "viajes.json")
    }
}
