import Foundation

// Portado de maps/TileKeeper.kt de Cleo Baquiano (AGPL-3.0).

/// Deja pasar a unos pocos a la vez.
private actor Gate {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ free: Int) { self.free = free }

    func enter() async {
        if free > 0 { free -= 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
    }
}

/// Los cuadros del mapa: en memoria, en el disco del teléfono y en OpenFreeMap (gratis, sin clave; © OpenMapTiles, datos de
/// OpenStreetMap). Cada cuadro se pide una vez y se guarda: lo ya recorrido o descargado funciona sin señal.
final class TileKeeper {
    static let shared = TileKeeper()

    enum Trouble { case noNetwork, noAnswer }
    struct Load: Equatable {
        var done: Int, all: Int
        /// Terminó, y terminó completo.
        var over: Bool, full: Bool
    }

    private struct State {
        var memory: [TileKey: MapTile] = [:]
        var used: [TileKey: Int] = [:]
        var clock = 0
        var asked = Set<TileKey>()
        var failedAt: [TileKey: Date] = [:]
        var trouble: Trouble?
        var arrived = 0
        var toldAt = Date.distantPast
        var pattern: String?
    }

    private static let home = "https://tiles.openfreemap.org/"
    private static let keep: TimeInterval = 60 * 24 * 3600
    private static let inMemory = 48
    private static let mostDisk = 600_000_000

    private let state = Locked(State())
    private let gate = Gate(4)
    let folder: URL

    init(folder: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        var place = folder ?? base.appendingPathComponent("mapa", isDirectory: true)
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        // El mapa se puede volver a bajar: no ocupa la copia de iCloud.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        self.folder = place
    }

    /// Por qué no llegó el último cuadro pedido; nil si llegó.
    var trouble: Trouble? { state.get().trouble }
    /// Sube con cada cuadro que llega: así un mapa quieto sabe que hay algo nuevo por dibujar.
    var arrived: Int { state.get().arrived }

    private func file(_ key: TileKey) -> URL { folder.appendingPathComponent("\(key.z)/\(key.x)/\(key.y)") }

    private func remembered(_ key: TileKey) -> MapTile? {
        var tile: MapTile?
        state.update { s in
            tile = s.memory[key]
            if tile != nil { s.clock += 1; s.used[key] = s.clock }
        }
        return tile
    }

    private func put(_ key: TileKey, _ tile: MapTile) {
        state.update { s in
            s.memory[key] = tile
            s.clock += 1
            s.used[key] = s.clock
            if s.memory.count > Self.inMemory, let oldest = s.used.min(by: { $0.value < $1.value })?.key {
                s.memory[oldest] = nil
                s.used[oldest] = nil
            }
            s.failedAt[key] = nil
            s.arrived += 1
        }
    }

    /// El cuadro si está a la mano; si no, se busca y `arrived` sube cuando esté. Nunca espera.
    func tile(_ key: TileKey) -> MapTile? {
        if let known = remembered(key) { return known }
        var ask = false
        state.update { s in
            if let failed = s.failedAt[key], Date().timeIntervalSince(failed) < 6 { return }
            ask = s.asked.insert(key).inserted
        }
        if ask {
            Task.detached(priority: .userInitiated) {
                let tile = await self.load(key)
                if let tile = tile { self.put(key, tile) }
                self.state.update { s in
                    if tile == nil { s.failedAt[key] = Date() }
                    s.asked.remove(key)
                }
            }
        }
        return nil
    }

    /// El cuadro, esperando al disco o a la red.
    func bring(_ key: TileKey) async -> MapTile? {
        if let known = remembered(key) { return known }
        guard let tile = await load(key) else { return nil }
        put(key, tile)
        return tile
    }

    private func age(_ url: URL) -> TimeInterval? {
        guard let made = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
        return Date().timeIntervalSince(made)
    }

    func has(_ key: TileKey) -> Bool { (age(file(key)) ?? .infinity) < Self.keep }

    private func load(_ key: TileKey) async -> MapTile? {
        let url = file(key)
        let kept = (try? Data(contentsOf: url)).flatMap { try? VectorTile.read(Self.unpack($0)) }
        if let kept = kept {
            if has(key) { return kept }
            put(key, kept)
        }
        do {
            let tile = try VectorTile.read(try await fetch(key))
            state.update { $0.trouble = nil }
            return tile
        } catch {
            told(error)
            return kept
        }
    }

    /// El cuadro del servidor, ya guardado en el disco.
    private func fetch(_ key: TileKey) async throws -> Data {
        await gate.enter()
        do {
            let data = try await fetchNow(key)
            await gate.leave()
            return data
        } catch {
            await gate.leave()
            throw error
        }
    }

    private func fetchNow(_ key: TileKey) async throws -> Data {
        var raw: Data
        do {
            raw = try await Net.fetch(URLRequest(url: try await link(key, renew: false)), timeout: 12)
        } catch NetError.http(404) {
            // El mapa se rehace cada semana y la dirección del anterior deja de existir.
            raw = try await Net.fetch(URLRequest(url: try await link(key, renew: true)), timeout: 12)
        }
        raw = try Self.gunzip(raw)
        _ = try VectorTile.read(raw) // que no se guarde algo ilegible
        let url = file(key)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.pack(raw).write(to: url, options: .atomic)
        return raw
    }

