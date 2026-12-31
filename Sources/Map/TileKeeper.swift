import Foundation

/// Los cuadros del mapa: en memoria, en el disco del teléfono y en OpenFreeMap (gratis, sin clave;
/// © OpenMapTiles, datos de OpenStreetMap). Cada cuadro se pide una vez y se guarda, así las vías ya
/// recorridas o descargadas están aunque no haya señal. Portado de `maps/TileKeeper.kt`.
final class TileKeeper {
    static let shared = TileKeeper()

    enum Trouble { case noNetwork, noAnswer }

    private static let home = "https://tiles.openfreemap.org/"
    private static let server = home + "planet"
    private static let atATime = 4
    private static let inMemory = 64
    private static let keepS: TimeInterval = 60 * 24 * 3600
    private static let retryS: TimeInterval = 6
    private static let mostQueued = 1500
    private static let mostDisk: Int64 = 600_000_000

    private let lock = NSLock()
    private var memory: [TileKey: MapTile] = [:]
    private var recent: [TileKey] = []
    private var asked = Set<TileKey>()
    private var failedAt: [TileKey: Date] = [:]
    private var urgent: [TileKey] = []
    private var later: [TileKey] = []
    private var running = 0
    private var pattern: String?
    private var toldAt = Date.distantPast
    private var _trouble: Trouble?
    private var _arrived = 0
    private var fetched = 0

    let folder: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        folder = base.appendingPathComponent("mapa", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var noBackup = URLResourceValues()
        noBackup.isExcludedFromBackup = true
        var f = folder
        try? f.setResourceValues(noBackup)
    }

    /// Sube con cada cuadro que llega: un mapa quieto sabe así que tiene algo nuevo que dibujar.
    var arrived: Int { lock.lock(); defer { lock.unlock() }; return _arrived }
    /// Por qué no llegó el último cuadro pedido; nil si llegó.
    var trouble: Trouble? { lock.lock(); defer { lock.unlock() }; return _trouble }

    private func file(_ key: TileKey) -> URL {
        folder.appendingPathComponent("\(key.z)-\(key.x)-\(key.y).cleo")
    }

    /// El cuadro si está a mano (memoria o disco); si no, se pide y `arrived` sube cuando llega. No espera la red.
    func tile(_ key: TileKey) -> MapTile? {
        lock.lock()
        if let t = memory[key] {
            lock.unlock()
            return t
        }
        lock.unlock()
        let url = file(key)
        if let data = try? Data(contentsOf: url), let t = MapTile.decoded(data) {
            put(key, t, count: false)
            if let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               Date().timeIntervalSince(date) > Self.keepS {
                want(key, urgent: false)
            }
            return t
        }
        want(key, urgent: true)
        return nil
    }

    /// Si el cuadro ya está en el disco (y no es viejo).
    func has(_ key: TileKey) -> Bool {
        lock.lock()
        let inMem = memory[key] != nil
        lock.unlock()
        if inMem { return true }
        return FileManager.default.fileExists(atPath: file(key).path)
    }

    /// Trae al teléfono, sin apuro, los cuadros de una ruta o de la zona (lo que ya está no se pide).
    func prefetch(_ keys: [TileKey]) {
        let wanted = keys.filter { !FileManager.default.fileExists(atPath: file($0).path) }
        guard !wanted.isEmpty else { return }
        lock.lock()
        var queued = Set(later)
        for k in wanted where later.count < Self.mostQueued && !asked.contains(k) && queued.insert(k).inserted {
            later.append(k)
        }
        lock.unlock()
        pump()
    }

    private func put(_ key: TileKey, _ tile: MapTile, count: Bool) {
        lock.lock()
        if memory[key] == nil {
            recent.append(key)
            if recent.count > Self.inMemory {
                let old = recent.removeFirst()
                memory[old] = nil
            }
        }
        memory[key] = tile
        failedAt[key] = nil
        if count { _arrived += 1 }
        lock.unlock()
    }

    private func want(_ key: TileKey, urgent first: Bool) {
        lock.lock()
        if asked.contains(key) || urgent.contains(key) {
            lock.unlock()
            return
        }
        if let t = failedAt[key], Date().timeIntervalSince(t) < Self.retryS {
            lock.unlock()
            return
        }
        if first { urgent.append(key) } else if !later.contains(key) { later.append(key) }
        lock.unlock()
        pump()
    }

    /// Lanza descargas mientras haya lugar: OpenFreeMap deja cuatro a la vez a una app.
    private func pump() {
        while true {
            lock.lock()
            guard running < Self.atATime else { lock.unlock(); return }
            var next: TileKey?
            while next == nil, !urgent.isEmpty {
                let k = urgent.removeLast() // el último pedido es el que se ve ahora
                if !asked.contains(k) { next = k }
            }
            while next == nil, !later.isEmpty {
                let k = later.removeFirst()
                if !asked.contains(k) { next = k }
            }
            guard let key = next else { lock.unlock(); return }
            asked.insert(key)
            running += 1
            lock.unlock()

            Task.detached(priority: .utility) { [weak self] in
                await self?.fetch(key)
            }
        }
    }

