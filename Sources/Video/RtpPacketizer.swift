import Foundation

/// Empaquetador RTP H.264 (RFC 6184) como lo quiere el tablero:
/// sin STAP-A, FU-A para NAL grandes, marca en el último paquete, reloj de 90 kHz, carga máxima 1380 bytes.
final class RtpPacketizer {
    private static let maxPayload = 1380
    private static let payloadType: UInt8 = 96

    private let onPacket: ([UInt8]) -> Void
    private var seq = UInt16.random(in: 0...UInt16.max)
    private let ssrc = UInt32.random(in: 0...UInt32.max)
    private let tsBase = UInt32.random(in: 0...UInt32.max)

    init(onPacket: @escaping ([UInt8]) -> Void) {
        self.onPacket = onPacket
    }

    /// `nal`: bytes del NAL sin código de inicio.
    func packetize(_ nal: [UInt8], endOfAU: Bool, wallClockMs: Int64) {
        guard !nal.isEmpty else { return }
        let ts = tsBase &+ UInt32(truncatingIfNeeded: wallClockMs &* 90)
        if nal.count <= Self.maxPayload {
            emit(nal, marker: endOfAU, ts: ts)
        } else {
            fragment(nal, endOfAU: endOfAU, ts: ts)
        }
    }

    private func fragment(_ nal: [UInt8], endOfAU: Bool, ts: UInt32) {
        let nalType = nal[0] & 0x1F
        let indicator = (nal[0] & 0xE0) | 28
        var offset = 1
        var first = true
        while offset < nal.count {
            let remaining = nal.count - offset
            let chunk = min(Self.maxPayload - 2, remaining)
            let last = chunk >= remaining
            let header: UInt8 = (first ? 0x80 : 0) | (last ? 0x40 : 0) | nalType
            var payload: [UInt8] = [indicator, header]
            payload += nal[offset..<(offset + chunk)]
            emit(payload, marker: last && endOfAU, ts: ts)
            offset += chunk
            first = false
        }
    }

    private func emit(_ payload: [UInt8], marker: Bool, ts: UInt32) {
        var pkt = [UInt8](repeating: 0, count: 12)
        pkt.reserveCapacity(12 + payload.count)
        pkt[0] = 0x80
        pkt[1] = (marker ? 0x80 : 0x00) | (Self.payloadType & 0x7F)
        pkt[2] = UInt8(seq >> 8)
        pkt[3] = UInt8(seq & 0xFF)
        pkt[4] = UInt8((ts >> 24) & 0xFF)
        pkt[5] = UInt8((ts >> 16) & 0xFF)
        pkt[6] = UInt8((ts >> 8) & 0xFF)
        pkt[7] = UInt8(ts & 0xFF)
        pkt[8] = UInt8((ssrc >> 24) & 0xFF)
        pkt[9] = UInt8((ssrc >> 16) & 0xFF)
        pkt[10] = UInt8((ssrc >> 8) & 0xFF)
        pkt[11] = UInt8(ssrc & 0xFF)
        pkt += payload
        seq &+= 1
        onPacket(pkt)
    }
}
