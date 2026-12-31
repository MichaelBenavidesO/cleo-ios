import Foundation

/// Un cuadro del mapa: `z` duplica los cuadros de cada lado del mundo, `x` va al este y `y` al sur.
/// Portado de `maps/MapTile.kt`.
struct TileKey: Hashable {
    let z: Int
    let x: Int
    let y: Int

    var side: Double { 1.0 / Double(1 << z) }
    var name: String { "\(z)/\(x)/\(y)" }
    var real: Bool { x >= 0 && x < (1 << z) && y >= 0 && y < (1 << z) }

    static func of(_ spot: Spot, _ z: Int) -> TileKey {
        let n = Double(1 << z)
        return TileKey(z: z, x: Int(floor(Merc.x(spot.longitude) * n)), y: Int(floor(Merc.y(spot.latitude) * n)))
    }
}

/// Las clases de calle, de la más grande a la más chica, en el orden en que se dibujan.
enum RoadKind: Int, CaseIterable, Comparable {
    case motorway, trunk, primary, secondary, tertiary, street, service
    static func < (a: RoadKind, b: RoadKind) -> Bool { a.rawValue < b.rawValue }
}

enum AreaKind: Int { case water, green }

enum PlaceKind: Int, Comparable {
    case city, town, village, suburb
    static func < (a: PlaceKind, b: PlaceKind) -> Bool { a.rawValue < b.rawValue }
}

/// Una línea del cuadro: x e y seguidos, en las unidades del cuadro (`MapTile.extent` por lado).
struct RoadLine {
    let kind: RoadKind
    let dirt: Bool
    let line: [Int16]
}

struct RiverLine { let line: [Int16] }

/// Un área con sus huecos: cada anillo cerrado, pintado con la regla par-impar.
struct MapArea {
    let kind: AreaKind
    let rings: [[Int16]]
}

/// El nombre de una calle en un punto de ella, con hacia dónde va la calle desde allí.
struct RoadName {
    let kind: RoadKind
    let name: String
    let x: Int16, y: Int16, dx: Int16, dy: Int16
}

struct PlaceName {
    let kind: PlaceKind
    let name: String
    let x: Int16, y: Int16
}

/// Lo que Cleo dibuja de un cuadro del mapa; lo demás que manda el servidor se descarta.
final class MapTile {
    static let extent = 4096
    /// Cambia con la forma del archivo: uno de otra forma se pide de nuevo.
    static let form: UInt32 = 0x434C_4931

    let roads: [RoadLine]
    let rivers: [RiverLine]
    let areas: [MapArea]
    let names: [RoadName]
    let places: [PlaceName]
    let fuel: [PlaceName]

    init(roads: [RoadLine], rivers: [RiverLine], areas: [MapArea], names: [RoadName], places: [PlaceName], fuel: [PlaceName]) {
        self.roads = roads
        self.rivers = rivers
        self.areas = areas
        self.names = names
        self.places = places
        self.fuel = fuel
    }

    // MARK: Forma propia en el disco del teléfono (comprimida con LZFSE)

    func encoded() -> Data? {
        var o = ByteWriter()
        o.u32(Self.form)
        o.count(roads.count)
        for r in roads { o.u8(UInt8(r.kind.rawValue)); o.u8(r.dirt ? 1 : 0); o.line(r.line) }
        o.count(rivers.count)
        for r in rivers { o.line(r.line) }
        o.count(areas.count)
        for a in areas {
            o.u8(UInt8(a.kind.rawValue))
            o.count(a.rings.count)
            for ring in a.rings { o.line(ring) }
        }
        o.count(names.count)
        for n in names {
            o.u8(UInt8(n.kind.rawValue)); o.text(n.name)
            o.i16(n.x); o.i16(n.y); o.i16(n.dx); o.i16(n.dy)
        }
        for list in [places, fuel] {
            o.count(list.count)
            for p in list { o.u8(UInt8(p.kind.rawValue)); o.text(p.name); o.i16(p.x); o.i16(p.y) }
        }
        return try? (o.data as NSData).compressed(using: .lzfse) as Data
    }

