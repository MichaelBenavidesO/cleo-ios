import Foundation

/// Lo que el teléfono le dice al tablero en cada latido.
struct PhoneStatus {
    var batteryPercent: Int
    var charging: Bool
    var gpsOn: Bool
    var signalPresent: Bool
    /// Rumbo en grados 0..359, o -1 si no se sabe.
    var bearingDeg: Int = -1
}

struct DashWeather {
    var tempC: Int
    /// 06 08: 1 nublado, 2 tormenta, 3 lluvia, 4 nieve, 5 sol.
    var icon: Int
}

enum CallState: UInt8 {
    case ringing = 0x0A
    case inCall = 0x14
    case callingOut = 0x1E
    case none = 0x32
}

/// Lo que el tablero muestra de la guía: la burbuja de la maniobra y las distancias.
struct DashNav: Equatable {
    var maneuver: Int
    var primaryDist: Int
    var primaryUnit: Int
    var totalDist: Int
    var totalUnit: Int
    var road: String
    var remainingSeconds: Int
    var etaHHMM: String
    var proximity: Int?
    var nextManeuver: Int?
}

/// Catálogo de paquetes K1G, portado de DashCommands.kt de Cleo Baquiano.
enum DashCommands {
    // MARK: Autenticación

    static func authRequest() -> [UInt8] { hexBytes("0016000200000000020100054b314720000804000101") }

    /// RSA(SSID ‖ clave AES-256). El cifrado debe medir 128 bytes.
    static func authSendKey(_ ciphertext: [UInt8]) -> [UInt8] {
        hexBytes("0095000200000000020100054B3147200008000080") + ciphertext
    }

    // MARK: Ráfaga inicial

    static func initialBurst(hostname: String, status: PhoneStatus?) -> [[UInt8]] {
        var last = hexBytes("0044000a00000000020100054b3147200906080001ff060300015506040001a2060f0001aa" +
                            "0601000101054c000113052d00020000051b0001190521000132054d000132")
        if let status = status { applyStatus(&last, status) }
        return [
            authRequest(),
            hostnameAnnounce(hostname),
            timeSync(),
            hexBytes("0016000200000000020100054b314720030557000155"),
            hexBytes("0016000200000000020100054b3147200405560001aa"),
            hexBytes("0016000200000000020100054b3147200506050001aa"),
            hexBytes("0016000200000000020100054b3147200605170001aa"),
            hexBytes("001d000200000000020100054b314720080a020008aa55000000000000"),
            last,
        ]
    }

    /// 06 06: hora, minuto, segundo. El tablero no tiene reloj propio.
    static func timeSync(_ date: Date = Date()) -> [UInt8] {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return K1G.build(K1G.tlv(0x06, 0x06, UInt8(c.hour ?? 0), UInt8(c.minute ?? 0), UInt8(c.second ?? 0)))
    }

    /// Nombre que aparece en "Conectado a …".
    static func hostnameAnnounce(_ hostname: String) -> [UInt8] {
        let raw = latin1(hostname, max: 200)
        var out = hexBytes("0021000200000000020100054b314720")
        out += [0x01, 0x06, 0x0B, 0x00, UInt8(raw.count + 1)]
        out += raw
        out.append(0x00)
        K1G.fixLength(&out)
        return out
    }

    // MARK: Navegación

    static func navContext() -> [UInt8] { hexBytes("0016000200000000020100054B31472000052E00011E") }
    static func emptyLists() -> [UInt8] {
        hexBytes("002A000600000000020100054B31472000052F0001000530000100053100010005320001000533000100")
    }
    static func navStart() -> [UInt8] { hexBytes("0016000200000000020100054B31472000068000010B") }
    static func navPlaceholder() -> [UInt8] { K1G.build(K1G.tlv(0x06, 0x0A, 0x00, 0x00)) }

    // MARK: Proyección

    static func projectionFrame() -> [UInt8] { hexBytes("0016000200000000020100054B314720000556000155") }
    static func projectionOn() -> [UInt8] { hexBytes("0016000200000000020100054B314720000605000155") }
    static func projectionStop() -> [UInt8] { hexBytes("0016000200000000020100054B3147200005560001AA") }
    static func projectionOff() -> [UInt8] { hexBytes("0016000200000000020100054B3147200006050001AA") }

