import Foundation
import Darwin

enum DashState: Equatable {
    case idle
    case connecting
    case authenticating
    case ready
    case streaming
    case failed(String)

    var label: String {
        switch self {
        case .idle: return "Desconectado"
        case .connecting: return "Conectando…"
        case .authenticating: return "Saludando al tablero…"
        case .ready: return "Listo, iniciando video…"
        case .streaming: return "Proyectando en el Tripper"
        case .failed(let why): return "Error: \(why)"
        }
    }

    var isActive: Bool {
        switch self {
        case .connecting, .authenticating, .ready, .streaming: return true
        default: return false
        }
    }
}

/// Sesión con el Tripper Dash: sockets UDP, saludo cifrado, entrada en modo navegación,
/// latidos, tarjetas de ruta y video RTP. Portado de DashSession.kt (Cleo Baquiano / REau).
final class DashSession {
    static let dashIP = "192.168.1.1"
    static let broadcastIP = "192.168.1.255"
    static let ctrlPort: UInt16 = 2000
    static let rxPort: UInt16 = 2002
    static let rtpPort: UInt16 = 5000
    static let hostname = "Cleo iPhone"

    // Proveedores: se llaman desde la cola del tablero.
    var statusProvider: () -> PhoneStatus? = { nil }
    var weatherProvider: () -> DashWeather? = { nil }
    var callProvider: () -> CallState = { .none }
    var navProvider: () -> DashNav? = { nil }
    var titleProvider: () -> String = { "Cleo" }

    var onState: ((DashState) -> Void)?
    var onButton: ((UInt8) -> Void)?
    var onReady: (() -> Void)?

    private let ssid: String
    private let mode: SendMode
    private let decimalComma: Bool
    private let detailed: Bool

    private let work = DispatchQueue(label: "cleo.dash")
    private var tx: UDPSocket?
    private var rx: UDPSocket?
    private var rtp: UDPSocket?
    private var packetizer: RtpPacketizer?
    private var auth: DashAuth?
    private var timers: [DispatchSourceTimer] = []

    private var state: DashState = .idle
    private var seq: UInt8 = 0
    private var useDirect = false
    private var authConfirmed = false
    private var stopped = false
    private var lastSendNs: UInt64 = 0
    private var lastRxMs: Int64 = 0
    private var streamStartMs: Int64 = 0
    private var lastClock = ""
    private var lastNav: DashNav?
    private var seenKeys = Set<String>()
    private var lastCall: CallState = .none

    // Estadísticas para el registro.
    private var ctrlSent = 0
    private var ctrlFailed = 0
    private var rtpSent = 0
    private var rtpFailed = 0
    private var rxPackets = 0
    private var framesSent = 0
    private var keyframesSent = 0
    private var firstSendError: Int32 = 0

    init(ssid: String, mode: SendMode, decimalComma: Bool, detailed: Bool) {
        self.ssid = ssid
        self.mode = mode
        self.decimalComma = decimalComma
        self.detailed = detailed
        self.useDirect = mode == .direct
    }

    // MARK: Ciclo de vida

    func connect() {
        let thread = Thread { [weak self] in self?.runSession() }
        thread.name = "cleo.dash.session"
        thread.start()
    }

    func disconnect() {
        work.async {
            guard !self.stopped else { return }
            self.stopped = true
            self.cancelTimers()
            if self.tx != nil {
                dlog("tablero", "enviando secuencia de salida")
                self.sendControl(DashCommands.projectionStop())
                self.sendControl(DashCommands.projectionOff())
                self.sendControl(DashCommands.exitBack())
                for _ in 0..<4 { self.sendControl(DashCommands.exitProjectionIdle()) }
                for _ in 0..<2 { self.sendControl(DashCommands.exitSessionBoundary()) }
            }
            self.logStats(final: true)
            self.closeSockets()
            self.setState(.idle)
        }
    }