    static func decoded(_ packed: Data) -> MapTile? {
        guard let raw = try? (packed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        var i = ByteReader(Array(raw))
        do {
            guard try i.u32() == form else { return nil }
            func road() throws -> RoadKind {
                guard let k = RoadKind(rawValue: Int(try i.u8())) else { throw ByteReader.Bad() }
                return k
            }
            func place() throws -> PlaceKind {
                guard let k = PlaceKind(rawValue: Int(try i.u8())) else { throw ByteReader.Bad() }
                return k
            }
            var roads: [RoadLine] = []
            for _ in 0..<(try i.count()) {
                let k = try road(); let dirt = try i.u8() != 0
                roads.append(RoadLine(kind: k, dirt: dirt, line: try i.line()))
            }
            var rivers: [RiverLine] = []
            for _ in 0..<(try i.count()) { rivers.append(RiverLine(line: try i.line())) }
            var areas: [MapArea] = []
            for _ in 0..<(try i.count()) {
                guard let k = AreaKind(rawValue: Int(try i.u8())) else { return nil }
                var rings: [[Int16]] = []
                for _ in 0..<(try i.count()) { rings.append(try i.line()) }
                areas.append(MapArea(kind: k, rings: rings))
            }
            var names: [RoadName] = []
            for _ in 0..<(try i.count()) {
                let k = try road(); let text = try i.text()
                names.append(RoadName(kind: k, name: text, x: try i.i16(), y: try i.i16(), dx: try i.i16(), dy: try i.i16()))
            }
            var lists: [[PlaceName]] = []
            for _ in 0..<2 {
                var list: [PlaceName] = []
                for _ in 0..<(try i.count()) {
                    let k = try place(); let text = try i.text()
                    list.append(PlaceName(kind: k, name: text, x: try i.i16(), y: try i.i16()))
                }
                lists.append(list)
            }
            return MapTile(roads: roads, rivers: rivers, areas: areas, names: names, places: lists[0], fuel: lists[1])
        } catch {
            return nil
        }
    }
}

struct ByteWriter {
    private(set) var data = Data()

    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func i16(_ v: Int16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func count(_ n: Int) { u32(UInt32(n)) }
    mutating func line(_ l: [Int16]) {
        count(l.count)
        for v in l { i16(v) }
    }
    mutating func text(_ s: String) {
        let bytes = Array(s.utf8.prefix(255 * 4))
        count(bytes.count)
        data.append(contentsOf: bytes)
    }
}

struct ByteReader {
    struct Bad: Error {}
    private let bytes: [UInt8]
    private var at = 0
    private static let most = 2_000_000

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func u8() throws -> UInt8 {
        guard at < bytes.count else { throw Bad() }
        defer { at += 1 }
        return bytes[at]
    }

    mutating func u32() throws -> UInt32 {
        guard at + 4 <= bytes.count else { throw Bad() }
        let v = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        at += 4
        return v
    }

    mutating func i16() throws -> Int16 {
        guard at + 2 <= bytes.count else { throw Bad() }
        let v = UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
        at += 2
        return Int16(bitPattern: v)
    }

    mutating func count() throws -> Int {
        let n = Int(try u32())
        guard n <= Self.most else { throw Bad() }
        return n
    }

    mutating func line() throws -> [Int16] {
        let n = try count()
        guard at + n * 2 <= bytes.count else { throw Bad() }
        var out = [Int16](repeating: 0, count: n)
        for k in 0..<n { out[k] = try i16() }
        return out
    }

    mutating func text() throws -> String {
        let n = try count()
        guard at + n <= bytes.count else { throw Bad() }
        defer { at += n }
        return String(decoding: bytes[at..<(at + n)], as: UTF8.self)
    }
}