    /// Respuesta obligatoria al 09 06 55 del tablero.
    static func frameDecodedIdr() -> [UInt8] { hexBytes("0016000200000000020100054B314720000611000155") }
    /// Respuesta al 09 04 55.
    static func frameDecodedP() -> [UInt8] { hexBytes("0016000200000000020100054B314720000612000155") }

    static func buttonAck(_ code: UInt8) -> [UInt8] { K1G.build(K1G.tlv(0x06, 0x80, code)) }
    /// 06 0C = 30: los iconos "-" y "+" del ZOOM.
    static func zoomIcons() -> [UInt8] { K1G.build(K1G.tlv(0x06, 0x0C, 0x30)) }

    static func exitBack() -> [UInt8] { K1G.build(K1G.tlv(0x06, 0x80, 0x12)) }
    static func exitProjectionIdle() -> [UInt8] { K1G.build(K1G.tlv(0x06, 0x05, 0xAA)) }
    static func exitSessionBoundary() -> [UInt8] { K1G.build(K1G.tlv(0x05, 0x17, 0xAA)) }

    // MARK: Latido de estado (1 Hz)

    private static let heartbeatTemplate = hexBytes(
        "0049000b00000000020100054b3147200006080001050610000139060300015506040001a2060f0001aa" +
        "0601000101054c000113052d00020000051b0001190521000132054d000132")

    static func heartbeat(weather: DashWeather?, status: PhoneStatus?, call: CallState) -> [UInt8] {
        var pkt = heartbeatTemplate
        patchByte(&pkt, 0x06, 0x08, UInt8(weather?.icon ?? 0xFF))
        if let w = weather { patchByte(&pkt, 0x06, 0x10, UInt8(clamping: min(max(w.tempC, -40), 100) + 40)) }
        if let s = status { applyStatus(&pkt, s) }
        patchByte(&pkt, 0x05, 0x21, call.rawValue)
        return weather == nil ? withoutTlv(pkt, 0x06, 0x10, 1) : pkt
    }

    private static func applyStatus(_ pkt: inout [UInt8], _ s: PhoneStatus) {
        patchByte(&pkt, 0x06, 0x04, UInt8(min(max(s.batteryPercent, 0), 100) + 100))
        patchByte(&pkt, 0x06, 0x0F, s.charging ? 0x55 : 0xAA)
        patchByte(&pkt, 0x06, 0x03, s.gpsOn ? 0x55 : 0xAA)
        patchByte(&pkt, 0x06, 0x01, s.signalPresent ? 0x01 : 0x00)
        if (0..<360).contains(s.bearingDeg) { patchWord(&pkt, 0x05, 0x2D, s.bearingDeg) }
    }

    private static func patchByte(_ pkt: inout [UInt8], _ type: UInt8, _ sub: UInt8, _ value: UInt8, fromEnd: Bool = false) {
        if let i = K1G.indexOf(pkt, [type, sub, 0x00, 0x01], fromEnd: fromEnd), i + 4 < pkt.count { pkt[i + 4] = value }
    }

    private static func patchWord(_ pkt: inout [UInt8], _ type: UInt8, _ sub: UInt8, _ value: Int, fromEnd: Bool = false) {
        if let i = K1G.indexOf(pkt, [type, sub, 0x00, 0x02], fromEnd: fromEnd), i + 5 < pkt.count {
            pkt[i + 4] = UInt8((value >> 8) & 0xFF)
            pkt[i + 5] = UInt8(value & 0xFF)
        }
    }

    // MARK: Tarjeta de ruta (0x007E)

    private static let navTemplate = hexBytes(
        "007e001100000000020100054b314720250501001444657374696e6f20646520746573746520303100" +
        "050200013c050300013405050002000a05060001300507000130050800043033303305540001300509" +
        "0002004f0546000110050a000155050c000104050b0006303031303030055500012006050001aa060d0001aa")

    private static let navParts: (prefix: [UInt8], suffix: [UInt8]) = {
        let magic = K1G.indexOf(navTemplate, K1G.magic) ?? 12
        let seqOff = magic + 4
        let titleLen = (Int(navTemplate[seqOff + 3]) << 8) | Int(navTemplate[seqOff + 4])
        return (Array(navTemplate[0..<seqOff]), Array(navTemplate[(seqOff + 5 + titleLen)...]))
    }()

    static let maneuverNone = 0xFF
    static let maneuverOmit = -1
    static let maneuverArrivalPin = 0x3C
    static let unitKmTenths = 0x10
    static let unitMeters = 0x30

