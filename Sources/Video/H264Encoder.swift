import Foundation
import VideoToolbox
import CoreVideo
import CoreMedia
import CoreGraphics

/// Codificador H.264 Baseline para el tablero (528×304, pocos cuadros por segundo).
/// Reglas del tablero (NalProcessor.kt):
///  - SPS/PPS no se mandan sueltos: van pegados delante de cada IDR (con códigos de inicio).
///  - El SPS debe empezar 67 42 00 29 (Baseline, nivel 4.1) o el tablero no sale de "cargando".
///  - SEI y AUD se descartan.
final class H264Encoder {
    static let width = 528
    static let height = 304

    /// (NALs del cuadro, ¿es clave?, milisegundos)
    var onFrame: (([[UInt8]], Bool, Int64) -> Void)?

    /// Cuadros que de verdad salieron del codificador, y el último error (0 si no hubo).
    let made = Locked<Int>(0)
    let trouble = Locked<OSStatus>(0)

    private let fps: Int
    private let bitrate: Int
    private var session: VTCompressionSession?
    /// Solo en `queue`: iOS puede quitarle el codificador a la app al apagar la pantalla; entonces se hace otro.
    private var stopped = false
    private var broken = 0
    private var needsKey = false
    private var rebuiltAt = Date.distantPast
    private var pool: CVPixelBufferPool?
    private var sps: [UInt8]?
    private var pps: [UInt8]?
    private let queue = DispatchQueue(label: "cleo.encoder")
    private var encodedFrames = 0
    private var droppedFrames = 0
    private var inFlight = 0
    private let inFlightLock = NSLock()

