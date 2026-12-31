import Foundation
import Darwin

struct SocketError: LocalizedError {
    let call: String
    let code: Int32
    var errorDescription: String? { "\(call): \(String(cString: strerror(code))) (errno \(code))" }
}

/// Socket UDP BSD, atado a la interfaz Wi-Fi del tablero (IP_BOUND_IF) para que los paquetes
/// salgan por el Wi-Fi del Tripper aunque internet vaya por datos móviles.
final class UDPSocket {
    let fd: Int32
    private var closed = false
    private let closeLock = NSLock()

    init(port: UInt16, broadcast: Bool, interfaceIndex: UInt32?) throws {
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw SocketError(call: "socket", code: errno) }
        var yes: Int32 = 1
        let intSize = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, intSize)
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, intSize)
        if broadcast { setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, intSize) }
        if var index = interfaceIndex, index != 0 {
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size))
        }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = in_addr_t(0)
        let result = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            let code = errno
            close()
            throw SocketError(call: "bind :\(port)", code: code)
        }
    }

    var localPort: UInt16 {
        var addr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        return UInt16(bigEndian: addr.sin_port)
    }

    func setReceiveTimeout(_ seconds: Double) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - Double(Int(seconds))) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Devuelve 0 si salió, o el errno.
    func send(_ bytes: [UInt8], host: String, port: UInt16) -> Int32 {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return EINVAL }
        let count = bytes.count
        let sent = bytes.withUnsafeBytes { buf -> Int in
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buf.baseAddress, count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return sent < 0 ? errno : 0
    }

    /// Espera un paquete (o el tiempo de espera). nil si no llegó nada.
    func receive() -> (bytes: [UInt8], from: String)? {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let capacity = buffer.count
        var from = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let n = buffer.withUnsafeMutableBytes { buf -> Int in
            withUnsafeMutablePointer(to: &from) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, buf.baseAddress, capacity, 0, $0, &len)
                }
            }
        }
        guard n > 0 else { return nil }
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var inAddr = from.sin_addr
        inet_ntop(AF_INET, &inAddr, &text, socklen_t(INET_ADDRSTRLEN))
        return (Array(buffer[0..<n]), String(cString: text))
    }

    func close() {
        closeLock.lock(); defer { closeLock.unlock() }
        guard !closed else { return }
        closed = true
        Darwin.shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
    }

    deinit { close() }
}

struct LocalInterface {
    let name: String
    let index: UInt32
    let ip: String
}

enum Interfaces {
    /// La interfaz con dirección 192.168.1.x (la red del Tripper). Si no hay, nil.
    static func dashInterface() -> LocalInterface? {
        all().first { $0.ip.hasPrefix("192.168.1.") && $0.name.hasPrefix("en") }
            ?? all().first { $0.ip.hasPrefix("192.168.1.") }
    }

    static func all() -> [LocalInterface] {
        var result: [LocalInterface] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return result }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let item = cursor {
            let entry = item.pointee
            if let sa = entry.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET) {
                let name = String(cString: entry.ifa_name)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let hostLength = socklen_t(host.count)
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, hostLength, nil, 0, NI_NUMERICHOST) == 0 {
                    result.append(LocalInterface(name: name, index: if_nametoindex(entry.ifa_name), ip: String(cString: host)))
                }
            }
            cursor = entry.ifa_next
        }
        return result
    }
}