    private func runSession() {
        setStateAsync(.connecting)
        guard let iface = Interfaces.dashInterface() else {
            let seen = Interfaces.all().map { "\($0.name)=\($0.ip)" }.joined(separator: ", ")
            dlog("tablero", "no hay dirección 192.168.1.x; interfaces: \(seen)")
            fail("No estás en el Wi-Fi del Tripper. Ve a Ajustes → Wi-Fi y únete a la red RE_… (clave 12345678).")
            return
        }
        dlog("tablero", "Wi-Fi del Tripper en \(iface.name) (\(iface.ip)), índice \(iface.index)")
        if ssid.isEmpty {
            fail("Falta el nombre del Wi-Fi del Tripper (RE_…) en Ajustes de la app.")
            return
        }

        var opened = false
        work.sync {
            do {
                // El receptor primero: el tablero contesta muy rápido a la primera ráfaga.
                let rxSock = try UDPSocket(port: Self.rxPort, broadcast: false, interfaceIndex: iface.index)
                rxSock.setReceiveTimeout(1.0)
                let txSock = try UDPSocket(port: Self.ctrlPort, broadcast: true, interfaceIndex: iface.index)
                let rtpSock = try UDPSocket(port: 0, broadcast: false, interfaceIndex: iface.index)
                self.rx = rxSock
                self.tx = txSock
                self.rtp = rtpSock
                self.packetizer = RtpPacketizer { [weak self] pkt in self?.sendRtp(pkt) }
                self.auth = DashAuth(ssid: self.ssid)
                opened = true
                dlog("tablero", "sockets abiertos: TX :2000, RX :2002, RTP :\(rtpSock.localPort); envío \(self.useDirect ? "directo" : "broadcast")")
            } catch {
                dlog("tablero", "no se pudieron abrir los sockets: \(error.localizedDescription)")
            }
        }
        guard opened, let rxSock = work.sync(execute: { self.rx }) else {
            fail("No se pudieron abrir los puertos UDP (¿otra app usa el tablero?).")
            return
        }
        startReceiveThread(rxSock)

        setStateAsync(.authenticating)
        work.sync {
            self.sendBurst()
            self.startTimer(every: 1.0) { [weak self] in self?.statusTick() }
            self.startTimer(every: 10.0) { [weak self] in self?.logStats(final: false) }
        }

        let started = nowMs()
        var lastBurst = started
        var switchedForSilence = false
        while true {
            Thread.sleep(forTimeInterval: 0.1)
            let (confirmed, done, heardAnything) = work.sync { (self.authConfirmed, self.stopped, self.rxPackets > 0) }
            if done { return }
            if confirmed { break }
            let now = nowMs()
            if now - started > 30_000 {
                let why = heardAnything
                    ? "El tablero respondió pero no confirmó la clave. Revisa que el nombre del Wi-Fi (\(ssid)) esté escrito exacto."
                    : "El tablero no respondió. Prueba el modo de envío \"Directo\" en Ajustes, o apaga y prende la moto."
                fail(why)
                return
            }
            // En automático: si con broadcast no llega nada en 5 s, se prueba directo a 192.168.1.1.
            if mode == .auto && !heardAnything && !switchedForSilence && now - started > 5_000 {
                switchedForSilence = true
                work.sync {
                    if !self.useDirect {
                        self.useDirect = true
                        dlog("tablero", "sin respuesta con broadcast en 5 s: pruebo envío directo a 192.168.1.1")
                    }
                    self.sendBurst()
                }
                lastBurst = now
                continue
            }
            if now - lastBurst > 3_000 {
                lastBurst = now
                work.sync {
                    dlog("auth", "sin confirmación todavía: reenvío la ráfaga inicial")
                    self.sendBurst()
                }
            }
        }

        dlog("auth", "clave confirmada por el tablero (07 01 01) en \(nowMs() - started) ms")
        enterNavMode()
        let stillOn = work.sync { !self.stopped }
        guard stillOn else { return }
        setStateAsync(.ready)
        dlog("tablero", "modo navegación enviado — LISTO, esperando el video")
        onReady?()
    }