    private static func make(fps: Int, bitrate: Int, software: Bool) throws -> VTCompressionSession {
        var specification: CFDictionary?
        if software, #available(iOS 17.4, *) {
            specification = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false] as CFDictionary
        }
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(Self.width), height: Int32(Self.height),
            codecType: kCMVideoCodecType_H264, encoderSpecification: specification,
            imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        guard status == noErr, let s = created else {
            throw NSError(domain: "H264Encoder", code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "no se pudo crear el codificador (\(status))"])
        }
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Baseline_AutoLevel)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrate))
        let bytesPerSecond = Double(bitrate) / 8.0 * 1.5
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits,
                             value: [NSNumber(value: bytesPerSecond), NSNumber(value: 1.0)] as CFArray)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: max(1, fps)))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 1.0))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTCompressionSessionPrepareToEncodeFrames(s)
        return s
    }

    init(fps: Int, bitrate: Int) throws {
        self.fps = fps
        self.bitrate = bitrate
        session = try Self.make(fps: fps, bitrate: bitrate, software: false)

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.width,
            kCVPixelBufferHeightKey as String: Self.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        var createdPool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &createdPool)
        pool = createdPool
        dlog("video", "codificador listo: \(Self.width)x\(Self.height), \(fps) fps, \(bitrate / 1000) kbps, Baseline")
    }

    func stop() {
        queue.sync {
            if let s = session {
                VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
                VTCompressionSessionInvalidate(s)
            }
            session = nil
            stopped = true
        }
    }

    /// El codificador falló: se hace otro, máximo uno por segundo. Si el de hardware falla tres veces, se prueba el de software.
    private func failed(_ status: OSStatus) {
        trouble.set(status)
        guard !stopped, Date().timeIntervalSince(rebuiltAt) >= 1 else { return }
        rebuiltAt = Date()
        broken += 1
        let software = broken > 3 && broken % 2 == 0
        if broken <= 6 || broken % 30 == 0 { dlog("video", "el codificador falló (\(status)): hago otro\(software ? " por software" : ""), intento \(broken)") }
        if let old = session { VTCompressionSessionInvalidate(old) }
        session = try? Self.make(fps: fps, bitrate: bitrate, software: software)
        needsKey = true
    }

    /// Dibuja la imagen en un búfer 528×304 y la codifica.
    func encode(image: CGImage, timeMs: Int64, forceKeyframe: Bool) {
        inFlightLock.lock()
        if inFlight > 2 {
            inFlightLock.unlock()
            droppedFrames += 1
            return
        }
        inFlight += 1
        inFlightLock.unlock()

        queue.async {
            defer {
                self.inFlightLock.lock(); self.inFlight -= 1; self.inFlightLock.unlock()
            }
            guard !self.stopped, let pool = self.pool else { return }
            guard let session = self.session else {
                self.failed(kVTInvalidSessionErr)
                return
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let pb = buffer else { return }
            CVPixelBufferLockBaseAddress(pb, [])
            if let base = CVPixelBufferGetBaseAddress(pb),
               let ctx = CGContext(data: base, width: Self.width, height: Self.height, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
                ctx.interpolationQuality = .medium
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
            }
            CVPixelBufferUnlockBaseAddress(pb, [])

            let pts = CMTime(value: timeMs, timescale: 1000)
            let key = forceKeyframe || self.needsKey
            self.needsKey = false
            let props: CFDictionary? = key
                ? [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary
                : nil
            let status = VTCompressionSessionEncodeFrame(
                session, imageBuffer: pb, presentationTimeStamp: pts, duration: .invalid,
                frameProperties: props, infoFlagsOut: nil
            ) { [weak self] status, _, sample in
                guard let self = self else { return }
                if status != noErr {
                    self.queue.async { self.failed(status) }
                    return
                }
                guard let sample = sample else { return }
                self.handle(sample, timeMs: timeMs)
            }
            if status != noErr {
                self.failed(status)
            }
        }
    }

    private func handle(_ sample: CMSampleBuffer, timeMs: Int64) {
        var keyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first {
            keyframe = !((first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
        }

        if keyframe, let format = CMSampleBufferGetFormatDescription(sample) {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
            for i in 0..<count {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: i, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                guard let p = pointer, size > 0 else { continue }
                remember(Array(UnsafeBufferPointer(start: p, count: size)))
            }
        }

        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        let length = CMBlockBufferGetDataLength(block)
        var data = [UInt8](repeating: 0, count: length)
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &data)

        // AVCC: cada NAL con un largo de 4 bytes delante.
        var nals: [[UInt8]] = []
        var i = 0
        while i + 4 <= data.count {
            let n = (Int(data[i]) << 24) | (Int(data[i + 1]) << 16) | (Int(data[i + 2]) << 8) | Int(data[i + 3])
            i += 4
            guard n > 0, i + n <= data.count else { break }
            let nal = Array(data[i..<(i + n)])
            i += n
            switch nal[0] & 0x1F {
            case 7: remember(nal)
            case 8: remember(nal)
            case 6, 9: continue
            case 5:
                guard let s = sps, let p = pps else {
                    dlog("video", "IDR sin SPS/PPS: se retiene")
                    continue
                }
                nals.append(s + [0, 0, 0, 1] + p + [0, 0, 0, 1] + nal)
            default:
                nals.append(nal)
            }
        }
        guard !nals.isEmpty else { return }
        encodedFrames += 1
        made.update { $0 += 1 }
        if encodedFrames == 1, let s = sps {
            dlog("video", "primer cuadro: SPS \(s.hex) · \(data.count) bytes")
        }
        onFrame?(nals, keyframe, timeMs)
    }

    private func remember(_ nal: [UInt8]) {
        guard let first = nal.first else { return }
        if first & 0x1F == 7 {
            sps = Self.spsForDash(nal)
        } else if first & 0x1F == 8 {
            pps = nal
        }
    }

    /// El tablero solo acepta SPS 67 42 00 29…: se ajustan las banderas de restricción y el nivel.
    static func spsForDash(_ sps: [UInt8]) -> [UInt8] {
        guard sps.count >= 4, sps[0] & 0x1F == 7, sps[1] == 0x42, sps[3] <= 0x29 else { return sps }
        var out = sps
        out[2] = 0x00
        out[3] = 0x29
        return out
    }
}
