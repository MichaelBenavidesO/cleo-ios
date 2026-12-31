import Foundation

/// Lee un cuadro del mapa como lo manda OpenFreeMap (Mapbox Vector Tile v2, capas de OpenMapTiles)
/// y guarda solo lo que `MapTile` dibuja. Portado de `maps/VectorTile.kt`.
enum VectorTile {
    private static let point = 1, line = 2, area = 3
    private static let move = 1, draw = 2, close = 7

    /// El nombre de una calle se escribe de nuevo cada tanto: un cuarto del cuadro.
    private static let nameEvery = 1024.0
    private static let nameShort = 180.0
    private static let nameLetters = 60
    private static let unit = 1000.0

    private static let roads: [String: RoadKind] = [
        "motorway": .motorway, "trunk": .trunk, "primary": .primary, "secondary": .secondary,
        "tertiary": .tertiary, "minor": .street, "service": .service, "track": .service,
    ]
    private static let placeKinds: [String: PlaceKind] = [
        "city": .city, "town": .town, "village": .village, "suburb": .suburb, "neighbourhood": .suburb,
    ]
    private static let greens: Set<String> = ["wood", "grass"]
    private static let wanted: Set<String> = ["transportation", "transportation_name", "waterway", "water", "park", "landcover", "place", "poi"]

    struct Bad: Error {}

    static func read(_ data: Data) throws -> MapTile {
        let bytes = [UInt8](data)
        let maker = Maker()
        var wire = Wire(bytes: bytes, at: 0, end: bytes.count)
        while wire.more {
            if try wire.next() == 3 {
                var layer = try wire.part()
                try maker.layer(&layer)
            } else {
                try wire.skip()
            }
        }
        return maker.tile()
    }

    private final class Maker {
        var roadLines: [RoadLine] = []
        var rivers: [RiverLine] = []
        var areas: [MapArea] = []
        var names: [RoadName] = []
        var places: [PlaceName] = []
        var fuel: [PlaceName] = []

        func tile() -> MapTile {
            MapTile(roads: roadLines, rivers: rivers, areas: areas, names: names, places: places, fuel: fuel)
        }

        func layer(_ wire: inout Wire) throws {
            var name = ""
            var extent = MapTile.extent
            var keys: [String] = []
            var values: [String] = []
            var features: [Wire] = []
            while wire.more {
                switch try wire.next() {
                case 1: name = try wire.text()
                case 2: features.append(try wire.part())
                case 3: keys.append(try wire.text())
                case 4:
                    var v = try wire.part()
                    values.append(try value(&v))
                case 5: extent = max(1, try wire.int())
                default: try wire.skip()
                }
            }
            guard VectorTile.wanted.contains(name) else { return }
            let scale = Double(MapTile.extent) / Double(extent)
            for var f in features { try feature(name, &f, keys, values, scale) }
        }

        /// Las palabras de un valor; ningún dato dibujado pide un número.
        private func value(_ wire: inout Wire) throws -> String {
            var text = ""
            while wire.more {
                if try wire.next() == 1 { text = try wire.text() } else { try wire.skip() }
            }
            return text
        }

        private func feature(_ layer: String, _ wire: inout Wire, _ keys: [String], _ values: [String], _ scale: Double) throws {
            var tags: [String: String] = [:]
            var type = 0
            var shape: Wire?
            while wire.more {
                switch try wire.next() {
                case 2:
                    var t = try wire.part()
                    while t.more {
                        let k = try t.int()
                        let v = try t.int()
                        if k >= 0 && k < keys.count && v >= 0 && v < values.count { tags[keys[k]] = values[v] }
                    }
                case 3: type = try wire.int()
                case 4: shape = try wire.part()
                default: try wire.skip()
                }
            }
            guard var s = shape else { return }
            let lines = try VectorTile.geometry(&s, scale)
            if !lines.isEmpty { keep(layer, type, tags, lines) }
        }

        private func keep(_ layer: String, _ type: Int, _ tags: [String: String], _ lines: [[Int16]]) {
            let kind = tags["class"] ?? ""
            switch layer {
            case "transportation":
                if type == VectorTile.line, let road = VectorTile.roads[kind] {
                    let dirt = tags["surface"] == "unpaved" || kind == "track"
                    for l in lines where l.count > 2 { roadLines.append(RoadLine(kind: road, dirt: dirt, line: l)) }
                }
            case "transportation_name":
                if type == VectorTile.line, let road = VectorTile.roads[kind] {
                    var text = tags["name"] ?? ""
                    if text.isEmpty { text = tags["ref"] ?? "" }
                    text = String(text.prefix(VectorTile.nameLetters))
                    if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                        for l in lines { name(road, text, l) }
                    }
                }
            case "waterway":
                if type == VectorTile.line && kind == "river" {
                    for l in lines where l.count > 2 { rivers.append(RiverLine(line: l)) }
                }
            case "water":
                if type == VectorTile.area { areas.append(MapArea(kind: .water, rings: lines)) }
            case "park":
                if type == VectorTile.area { areas.append(MapArea(kind: .green, rings: lines)) }
            case "landcover":
                if type == VectorTile.area && VectorTile.greens.contains(kind) { areas.append(MapArea(kind: .green, rings: lines)) }
            case "place":
                if type == VectorTile.point, let p = VectorTile.placeKinds[kind] { place(&places, p, tags, lines) }
            case "poi":
                if type == VectorTile.point && kind == "fuel" { place(&fuel, .suburb, tags, lines) }
            default:
                break
            }
        }