    /// Llamar cuando el codificador está listo: arrancan los envíos periódicos.
    func startStreaming() {
        work.async {
            guard !self.stopped, self.state == .ready else { return }
            self.streamStartMs = nowMs()
            self.lastNav = nil
            self.sendControl(DashCommands.projectionFrame())
            self.startTimer(every: 1.0) { [weak self] in self?.streamTick() }
            self.setState(.streaming)
            dlog("tablero", "→ PROYECTANDO")
        }
    }

    // MARK: Envíos

    private func sendBurst() {
        for pkt in DashCommands.initialBurst(hostname: Self.hostname, status: statusProvider()) {
            sendControl(pkt)
            pace(ms: 20)
        }
        sendControl(DashCommands.heartbeat(weather: weatherProvider(), status: statusProvider(), call: callProvider()))
    }

    private func enterNavMode() {
        work.sync {
            self.sendControl(DashCommands.navContext()); self.pace(ms: 40)
            self.sendControl(DashCommands.emptyLists()); self.pace(ms: 40)
            for _ in 0..<4 {
                self.sendControl(self.currentRouteCard(projectionOn: false))
                self.pace(ms: 100)
            }
            self.sendControl(DashCommands.projectionFrame()); self.pace(ms: 60)
            self.sendControl(DashCommands.navPlaceholder()); self.pace(ms: 10)
            self.sendControl(DashCommands.navStart()); self.pace(ms: 40)
            self.sendControl(self.currentRouteCard(projectionOn: true))
            self.sendControl(DashCommands.zoomIcons())
        }
    }

    /// Cada segundo, desde la conexión: estado del teléfono, clima, llamada y hora.
    private func statusTick() {
        guard !stopped else { return }
        sendControl(DashCommands.heartbeat(weather: weatherProvider(), status: statusProvider(), call: callProvider()))
        let clock = clockHHMM()
        if clock != lastClock {
            lastClock = clock
            sendControl(DashCommands.timeSync())
        }
        let call = callProvider()
        if call != lastCall {
            lastCall = call
            sendCallState(call)
        }
        if state == .streaming, lastRxMs > 0, nowMs() - lastRxMs > 10_000 {
            dlog("tablero", "sin paquetes del tablero hace \(Int((nowMs() - lastRxMs) / 1000)) s — se perdió el enlace")
            failOnQueue("Se perdió la conexión con el tablero.")
        }
    }

    /// Cada segundo mientras se proyecta: tarjeta de ruta, guía activa y la bandera de proyección.
    private func streamTick() {
        guard !stopped, state == .streaming else { return }
        sendControl(currentRouteCard(projectionOn: true))
        if let nav = navProvider() {
            sendControl(DashCommands.activeNavPacket(nav, projectionOn: true, decimalComma: decimalComma))
            if detailed, nav != lastNav {
                dlog("guía", "glifo 0x\(String(format: "%02X", nav.maneuver)) a \(nav.primaryDist) (u 0x\(String(format: "%02X", nav.primaryUnit))), total \(nav.totalDist), \(nav.road)")
            }
            lastNav = nav
        } else {
            lastNav = nil
        }
        sendControl(DashCommands.projectionFrame())
    }

    private func currentRouteCard(projectionOn: Bool) -> [UInt8] {
        if let n = navProvider() {
            let title = n.road.isEmpty ? titleProvider() : n.road
            return DashCommands.routeCard(
                title: title, projectionOn: projectionOn, maneuver: n.maneuver, primaryUnit: n.primaryUnit,
                totalDist: n.totalDist, totalUnit: n.totalUnit, etaHHMM: n.etaHHMM, decimalComma: decimalComma,
                remainingSeconds: n.remainingSeconds, nextManeuver: n.nextManeuver ?? DashCommands.maneuverNone,
                proximity: n.proximity)
        }
        return DashCommands.idleRouteCard(title: titleProvider(), projectionOn: projectionOn, clockHHMM: clockHHMM())
    }

