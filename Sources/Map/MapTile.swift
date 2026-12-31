import Foundation

// Portado de maps/MapTile.kt y maps/VectorTile.kt de Cleo Baquiano (AGPL-3.0).

/// Un cuadro del mapa: `z` duplica los cuadros por lado, `x` va al este y `y` al sur.
struct TileKey: Hashable {
    let z: Int, x: Int, y: Int
    var side: Double { 1.0 / Double(1 << z) }
    var real: Bool { x >= 0 && y >= 0 && x < 1 << z && y < 1 << z }

    static func of(_ spot: Spot, _ z: Int) -> TileKey {
        let n = Double(1 << z)
        return TileKey(z: z, x: Int((World.x(spot.lng) * n).rounded(.down)), y: Int((World.y(spot.lat) * n).rounded(.down)))
    }
}

/// Las clases de vía, de la más grande a la más pequeña, como se dibujan.
enum RoadKind: Int, CaseIterable { case motorway, trunk, primary, secondary, tertiary, street, service }
enum AreaKind { case water, green }
enum PlaceKind: Int { case city, town, village, suburb }

/// Una línea del cuadro: x, y, x, y… en unidades del cuadro (`MapTile.extent` por lado).
struct RoadLine { let kind: RoadKind; let dirt: Bool; let line: [Int16] }
/// Un área con sus huecos (regla par-impar).
struct Area { let kind: AreaKind; let rings: [[Int16]] }
/// El nombre de una vía en un punto de ella, y hacia dónde sigue la vía (milésimas).
struct RoadName { let kind: RoadKind; let name: String; let x, y, dx, dy: Int16 }
struct PlaceName { let kind: PlaceKind; let name: String; let x, y: Int16 }

/// Lo que Cleo dibuja de un cuadro; todo lo demás que manda el servidor se deja fuera.
final class MapTile {
    static let extent = 4096
    var roads: [RoadLine] = []
    var rivers: [[Int16]] = []
    var areas: [Area] = []
    var names: [RoadName] = []
    var places: [PlaceName] = []
    var fuel: [PlaceName] = []

    static func inside(_ x: Int16, _ y: Int16) -> Bool { x >= 0 && y >= 0 && Int(x) < extent && Int(y) < extent }
}

/// Lee un cuadro como lo manda OpenFreeMap (Mapbox Vector Tile 2, capas de OpenMapTiles).
enum VectorTile {
    struct Broken: Error {}

    private static let roads: [String: RoadKind] = [
        "motorway": .motorway, "trunk": .trunk, "primary": .primary, "secondary": .secondary, "tertiary": .tertiary,
        "minor": .street, "service": .service, "track": .service,
    ]
    private static let places: [String: PlaceKind] = [
        "city": .city, "town": .town, "village": .village, "suburb": .suburb, "neighbourhood": .suburb,
    ]
    private static let wanted: Set<String> = ["transportation", "transportation_name", "waterway", "water", "park", "landcover", "place", "poi"]

    /// El nombre de una vía se repite cada tantas unidades: un cuarto del cuadro.
    private static let nameEvery = 1024.0
    private static let nameShort = 180.0
    private static let nameLetters = 60

    static func read(_ data: Data) throws -> MapTile {
        let bytes = [UInt8](data)
        let tile = MapTile()
        try bytes.withUnsafeBufferPointer { buffer in
            var wire = Wire(buffer, 0, buffer.count)
            while wire.more { if try wire.next() == 3 { try layer(wire.part(), into: tile) } else { try wire.skip() } }
        }
        return tile
    }

    private static func layer(_ whole: Wire, into tile: MapTile) throws {
        var wire = whole
        var name = ""
        var extent = MapTile.extent
        var keys: [String] = [], values: [String] = [], features: [Wire] = []
        while wire.more {
            switch try wire.next() {
            case 1: name = try wire.text()
            case 2: features.append(try wire.part())
            case 3: keys.append(try wire.text())
            case 4: values.append(try value(wire.part()))
            case 5: extent = max(1, try wire.int())
            default: try wire.skip()
            }
        }
        guard wanted.contains(name) else { return }
        let scale = Double(MapTile.extent) / Double(extent)
        for f in features { try feature(name, f, keys, values, scale, tile) }
    }

    private static func value(_ whole: Wire) throws -> String {
        var wire = whole
        var text = ""
        while wire.more { if try wire.next() == 1 { text = try wire.text() } else { try wire.skip() } }
        return text
    }