    private func link(_ key: TileKey, renew: Bool) async throws -> URL {
        var pattern = renew ? nil : state.get().pattern
        if pattern == nil {
            struct Planet: Decodable { let tiles: [String] }
            guard let server = URL(string: Self.home + "planet") else { throw NetError.badURL }
            let planet = try JSONDecoder().decode(Planet.self, from: try Self.gunzip(try await Net.fetch(URLRequest(url: server), timeout: 12)))
            guard let found = planet.tiles.first, found.hasPrefix(Self.home) else { throw NetError.malformed }
            state.update { $0.pattern = found }
            pattern = found
        }
        let text = (pattern ?? "").replacingOccurrences(of: "{z}", with: "\(key.z)")
            .replacingOccurrences(of: "{x}", with: "\(key.x)").replacingOccurrences(of: "{y}", with: "\(key.y)")
        guard let url = URL(string: text) else { throw NetError.badURL }
        return url
    }

    /// Una falla al registro, máximo una por minuto y sin decir dónde está el motociclista.
    private func told(_ error: Error) {
        var tell = false
        state.update { s in
            if case NetError.http = error { s.trouble = .noAnswer } else { s.trouble = .noNetwork }
            if Date().timeIntervalSince(s.toldAt) > 60 { s.toldAt = Date(); tell = true }
        }
        if tell { dlog("mapa", "no llegó un cuadro: \(error.localizedDescription)") }
    }

    // MARK: Descargas

    /// Trae `keys` al teléfono y cuenta cómo va. Para en el límite de OpenFreeMap o tras muchas fallas seguidas (sin señal).
    func download(_ keys: [TileKey], _ on: @escaping (Load) -> Void) async {
        let wanted = Array(keys.filter { !has($0) }.prefix(Tiles.most))
        on(Load(done: 0, all: wanted.count, over: wanted.isEmpty, full: true))
        if wanted.isEmpty { return }
        struct Work { var next = 0, done = 0, bytes = 0, failures = 0 }
        let work = Locked(Work())
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    while !Task.isCancelled {
                        var key: TileKey?
                        work.update { w in
                            if w.failures < 12 && w.bytes < Tiles.mostBytes && w.next < wanted.count { key = wanted[w.next]; w.next += 1 }
                        }
                        guard let k = key else { return }
                        do {
                            let data = try await self.fetch(k)
                            work.update { w in w.failures = 0; w.done += 1; w.bytes += data.count / 2 }
                            self.state.update { $0.trouble = nil }
                        } catch {
                            if Task.isCancelled { return }
                            work.update { $0.failures += 1 }
                            self.told(error)
                        }
                        on(Load(done: work.get().done, all: wanted.count, over: false, full: true))
                    }
                }
            }
        }
        if Task.isCancelled { return }
        let done = work.get().done
        state.update { $0.arrived += 1 }
        dlog("mapa", "descarga: \(done) de \(wanted.count) cuadros")
        on(Load(done: done, all: wanted.count, over: true, full: done == wanted.count))
        tidy()
    }

    private func files() -> [(url: URL, size: Int, date: Date)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [] }
        return all.compactMap { item in
            guard let url = item as? URL, let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return nil }
            return (url, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast)
        }
    }

    func megabytes() -> Int { files().reduce(0) { $0 + $1.size } / 1_000_000 }

    func clear() {
        state.update { $0.memory.removeAll(); $0.used.removeAll(); $0.failedAt.removeAll() }
        for item in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// Quita los cuadros más viejos cuando son demasiados.
    private func tidy() {
        var size = 0
        for f in files().sorted(by: { $0.date > $1.date }) {
            size += f.size
            if size > Self.mostDisk { try? FileManager.default.removeItem(at: f.url) }
        }
    }

    // MARK: Compresión

    private static func pack(_ data: Data) throws -> Data {
        data.isEmpty ? data : try (data as NSData).compressed(using: .zlib) as Data
    }

    private static func unpack(_ data: Data) throws -> Data {
        data.isEmpty ? data : try (data as NSData).decompressed(using: .zlib) as Data
    }

    /// OpenFreeMap manda los cuadros en gzip. URLSession los abre solo; por la vía celular llegan cerrados.
    static func gunzip(_ data: Data) throws -> Data {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1F, b[1] == 0x8B else { return data }
        let flags = b[3]
        var at = 10
        if flags & 4 != 0 { at += 2 + Int(b[at]) + Int(b[at + 1]) << 8 }
        for flag: UInt8 in [8, 16] where flags & flag != 0 {
            while at < b.count && b[at] != 0 { at += 1 }
            at += 1
        }
        if flags & 2 != 0 { at += 2 }
        guard at < b.count - 8 else { throw NetError.malformed }
        return try (Data(b[at..<(b.count - 8)]) as NSData).decompressed(using: .zlib) as Data
    }
}