    private func sendCallState(_ call: CallState) {
        sendControl(DashCommands.callState(call))
        sendControl(DashCommands.callStateAfter())
        if call == .ringing, let key = auth?.sessionKey, let pkt = DashCommands.callNotify("Llamada entrante", key: key) {
            sendControl(pkt)
        }
        dlog("llamada", "estado al tablero: \(call)")
    }

    /// Envía un paquete de control con su número de secuencia. Solo en la cola `work`.
    private func sendControl(_ pkt: [UInt8]) {
        guard let tx = tx else { return }
        let packet = K1G.patchSeq(pkt, seq)
        seq &+= 1
        pace(ms: 2)
        var err = tx.send(packet, host: useDirect ? Self.dashIP : Self.broadcastIP, port: Self.ctrlPort)
        if err != 0 && !useDirect && mode == .auto {
            useDirect = true
            dlog("tablero", "iOS rechazó el broadcast (\(String(cString: strerror(err)))): paso a envío directo a 192.168.1.1")
            err = tx.send(packet, host: Self.dashIP, port: Self.ctrlPort)
        }
        if err == 0 {
            ctrlSent += 1
        } else {
            ctrlFailed += 1
            if firstSendError != err {
                firstSendError = err
                dlog("tablero", "fallo al enviar control: \(String(cString: strerror(err))) (errno \(err))")
            }
        }
    }

    private func sendRtp(_ pkt: [UInt8]) {
        guard let rtp = rtp else { return }
        pace(ms: 2)
        let err = rtp.send(pkt, host: Self.dashIP, port: Self.rtpPort)
        if err == 0 { rtpSent += 1 } else {
            rtpFailed += 1
            if rtpFailed == 1 || rtpFailed % 200 == 0 {
                dlog("video", "fallo al enviar RTP: \(String(cString: strerror(err))) (\(rtpFailed) fallos)")
            }
        }
    }

    /// Un cuadro de video ya codificado (cada NAL con su propio paquete marcado).
    func sendVideo(nals: [[UInt8]], keyframe: Bool, timeMs: Int64) {
        work.async {
            guard !self.stopped, self.state == .streaming, let packetizer = self.packetizer else { return }
            for nal in nals { packetizer.packetize(nal, endOfAU: true, wallClockMs: timeMs) }
            self.framesSent += 1
            if keyframe { self.keyframesSent += 1 }
        }
    }

    /// Ninguna pareja de paquetes sale con menos de `ms` milisegundos entre sí.
    private func pace(ms: UInt64) {
        let now = DispatchTime.now().uptimeNanoseconds
        let gap = ms * 1_000_000
        if lastSendNs > 0, now - lastSendNs < gap {
            usleep(useconds_t((gap - (now - lastSendNs)) / 1_000))
        }
        lastSendNs = DispatchTime.now().uptimeNanoseconds
    }

    // MARK: Recepción

    private func startReceiveThread(_ sock: UDPSocket) {
        let thread = Thread { [weak self] in
            while true {
                guard let self = self else { return }
                if self.work.sync(execute: { self.stopped }) { return }
                guard let packet = sock.receive() else { continue }
                self.work.async { self.handle(packet.bytes, from: packet.from) }
            }
        }
        thread.name = "cleo.dash.rx"
        thread.start()
    }

