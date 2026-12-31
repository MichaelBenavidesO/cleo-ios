import Foundation
import Network

enum NetError: LocalizedError {
    case badURL
    case timeout
    case http(Int)
    case malformed
    case connection(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "dirección inválida"
        case .timeout: return "se agotó el tiempo de espera"
        case .http(let code): return "el servidor respondió \(code)"
        case .malformed: return "respuesta ilegible"
        case .connection(let why): return why
        }
    }
}

/// Peticiones a internet. El Wi-Fi del Tripper no tiene internet: si la vía normal falla,
/// se intenta forzando los datos móviles (NWConnection con interfaz celular).
enum Net {
    /// Hasta cuándo ir directo por datos móviles: la vía normal acaba de fallar y la celular sirvió.
    private static let cellularUntil = Locked(Date.distantPast)

    static func fetch(_ request: URLRequest, timeout: TimeInterval = 10, quiet: Bool = false) async throws -> Data {
        if Date() < cellularUntil.get() {
            do {
                return try await CellularHTTP.send(request, timeout: timeout + 5)
            } catch NetError.http(let code) {
                throw NetError.http(code)
            } catch {
                cellularUntil.set(.distantPast)
            }
        }
        do {
            return try await viaURLSession(request, timeout: timeout)
        } catch NetError.http(let code) {
            // El servidor contestó: por otra vía diría lo mismo.
            throw NetError.http(code)
        } catch {
            if Task.isCancelled { throw error }
            let data = try await CellularHTTP.send(request, timeout: timeout + 5)
            if Date() > cellularUntil.get() { dlog("red", "falló la vía normal (\(error.localizedDescription)); sigo por datos móviles") }
            cellularUntil.set(Date().addingTimeInterval(120))
            return data
        }
    }

    private static func viaURLSession(_ request: URLRequest, timeout: TimeInterval) async throws -> Data {
        var req = request
        req.timeoutInterval = timeout
        req.setValue("CleoBaquiano-iOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NetError.http(http.statusCode)
        }
        return data
    }
}

/// HTTP/1.0 mínimo sobre TLS por la interfaz celular.
enum CellularHTTP {
    static func send(_ request: URLRequest, timeout: TimeInterval) async throws -> Data {
        guard let url = request.url, let host = url.host else { throw NetError.badURL }
        let port = UInt16(url.port ?? 443)
        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query { path += "?" + query }

        var head = "\(request.httpMethod ?? "GET") \(path) HTTP/1.0\r\n"
        head += "Host: \(host)\r\n"
        head += "User-Agent: CleoBaquiano-iOS\r\n"
        head += "Accept: application/json\r\n"
        head += "Connection: close\r\n"
        for (key, value) in request.allHTTPHeaderFields ?? [:] {
            let k = key.lowercased()
            if k == "host" || k == "user-agent" || k == "connection" || k == "content-length" { continue }
            head += "\(key): \(value)\r\n"
        }
        if let body = request.httpBody { head += "Content-Length: \(body.count)\r\n" }
        head += "\r\n"
        var payload = Data(head.utf8)
        if let body = request.httpBody { payload.append(body) }

        let exchange = HTTPExchange(host: host, port: port, payload: payload, timeout: timeout)
        let raw = try await exchange.run()
        return try parse(raw)
    }

    static func parse(_ raw: Data) throws -> Data {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = raw.range(of: separator) else { throw NetError.malformed }
        let headText = String(decoding: raw[raw.startIndex..<range.lowerBound], as: UTF8.self)
        var body = Data(raw[range.upperBound...])
        let lines = headText.components(separatedBy: "\r\n")
        let status = lines.first?.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
        guard (200..<300).contains(status) else { throw NetError.http(status) }
        let chunked = lines.contains { $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked") }
        if chunked { body = try dechunk(body) }
        return body
    }

    private static func dechunk(_ data: Data) throws -> Data {
        var out = Data()
        var index = data.startIndex
        let crlf = Data("\r\n".utf8)
        while index < data.endIndex {
            guard let lineEnd = data.range(of: crlf, in: index..<data.endIndex) else { throw NetError.malformed }
            let sizeText = String(decoding: data[index..<lineEnd.lowerBound], as: UTF8.self)
                .split(separator: ";").first.map(String.init) ?? "0"
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else { throw NetError.malformed }
            if size == 0 { break }
            let start = lineEnd.upperBound
            let end = data.index(start, offsetBy: size, limitedBy: data.endIndex) ?? data.endIndex
            out.append(data[start..<end])
            index = data.index(end, offsetBy: 2, limitedBy: data.endIndex) ?? data.endIndex
        }
        return out
    }
}

private final class HTTPExchange {
    private let connection: NWConnection
    private let payload: Data
    private let timeout: TimeInterval
    private var received = Data()
    private var continuation: CheckedContinuation<Data, Error>?
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "cleo.http")

    init(host: String, port: UInt16, payload: Data, timeout: TimeInterval) {
        let params = NWParameters(tls: NWProtocolTLS.Options(), tcp: NWProtocolTCP.Options())
        params.requiredInterfaceType = .cellular
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 443, using: params)
        self.payload = payload
        self.timeout = timeout
    }

    func run() async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            lock.lock(); continuation = cont; lock.unlock()
            connection.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    self.connection.send(content: self.payload, completion: .contentProcessed { error in
                        if let error = error { self.finish(.failure(error)) }
                    })
                    self.receive()
                case .failed(let error):
                    self.finish(.failure(error))
                case .waiting(let error):
                    self.finish(.failure(NetError.connection("sin datos móviles: \(error.localizedDescription)")))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finish(.failure(NetError.timeout))
            }
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let data = data { self.received.append(data) }
            if isComplete {
                self.finish(.success(self.received))
            } else if let error = error {
                if self.received.isEmpty { self.finish(.failure(error)) } else { self.finish(.success(self.received)) }
            } else {
                self.receive()
            }
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        guard let cont = cont else { return }
        connection.cancel()
        cont.resume(with: result)
    }
}
