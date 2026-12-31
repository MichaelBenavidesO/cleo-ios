import Foundation
import Security
import CommonCrypto

/// Criptografía del saludo con el tablero: RSA-1024 (PKCS#1 v1.5) y AES-256-CBC.
enum DashCrypto {
    static func randomBytes(_ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status != errSecSuccess {
            for i in 0..<count { bytes[i] = UInt8.random(in: 0...255) }
        }
        return bytes
    }

    /// Cifra con la clave pública (módulo y exponente tal como llegan del tablero).
    static func rsaEncrypt(modulus: [UInt8], exponent: [UInt8], plain: [UInt8]) -> [UInt8]? {
        let m = stripLeadingZeros(modulus)
        let e = stripLeadingZeros(exponent)
        guard m.count >= 64, !e.isEmpty else { return nil }
        let der = derSequence(derInteger(m) + derInteger(e))
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: m.count * 8,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(Data(der) as CFData, attributes as CFDictionary, &error) else {
            dlog("auth", "no se pudo leer la clave pública: \(error?.takeRetainedValue().localizedDescription ?? "?")")
            return nil
        }
        guard let cipher = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, Data(plain) as CFData, &error) as Data? else {
            dlog("auth", "falló el cifrado RSA: \(error?.takeRetainedValue().localizedDescription ?? "?")")
            return nil
        }
        return [UInt8](cipher)
    }

    static func aesCBC(encrypt: Bool, data: [UInt8], key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        guard key.count == kCCKeySizeAES256, iv.count == kCCBlockSizeAES128 else { return nil }
        var out = [UInt8](repeating: 0, count: data.count + kCCBlockSizeAES128)
        let outCapacity = out.count
        var moved = 0
        let status = CCCrypt(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            key, key.count,
            iv,
            data, data.count,
            &out, outCapacity,
            &moved)
        guard status == CCCryptorStatus(kCCSuccess) else { return nil }
        return Array(out[0..<moved])
    }

    /// Telemetría 0F: los primeros 16 bytes son el IV.
    static func decryptTelemetry(_ value: [UInt8], key: [UInt8]) -> [UInt8]? {
        guard value.count > 16, (value.count - 16) % 16 == 0 else { return nil }
        return aesCBC(encrypt: false, data: Array(value[16...]), key: key, iv: Array(value[0..<16]))
    }

    // MARK: DER (RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER })

    private static func stripLeadingZeros(_ bytes: [UInt8]) -> [UInt8] {
        var i = 0
        while i < bytes.count - 1 && bytes[i] == 0 { i += 1 }
        return Array(bytes[i...])
    }

    private static func derLength(_ n: Int) -> [UInt8] {
        if n < 0x80 { return [UInt8(n)] }
        var len = n
        var bytes: [UInt8] = []
        while len > 0 {
            bytes.insert(UInt8(len & 0xFF), at: 0)
            len >>= 8
        }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    private static func derInteger(_ value: [UInt8]) -> [UInt8] {
        var v = value
        if let first = v.first, first & 0x80 != 0 { v.insert(0x00, at: 0) }
        return [0x02] + derLength(v.count) + v
    }

    private static func derSequence(_ content: [UInt8]) -> [UInt8] {
        [0x30] + derLength(content.count) + content
    }
}

/// Máquina de estados del saludo RSA + AES (DashAuth.kt).
final class DashAuth {
    enum Event {
        case sendKey([UInt8])
        case confirmed
        case rejected
        case nothing
    }

    private let ssid: String
    private var modulus: [UInt8]?
    private var exponent: [UInt8]?
    private var keySent = false
    private(set) var sessionKey: [UInt8]?

    var keySeen: Bool { keySent || modulus != nil || exponent != nil }

    init(ssid: String) { self.ssid = ssid }

    func ingest(_ tlv: TLV) -> Event {
        guard tlv.type == 0x07 else { return .nothing }
        switch tlv.sub {
        case 0x00:
            if modulus == nil { modulus = tlv.value }
            return offerKey()
        case 0x03:
            if exponent == nil { exponent = tlv.value }
            return offerKey()
        case 0x01:
            return tlv.value.first == 0x01 ? .confirmed : .rejected
        default:
            return .nothing
        }
    }

    func reset() {
        modulus = nil
        exponent = nil
        keySent = false
        sessionKey = nil
    }

    private func offerKey() -> Event {
        guard !keySent, let m = modulus, let e = exponent else { return .nothing }
        let aes = DashCrypto.randomBytes(32)
        let payload = Array(ssid.utf8) + aes
        guard let cipher = DashCrypto.rsaEncrypt(modulus: m, exponent: e, plain: payload), cipher.count == 128 else {
            dlog("auth", "clave pública inválida (\(m.count) bytes); se espera otra")
            modulus = nil
            exponent = nil
            return .nothing
        }
        keySent = true
        sessionKey = aes
        return .sendKey(DashCommands.authSendKey(cipher))
    }
}