    private func handle(_ bytes: [UInt8], from: String) {
        guard !stopped else { return }
        lastRxMs = nowMs()
        rxPackets += 1
        if rxPackets == 1 { dlog("tablero", "primer paquete del tablero desde \(from) (\(bytes.count) bytes)") }
        for tlv in K1G.parse(bytes) {
            if !seenKeys.contains(tlv.key) {
                seenKeys.insert(tlv.key)
                let shown = tlv.type == 0x07 || tlv.type == 0x0F ? "(\(tlv.value.count) bytes)" : Array(tlv.value.prefix(24)).hex
                dlog("rx", "nuevo campo \(tlv.key): \(shown)")
            }
            switch (tlv.type, tlv.sub) {
            case (0x07, _):
                if authConfirmed && tlv.sub == 0x01 && tlv.value.first != 0x01 { continue }
                switch auth?.ingest(tlv) ?? .nothing {
                case .sendKey(let pkt):
                    dlog("auth", "llegó la clave pública RSA → envío la clave de sesión")
                    sendControl(pkt)
                case .confirmed:
                    authConfirmed = true
                case .rejected:
                    dlog("auth", "el tablero RECHAZÓ la clave (¿nombre del Wi-Fi mal escrito?); reintento")
                    auth?.reset()
                    sendControl(DashCommands.authRequest())
                case .nothing:
                    break
                }
            case (0x09, 0x06):
                if tlv.value.first == 0x55 { sendControl(DashCommands.frameDecodedIdr()) }
            case (0x09, 0x04):
                if tlv.value.first == 0x55 { sendControl(DashCommands.frameDecodedP()) }
            case (0x09, 0x00):
                guard let code = tlv.value.last else { continue }
                sendControl(DashCommands.buttonAck(code))
                if code == 0x13 || code == 0x14 { sendControl(DashCommands.zoomIcons()) }
                dlog("joystick", "botón 0x\(String(format: "%02X", code))")
                let handler = onButton
                DispatchQueue.main.async { handler?(code) }
            case (0x0F, _):
                if detailed, let key = auth?.sessionKey, tlv.sub != 0x04,
                   let plain = DashCrypto.decryptTelemetry(tlv.value, key: key) {
                    dlog("telemetría", "\(tlv.key) = \(plain.hex)")
                }
            default:
                if detailed, tlv.type == 0x0C {
                    dlog("telemetría", "\(tlv.key) = \(tlv.value.hex)")
                }
            }
        }
    }

    // MARK: Utilidades

    private func startTimer(every seconds: Double, _ block: @escaping () -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: work)
        timer.schedule(deadline: .now() + seconds, repeating: seconds)
        timer.setEventHandler(handler: block)
        timer.resume()
        timers.append(timer)
    }

    private func cancelTimers() {
        timers.forEach { $0.cancel() }
        timers.removeAll()
    }

    private func closeSockets() {
        tx?.close(); rx?.close(); rtp?.close()
        tx = nil; rx = nil; rtp = nil
        packetizer = nil
    }

    private func logStats(final: Bool) {
        guard tx != nil else { return }
        let secs = streamStartMs > 0 ? max(1, (nowMs() - streamStartMs) / 1000) : 0
        dlog("estadística", "\(final ? "final" : "cada 10 s"): control \(ctrlSent) ok/\(ctrlFailed) fallos · RTP \(rtpSent) ok/\(rtpFailed) fallos · cuadros \(framesSent) (\(keyframesSent) clave) · recibidos \(rxPackets)" + (secs > 0 ? " · \(framesSent / Int(secs)) fps" : ""))
    }

    private func setState(_ s: DashState) {
        state = s
        let cb = onState
        DispatchQueue.main.async { cb?(s) }
    }

    private func setStateAsync(_ s: DashState) {
        work.async { if !self.stopped { self.setState(s) } }
    }

    private func fail(_ why: String) {
        work.async { self.failOnQueue(why) }
    }

    private func failOnQueue(_ why: String) {
        guard !stopped else { return }
        dlog("tablero", "FALLO: \(why)")
        stopped = true
        cancelTimers()
        logStats(final: true)
        closeSockets()
        setState(.failed(why))
    }

    private func clockHHMM() -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return String(format: "%02d%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

func nowMs() -> Int64 {
    Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000)
}