    /// La tarjeta de ruta: se manda antes de navStart y luego ~1 Hz, o el tablero cierra su decodificador a los ~15 s.
    static func routeCard(title: String, projectionOn: Bool, maneuver: Int? = nil, primaryUnit: Int? = nil,
                          totalDist: Int? = nil, totalUnit: Int? = nil, etaHHMM: String? = nil,
                          decimalComma: Bool = true, remainingSeconds: Int? = nil,
                          nextManeuver: Int? = nil, proximity: Int? = nil) -> [UInt8] {
        let titleBytes = latin1(title, max: roadMax) + [0x00]
        var bytes = navParts.prefix
        bytes.append(0x00)
        bytes += [0x05, 0x01, UInt8((titleBytes.count >> 8) & 0xFF), UInt8(titleBytes.count & 0xFF)]
        bytes += titleBytes
        bytes += navParts.suffix

        patchByte(&bytes, 0x06, 0x05, projectionOn ? 0x55 : 0xAA, fromEnd: true)
        patchByte(&bytes, 0x05, 0x0A, decimalComma ? 0xAA : 0x55, fromEnd: true)
        if let m = maneuver, m != maneuverOmit { patchByte(&bytes, 0x05, 0x02, UInt8(m & 0xFF), fromEnd: true) }
        if let u = primaryUnit { patchByte(&bytes, 0x05, 0x06, UInt8(u & 0xFF), fromEnd: true) }
        if let n = nextManeuver { patchByte(&bytes, 0x05, 0x03, UInt8(n & 0xFF), fromEnd: true) }
        if let p = proximity { patchByte(&bytes, 0x05, 0x0C, UInt8(p & 0xFF), fromEnd: true) }
        if let r = remainingSeconds, r >= 0 { patchRemaining(&bytes, r) }
        patchWord(&bytes, 0x05, 0x09, totalDist ?? 0, fromEnd: true)
        if let u = totalUnit { patchByte(&bytes, 0x05, 0x46, UInt8(u & 0xFF), fromEnd: true) }
        if let eta = etaHHMM, eta.count == 4, let m = K1G.indexOf(bytes, [0x05, 0x08, 0x00, 0x04], fromEnd: true), m + 8 <= bytes.count {
            for (i, ch) in eta.utf8.enumerated() { bytes[m + 4 + i] = ch }
        }
        K1G.fixLength(&bytes)

        var card = withoutTlv(bytes, 0x05, 0x05, 2)
        if (totalDist ?? 0) <= 0 { card = withoutTlv(withoutTlv(card, 0x05, 0x09, 2), 0x05, 0x46, 1) }
        if let r = remainingSeconds, r < 0 { card = withoutTlv(withoutTlv(card, 0x05, 0x0B, 6), 0x05, 0x55, 1) }
        return maneuver == maneuverOmit ? withoutTlv(card, 0x05, 0x02, 1) : card
    }

    static func idleRouteCard(title: String, projectionOn: Bool, clockHHMM: String) -> [UInt8] {
        routeCard(title: title, projectionOn: projectionOn, maneuver: maneuverArrivalPin, etaHHMM: clockHHMM)
    }

    /// Tiempo restante: HHMMDD en ASCII y la unidad (0x30 días, 0x10 horas, 0x20 minutos).
    private static func patchRemaining(_ bytes: inout [UInt8], _ seconds: Int) {
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        let units: UInt8 = days > 0 ? 0x30 : (hours > 0 ? 0x10 : 0x20)
        let text = String(format: "%02d%02d%02d", hours, minutes, min(days, 99))
        if let t = K1G.indexOf(bytes, [0x05, 0x0B, 0x00, 0x06], fromEnd: true), t + 10 <= bytes.count {
            for (i, ch) in text.utf8.enumerated() { bytes[t + 4 + i] = ch }
        }
        patchByte(&bytes, 0x05, 0x55, units, fromEnd: true)
    }