        private func place(_ to: inout [PlaceName], _ kind: PlaceKind, _ tags: [String: String], _ lines: [[Int16]]) {
            guard let first = lines.first, first.count >= 2 else { return }
            to.append(PlaceName(kind: kind, name: String((tags["name"] ?? "").prefix(VectorTile.nameLetters)), x: first[0], y: first[1]))
        }

        /// Los puntos de una calle donde se puede escribir su nombre: la mitad de una corta, uno cada tanto de una larga.
        private func name(_ kind: RoadKind, _ text: String, _ l: [Int16]) {
            guard l.count >= 4 else { return }
            var length = 0.0
            var i = 2
            while i + 1 < l.count {
                length += hypot(Double(l[i]) - Double(l[i - 2]), Double(l[i + 1]) - Double(l[i - 1]))
                i += 2
            }
            if length < VectorTile.nameShort { return }
            let count = max(1, Int(length / VectorTile.nameEvery))
            var due = length / Double(count) / 2
            var gone = 0.0
            i = 2
            while i + 1 < l.count {
                let dx = Double(l[i]) - Double(l[i - 2])
                let dy = Double(l[i + 1]) - Double(l[i - 1])
                let part = hypot(dx, dy)
                while part > 0 && due <= gone + part && due < length {
                    let at = (due - gone) / part
                    names.append(RoadName(kind: kind, name: text,
                                          x: short(Double(l[i - 2]) + dx * at), y: short(Double(l[i - 1]) + dy * at),
                                          dx: short(dx / part * VectorTile.unit), dy: short(dy / part * VectorTile.unit)))
                    due += length / Double(count)
                }
                gone += part
                i += 2
            }
        }
    }

    static func short(_ v: Double) -> Int16 {
        guard v.isFinite else { return 0 }
        return Int16(min(max(v.rounded(), Double(Int16.min)), Double(Int16.max)))
    }

    /// Las líneas, anillos o puntos de una forma. Un punto repetido se omite.
    private static func geometry(_ wire: inout Wire, _ scale: Double) throws -> [[Int16]] {
        var all: [[Int16]] = []
        var now: [Int16] = []
        var x = 0
        var y = 0
        func add(_ px: Int16, _ py: Int16) {
            let n = now.count
            if n >= 2 && now[n - 2] == px && now[n - 1] == py { return }
            now.append(px)
            now.append(py)
        }
        while wire.more {
            let order = try wire.int()
            let times = order >> 3
            let command = order & 7
            switch command {
            case move, draw:
                for _ in 0..<times {
                    x &+= try wire.signed()
                    y &+= try wire.signed()
                    if command == move {
                        if !now.isEmpty { all.append(now) }
                        now = []
                    }
                    add(short(Double(x) * scale), short(Double(y) * scale))
                }
            case close:
                break
            default:
                if !now.isEmpty { all.append(now) }
                return all
            }
        }
        if !now.isEmpty { all.append(now) }
        return all
    }

    /// Los bytes de un mensaje protobuf, de `at` a `end`.
    struct Wire {
        let bytes: [UInt8]
        var at: Int
        let end: Int
        private var kind = 0

        init(bytes: [UInt8], at: Int, end: Int) {
            self.bytes = bytes
            self.at = at
            self.end = end
        }

        var more: Bool { at < end }

        /// El número del próximo campo.
        mutating func next() throws -> Int {
            let v = try int()
            kind = v & 7
            return v >> 3
        }

        mutating func int() throws -> Int {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard at < end else { throw Bad() }
                let b = bytes[at]
                at += 1
                if shift < 64 { result |= UInt64(b & 0x7F) << shift }
                if b < 0x80 { break }
                shift += 7
            }
            // Como en Kotlin: se conservan los 32 bits de abajo.
            return Int(UInt32(truncatingIfNeeded: result))
        }

        mutating func signed() throws -> Int {
            let v = try int()
            return (v >> 1) ^ -(v & 1)
        }

        mutating func part() throws -> Wire {
            let size = try int()
            guard size >= 0 && size <= end - at else { throw Bad() }
            let w = Wire(bytes: bytes, at: at, end: at + size)
            at += size
            return w
        }

        mutating func text() throws -> String {
            let size = try int()
            guard size >= 0 && size <= end - at else { throw Bad() }
            let s = String(decoding: bytes[at..<(at + size)], as: UTF8.self)
            at += size
            return s
        }

        mutating func skip() throws {
            switch kind {
            case 0: _ = try int()
            case 1: at += 8
            case 2: _ = try part()
            case 5: at += 4
            default: throw Bad()
            }
            guard at <= end else { throw Bad() }
        }
    }
}