    private static func feature(_ layer: String, _ whole: Wire, _ keys: [String], _ values: [String], _ scale: Double, _ tile: MapTile) throws {
        var wire = whole
        var tags: [String: String] = [:]
        var type = 0
        var shape: Wire?
        while wire.more {
            switch try wire.next() {
            case 2:
                var t = try wire.part()
                while t.more {
                    let key = try t.int(), value = try t.int()
                    if key < keys.count && value < values.count { tags[keys[key]] = values[value] }
                }
            case 3: type = try wire.int()
            case 4: shape = try wire.part()
            default: try wire.skip()
            }
        }
        guard let shape = shape else { return }
        let lines = try geometry(shape, scale)
        guard let first = lines.first else { return }
        let kind = tags["class"] ?? ""
        let point = type == 1, line = type == 2, area = type == 3
        func named(_ kind: PlaceKind) -> PlaceName {
            PlaceName(kind: kind, name: String((tags["name"] ?? "").prefix(nameLetters)), x: first[0], y: first[1])
        }
        switch layer {
        case "transportation":
            guard line, let road = roads[kind] else { return }
            let dirt = tags["surface"] == "unpaved" || kind == "track"
            for l in lines where l.count > 2 { tile.roads.append(RoadLine(kind: road, dirt: dirt, line: l)) }
        case "transportation_name":
            guard line, let road = roads[kind] else { return }
            let own = tags["name"] ?? ""
            let name = String((own.isEmpty ? tags["ref"] ?? "" : own).prefix(nameLetters))
            if !name.trimmingCharacters(in: .whitespaces).isEmpty { for l in lines { place(road, name, l, tile) } }
        case "waterway":
            if line && kind == "river" { tile.rivers += lines.filter { $0.count > 2 } }
        case "water": if area { tile.areas.append(Area(kind: .water, rings: lines)) }
        case "park": if area { tile.areas.append(Area(kind: .green, rings: lines)) }
        case "landcover": if area && (kind == "wood" || kind == "grass") { tile.areas.append(Area(kind: .green, rings: lines)) }
        case "place": if point, let p = places[kind] { tile.places.append(named(p)) }
        case "poi": if point && kind == "fuel" { tile.fuel.append(named(.suburb)) }
        default: break
        }
    }

    /// Dónde escribir el nombre de una vía: en la mitad si es corta, cada tanto si es larga.
    private static func place(_ kind: RoadKind, _ name: String, _ l: [Int16], _ tile: MapTile) {
        guard l.count > 2 else { return }
        var length = 0.0
        for i in stride(from: 2, to: l.count, by: 2) { length += hypot(Double(l[i]) - Double(l[i - 2]), Double(l[i + 1]) - Double(l[i - 1])) }
        if length < nameShort { return }
        let each = length / Double(max(1, Int(length / nameEvery)))
        var due = each / 2
        var gone = 0.0
        for i in stride(from: 2, to: l.count, by: 2) {
            let x = Double(l[i - 2]), y = Double(l[i - 1])
            let dx = Double(l[i]) - x, dy = Double(l[i + 1]) - y
            let part = hypot(dx, dy)
            while part > 0 && due <= gone + part && due < length {
                let at = (due - gone) / part
                tile.names.append(RoadName(kind: kind, name: name, x: short(x + dx * at), y: short(y + dy * at),
                                           dx: short(dx / part * 1000), dy: short(dy / part * 1000)))
                due += each
            }
            gone += part
        }
    }

    private static func short(_ v: Double) -> Int16 { Int16(clamping: Int(v.rounded())) }

    /// Las líneas, anillos o puntos de una figura. Los puntos repetidos se quitan.
    private static func geometry(_ whole: Wire, _ scale: Double) throws -> [[Int16]] {
        var wire = whole
        var all: [[Int16]] = []
        var now: [Int16] = []
        var x = 0, y = 0
        while wire.more {
            let order = try wire.int()
            let move = order & 7 == 1
            if move || order & 7 == 2 {
                for _ in 0..<(order >> 3) {
                    x += try wire.signed()
                    y += try wire.signed()
                    if move && !now.isEmpty { all.append(now); now = [] }
                    let sx = short(Double(x) * scale), sy = short(Double(y) * scale)
                    let n = now.count
                    if n >= 2 && now[n - 2] == sx && now[n - 1] == sy { continue }
                    now.append(sx)
                    now.append(sy)
                }
            } else if order & 7 != 7 {
                return all
            }
        }
        if !now.isEmpty { all.append(now) }
        return all
    }

    /// Los bytes de un mensaje protobuf, de `at` a `end`.
    private struct Wire {
        private let bytes: UnsafeBufferPointer<UInt8>
        private var at: Int
        private let end: Int
        private var kind = 0

        init(_ bytes: UnsafeBufferPointer<UInt8>, _ at: Int, _ end: Int) { self.bytes = bytes; self.at = at; self.end = end }

        var more: Bool { at < end }

        mutating func next() throws -> Int {
            let v = try int()
            kind = v & 7
            return v >> 3
        }

        mutating func raw() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard at < end else { throw Broken() }
                let b = bytes[at]
                at += 1
                if shift < 64 { result |= UInt64(b & 0x7F) << shift }
                if b < 0x80 { return result }
                shift += 7
            }
        }

        mutating func int() throws -> Int { Int(truncatingIfNeeded: UInt32(truncatingIfNeeded: try raw())) }

        mutating func signed() throws -> Int {
            let v = UInt32(truncatingIfNeeded: try raw())
            return Int(Int32(bitPattern: v >> 1) ^ -Int32(v & 1))
        }

        mutating func part() throws -> Wire {
            let size = try int()
            guard size <= end - at else { throw Broken() }
            defer { at += size }
            return Wire(bytes, at, at + size)
        }

        mutating func text() throws -> String {
            let size = try int()
            guard size <= end - at else { throw Broken() }
            defer { at += size }
            return String(decoding: UnsafeBufferPointer(rebasing: bytes[at..<(at + size)]), as: UTF8.self)
        }

        mutating func skip() throws {
            switch kind {
            case 0: _ = try raw()
            case 1: at += 8
            case 2: _ = try part()
            case 5: at += 4
            default: throw Broken()
            }
            if at > end { throw Broken() }
        }
    }
}