    /// Paquete de guía activa (~1 Hz): glifo de maniobra, distancia al giro y distancia total.
    static func activeNavPacket(_ n: DashNav, projectionOn: Bool, decimalComma: Bool) -> [UInt8] {
        var tlvs: [TLV] = []
        let road = n.road.trimmingCharacters(in: .whitespaces)
        if !road.isEmpty { tlvs.append(TLV(0x05, 0x01, latin1(road, max: roadMax) + [0x00])) }
        if n.maneuver != maneuverOmit { tlvs.append(TLV(0x05, 0x02, [UInt8(n.maneuver & 0xFF)])) }
        if let next = n.nextManeuver { tlvs.append(TLV(0x05, 0x03, [UInt8(next & 0xFF)])) }
        tlvs.append(TLV(0x05, 0x04, u16(n.primaryDist)))
        tlvs.append(TLV(0x05, 0x06, [UInt8(n.primaryUnit & 0xFF)]))
        if n.totalDist > 0 {
            tlvs.append(TLV(0x05, 0x09, u16(n.totalDist)))
            tlvs.append(TLV(0x05, 0x46, [UInt8(n.totalUnit & 0xFF)]))
        }
        tlvs.append(TLV(0x05, 0x0A, [decimalComma ? 0xAA : 0x55]))
        if let p = n.proximity { tlvs.append(TLV(0x05, 0x0C, [UInt8(p & 0xFF)])) }
        tlvs.append(TLV(0x06, 0x05, [projectionOn ? 0x55 : 0xAA]))
        tlvs.append(TLV(0x06, 0x0D, [0xAA]))
        return K1G.build(tlvs)
    }

    /// Barra de cercanía junto al glifo (05 0C).
    static func proximityLevel(meters: Int, keep: Bool = false) -> Int {
        if meters <= 20 { return 4 }
        if meters <= 100 { return keep ? 4 : 3 - (meters - 21) / 20 }
        if meters <= 500 { return 6 }
        return 5
    }

    static func navMeters(_ value: Int, unit: Int) -> Int {
        unit == unitKmTenths ? value * 100 : value
    }

    // MARK: Llamadas

    static func callState(_ state: CallState) -> [UInt8] { K1G.build(K1G.tlv(0x05, 0x21, state.rawValue)) }
    static func callStateAfter() -> [UInt8] { K1G.build(K1G.tlv(0x05, 0x4D, 0x32)) }

    /// 05 22: nombre de quien llama, cifrado AES/CBC con la clave de sesión (el IV va delante).
    static func callNotify(_ name: String, key: [UInt8]) -> [UInt8]? {
        let plain = latin1(name, max: name.count > 20 ? 19 : 20) + [0x00]
        let iv = DashCrypto.randomBytes(16)
        guard let cipher = DashCrypto.aesCBC(encrypt: true, data: plain, key: key, iv: iv) else { return nil }
        return K1G.build(TLV(0x05, 0x22, iv + cipher))
    }

    // MARK: Texto

    static let roadMax = 19

    private static let typographic: [Character: String] = [
        "\u{2018}": "'", "\u{2019}": "'", "\u{201A}": "'", "\u{2032}": "'",
        "\u{201C}": "\"", "\u{201D}": "\"", "\u{201E}": "\"", "\u{2033}": "\"",
        "\u{2010}": "-", "\u{2011}": "-", "\u{2012}": "-", "\u{2013}": "-", "\u{2014}": "-", "\u{2212}": "-",
        "\u{2026}": "...",
    ]

    /// Texto como lo lee el tablero: ISO-8859-1, un byte por letra; lo que no cabe es "?".
    static func latin1(_ text: String, max: Int) -> [UInt8] {
        var cleaned = ""
        for ch in text.precomposedStringWithCanonicalMapping {
            if let rep = typographic[ch] { cleaned += rep } else { cleaned.append(ch) }
        }
        var out: [UInt8] = []
        for scalar in cleaned.unicodeScalars {
            if out.count >= max { break }
            if scalar.properties.generalCategory == .format { continue }
            out.append(scalar.value < 0x100 ? UInt8(scalar.value) : 0x3F)
        }
        return out
    }

    // MARK: Utilidades

    private static func u16(_ v: Int) -> [UInt8] { [UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }

    /// El paquete sin su TLV (tipo, sub, largo), con el conteo y el largo corregidos.
    static func withoutTlv(_ pkt: [UInt8], _ type: UInt8, _ sub: UInt8, _ length: Int) -> [UInt8] {
        guard let at = K1G.indexOf(pkt, [type, sub, 0x00, UInt8(length)], fromEnd: true),
              at + 4 + length <= pkt.count, pkt.count >= 4 else { return pkt }
        var out = Array(pkt[0..<at]) + Array(pkt[(at + 4 + length)...])
        let segments = ((Int(out[2]) << 8) | Int(out[3])) - 1
        out[2] = UInt8((segments >> 8) & 0xFF)
        out[3] = UInt8(segments & 0xFF)
        K1G.fixLength(&out)
        return out
    }
}