    private func fetch(_ key: TileKey) async {
        defer {
            lock.lock()
            asked.remove(key)
            running -= 1
            lock.unlock()
            pump()
        }
        do {
            let bytes: Data
            do {
                let url = try await link(key, renew: false)
                bytes = try await Net.fetch(URLRequest(url: url), timeout: 15, quiet: true)
            } catch NetError.http(let code) where code == 404 || code == 410 {
                // El mapa se rehace cada semana y la dirección de uno viejo desaparece.
                let url = try await link(key, renew: true)
                bytes = try await Net.fetch(URLRequest(url: url), timeout: 15, quiet: true)
            }
            let tile = try VectorTile.read(Gzip.unpacked(bytes))
            if let packed = tile.encoded() {
                try? packed.write(to: file(key), options: .atomic)
            }
            put(key, tile, count: true)
            lock.lock()
            _trouble = nil
            fetched += 1
            let n = fetched
            lock.unlock()
            if n == 1 || n % 100 == 0 { dlog("mapa", "\(n) cuadros descargados de OpenFreeMap") }
        } catch {
            lock.lock()
            failedAt[key] = Date()
            if let e = error as? NetError, case .http = e { _trouble = .noAnswer } else { _trouble = .noNetwork }
            let tell = Date().timeIntervalSince(toldAt) > 60
            if tell { toldAt = Date() }
            lock.unlock()
            if tell { dlog("mapa", "un cuadro no llegó: \(error.localizedDescription)") }
        }
    }

    /// La dirección de un cuadro, con el patrón que da el servidor (cambia cada semana).
    private func link(_ key: TileKey, renew: Bool) async throws -> URL {
        lock.lock()
        let known = renew ? nil : pattern
        lock.unlock()
        var found = known
        if found == nil {
            let data = try await Net.fetch(URLRequest(url: URL(string: Self.server)!), timeout: 12, quiet: true)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let first = (json?["tiles"] as? [String])?.first, first.hasPrefix(Self.home) else {
                throw NetError.malformed
            }
            found = first
            lock.lock()
            pattern = first
            lock.unlock()
            dlog("mapa", "servidor de mapas: \(first)")
        }
        let text = found!.replacingOccurrences(of: "{z}", with: "\(key.z)")
            .replacingOccurrences(of: "{x}", with: "\(key.x)")
            .replacingOccurrences(of: "{y}", with: "\(key.y)")
        guard let url = URL(string: text) else { throw NetError.badURL }
        return url
    }

    /// Los megabytes que ocupa el mapa en el teléfono.
    func megabytes() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let total = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return total / 1_000_000
    }

    func clear() {
        lock.lock()
        memory.removeAll()
        recent.removeAll()
        failedAt.removeAll()
        later.removeAll()
        lock.unlock()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for f in files { try? FileManager.default.removeItem(at: f) }
    }

    /// Borra los cuadros usados hace más tiempo cuando son demasiados.
    func tidy() {
        DispatchQueue.global(qos: .background).async {
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
            let files = (try? FileManager.default.contentsOfDirectory(at: self.folder, includingPropertiesForKeys: keys)) ?? []
            let dated = files.map { url -> (URL, Date, Int) in
                let v = try? url.resourceValues(forKeys: Set(keys))
                return (url, v?.contentModificationDate ?? .distantPast, v?.fileSize ?? 0)
            }.sorted { $0.1 > $1.1 }
            var size: Int64 = 0
            for (url, _, bytes) in dated {
                size += Int64(bytes)
                if size > Self.mostDisk { try? FileManager.default.removeItem(at: url) }
            }
        }
    }
}

/// Los cuadros llegan comprimidos con gzip; URLSession los abre solo, pero la vía por datos móviles no.
enum Gzip {
    static func unpacked(_ data: Data) -> Data {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8 else { return data }
        let flags = b[3]
        var at = 10
        if flags & 4 != 0, at + 2 <= b.count { at += 2 + (Int(b[at]) | (Int(b[at + 1]) << 8)) }
        if flags & 8 != 0 { while at < b.count && b[at] != 0 { at += 1 }; at += 1 }
        if flags & 16 != 0 { while at < b.count && b[at] != 0 { at += 1 }; at += 1 }
        if flags & 2 != 0 { at += 2 }
        guard at < b.count - 8 else { return data }
        let body = Data(b[at..<(b.count - 8)])
        // En Apple, "zlib" es DEFLATE puro (RFC 1951), justo lo que lleva un gzip por dentro.
        if let out = try? (body as NSData).decompressed(using: .zlib) as Data { return out }
        return data
    }
}
