import Foundation

/// Un campo del protocolo K1G: (tipo, subtipo, valor).
struct TLV {
    let type: UInt8
    let sub: UInt8
    let value: [UInt8]

    init(_ type: UInt8, _ sub: UInt8, _ value: [UInt8] = []) {
        self.type = type
        self.sub = sub
        self.value = value
    }

    var key: String { String(format: "%02X%02X", type, sub) }
}

/// Formato de paquete K1G del Tripper Dash (portado de Cleo Baquiano / REau / better-dash).
///
/// Saliente (app → tablero), big-endian:
///   [0:2] largo total · [2:4] segmentos (1 + N TLV) · [4:8] ceros · [8:10] 02 01 · [10:12] 00 05
///   [12:16] "K1G " · [16] secuencia · [17+] TLV (tipo:1)(sub:1)(largo:2)(valor)
/// Entrante (tablero → app): los TLV empiezan en el byte 8.
enum K1G {
    static let magic: [UInt8] = [0x4B, 0x31, 0x47, 0x20]

    static func build(_ tlvs: [TLV]) -> [UInt8] {
        let segments = 1 + tlvs.count
        var out: [UInt8] = [0, 0, UInt8((segments >> 8) & 0xFF), UInt8(segments & 0xFF)]
        out += [0x00, 0x00, 0x00, 0x00, 0x02, 0x01, 0x00, 0x05]
        out += magic
        out.append(0x00) // secuencia, se pone al enviar
        for t in tlvs {
            out += [t.type, t.sub, UInt8((t.value.count >> 8) & 0xFF), UInt8(t.value.count & 0xFF)]
            out += t.value
        }
        fixLength(&out)
        return out
    }

    static func build(_ tlvs: TLV...) -> [UInt8] { build(tlvs) }

    static func tlv(_ type: UInt8, _ sub: UInt8, _ values: UInt8...) -> TLV { TLV(type, sub, values) }

    static func fixLength(_ pkt: inout [UInt8]) {
        guard pkt.count >= 2 else { return }
        pkt[0] = UInt8((pkt.count >> 8) & 0xFF)
        pkt[1] = UInt8(pkt.count & 0xFF)
    }

    /// Pone el byte de secuencia (justo después de "K1G ") y corrige el largo.
    static func patchSeq(_ pkt: [UInt8], _ seq: UInt8) -> [UInt8] {
        var out = pkt
        if let k = indexOf(out, magic), k + 4 < out.count { out[k + 4] = seq }
        fixLength(&out)
        return out
    }

    /// Lee un paquete del tablero. Nunca falla: un TLV cortado se descarta.
    static func parse(_ data: [UInt8]) -> [TLV] {
        var tlvs: [TLV] = []
        guard data.count >= 8 else { return tlvs }
        let segments = (Int(data[2]) << 8) | Int(data[3])
        var i = 8
        var n = 0
        while n < segments && i + 4 <= data.count {
            let type = data[i]
            let sub = data[i + 1]
            let len = (Int(data[i + 2]) << 8) | Int(data[i + 3])
            i += 4
            if i + len > data.count { break }
            tlvs.append(TLV(type, sub, Array(data[i..<(i + len)])))
            i += len
            n += 1
        }
        return tlvs
    }

    static func indexOf(_ haystack: [UInt8], _ needle: [UInt8], fromEnd: Bool = false) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let last = haystack.count - needle.count
        let range: [Int] = fromEnd ? Array(stride(from: last, through: 0, by: -1)) : Array(0...last)
        outer: for i in range {
            for j in 0..<needle.count where haystack[i + j] != needle[j] { continue outer }
            return i
        }
        return nil
    }
}

func hexBytes(_ text: String) -> [UInt8] {
    let clean = Array(text.replacingOccurrences(of: " ", with: "").utf8)
    var out: [UInt8] = []
    out.reserveCapacity(clean.count / 2)
    var i = 0
    while i + 1 < clean.count {
        let pair = String(decoding: clean[i...(i + 1)], as: UTF8.self)
        out.append(UInt8(pair, radix: 16) ?? 0)
        i += 2
    }
    return out
}
