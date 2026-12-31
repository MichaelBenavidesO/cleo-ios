import Foundation
import CoreLocation

// Portado del paquete `cameras` de Cleo Baquiano (AGPL-3.0).

/// Una cámara fija de velocidad de OpenStreetMap; `limit` en km/h, nil si nadie lo escribió.
struct SpeedCamera: Equatable {
    let spot: Spot
    let limit: Int?

    static func == (a: SpeedCamera, b: SpeedCamera) -> Bool {
        a.spot.latitude == b.spot.latitude && a.spot.longitude == b.spot.longitude && a.limit == b.limit
    }
}

/// De dónde salen las cámaras y cuál está adelante.
enum SpeedCameras {
    /// Desde aquí se avisa: a 80 km/h son unos veinte segundos.
    static let warnM = 500.0
    /// Más despacio (m/s) el GPS no sabe hacia dónde va la moto.
    static let moving = 2.5
    /// Se avisa que va rápido al pasar el límite por más de esto (km/h).
    static let tolerance = 2.0
    private static let square = 0.5, margin = 0.1

    /// El cuadro del mapa que contiene un lugar: medio grado, unos 55 km. Se pide el cuadro, nunca el lugar.
    struct Square: Hashable {
        let south: Double, west: Double

        init(_ at: Spot) {
            south = (at.latitude / SpeedCameras.square).rounded(.down) * SpeedCameras.square
            west = (at.longitude / SpeedCameras.square).rounded(.down) * SpeedCameras.square
        }

        var key: String { String(format: "%.1f_%.1f", south, west) }

        var query: String {
            let m = SpeedCameras.margin, s = SpeedCameras.square
            return String(format: "[out:csv(::lat,::lon,maxspeed;false;\";\")][timeout:25];node[\"highway\"=\"speed_camera\"](%.1f,%.1f,%.1f,%.1f);out;",
                          south - m, west - m, south + s + m, west + s + m)
        }
    }

    /// Un error del servidor llega como página, no como lista.
    static func looksRight(_ text: String) -> Bool { !text.contains("<") }

    static func parse(_ text: String) -> [SpeedCamera] {
        text.split(whereSeparator: { $0.isNewline }).compactMap { line in
            let cells = line.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 2, let lat = Double(cells[0]), let lng = Double(cells[1]) else { return nil }
            return SpeedCamera(spot: Spot(latitude: lat, longitude: lng), limit: cells.count > 2 ? limit(cells[2]) : nil)
        }
    }

    /// "60", "60 km/h" o "35 mph", en km/h.
    static func limit(_ text: String) -> Int? {
        guard let n = Int(text.prefix { $0.isNumber }), (5...150).contains(n) else { return nil }
        return text.lowercased().contains("mph") ? Int(Double(n) * 1.609) : n
    }

    /// La más cercana de las que están adelante de una moto en `at` que va hacia `heading`.
    static func ahead(_ at: Spot, heading: Double, _ all: [SpeedCamera]) -> (camera: SpeedCamera, metres: Double)? {
        all.compactMap { camera -> (camera: SpeedCamera, metres: Double)? in
            let metres = Merc.metres(at, camera.spot)
            guard metres <= warnM else { return nil }
            // De cerca, una cámara en el andén se ve más al lado.
            let off = abs(Merc.turn(heading, Merc.bearing(at, camera.spot)))
            return off <= (metres < 80 ? 50 : 25) ? (camera, metres) : nil
        }
        .min { $0.metres < $1.metres }
    }
}

/// Las cámaras de alrededor, de OpenStreetMap (© sus colaboradores, ODbL) por el servidor de Overpass. Cada cuadro se guarda
/// 14 días en el teléfono, así un viaje pregunta una o dos veces y también sirve sin señal. Se usa desde el hilo principal.
final class CameraKeeper {
    private static let server = "https://overpass-api.de/api/interpreter?data="
    private static let keepS: TimeInterval = 14 * 24 * 3600
    private static let retryS: TimeInterval = 120
    private static let mostSquares = 30

    private(set) var cameras: [SpeedCamera] = []
    private var square: SpeedCameras.Square?
    private var fresh = false
    private var triedAt = Date.distantPast
    private var work: Task<Void, Never>?
    private let folder: URL

    init() {
        folder = (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent("camaras", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ s: SpeedCameras.Square) -> URL { folder.appendingPathComponent(s.key) }

    private func isFresh(_ s: SpeedCameras.Square) -> Bool {
        let date = (try? file(s).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return date.map { Date().timeIntervalSince($0) < Self.keepS } ?? false
    }

    /// Las cámaras del cuadro donde está la moto, hasta donde se saben; si faltan o son viejas, las pide.
    func around(_ at: Spot) -> [SpeedCamera] {
        let here = SpeedCameras.Square(at)
        if here != square {
            square = here
            cameras = (try? String(contentsOf: file(here), encoding: .utf8)).map(SpeedCameras.parse) ?? []
            fresh = isFresh(here)
        }
        if !fresh, Date().timeIntervalSince(triedAt) >= Self.retryS {
            triedAt = Date()
            Task { [weak self] in
                do {
                    let text = try await CameraKeeper.ask(here)
                    await MainActor.run { self?.take(text, here) }
                } catch {
                    dlog("cámaras", "no llegaron: \(error.localizedDescription)")
                }
            }
        }
        return cameras
    }

    private func take(_ text: String, _ s: SpeedCameras.Square) {
        try? text.write(to: file(s), atomically: true, encoding: .utf8)
        guard s == square else { return }
        cameras = SpeedCameras.parse(text)
        fresh = true
        dlog("cámaras", "\(cameras.count) en esta parte del mapa")
    }

    /// Guarda las de toda la ruta para la vía sin señal: un cuadro a la vez y con descanso, como pide el servidor.
    func bring(along route: Route) {
        var squares: [SpeedCameras.Square] = []
        var m = 0.0
        while m < route.metres + 20_000, squares.count < Self.mostSquares {
            let s = SpeedCameras.Square(route.at(min(m, route.metres)).0)
            if !squares.contains(s) { squares.append(s) }
            m += 20_000
        }
        work?.cancel()
        work = Task { [weak self] in
            // El cuadro de aquí ya lo pide `around`.
            for s in squares where !Task.isCancelled {
                guard let self = self else { return }
                let skip = await MainActor.run { self.isFresh(s) || s == self.square }
                if skip { continue }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                if let text = try? await CameraKeeper.ask(s) { await MainActor.run { self.take(text, s) } }
            }
        }
    }

    static func ask(_ s: SpeedCameras.Square) async throws -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let q = s.query.addingPercentEncoding(withAllowedCharacters: allowed), let url = URL(string: server + q) else { throw NetError.badURL }
        let data = try await Net.fetch(URLRequest(url: url), timeout: 30, quiet: true)
        guard let text = String(data: data, encoding: .utf8), SpeedCameras.looksRight(text) else { throw NetError.malformed }
        return text
    }
}
