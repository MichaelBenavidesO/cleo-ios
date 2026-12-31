import Foundation
import Combine

/// Registro de la app: lo que pasa con el Tripper, el video y la navegación.
/// Se ve en la pantalla "Registro" y se puede copiar para enviarlo.
final class AppLog: ObservableObject {
    static let shared = AppLog()

    @Published private(set) var lines: [String] = []

    private let queue = DispatchQueue(label: "cleo.log")
    private var buffer: [String] = []
    private var publishPending = false
    private let maxLines = 3000
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    func log(_ tag: String, _ message: String) {
        let now = Date()
        queue.async {
            let line = "\(self.formatter.string(from: now)) [\(tag)] \(message)"
            self.buffer.append(line)
            if self.buffer.count > self.maxLines {
                self.buffer.removeFirst(self.buffer.count - self.maxLines)
            }
            if !self.publishPending {
                self.publishPending = true
                self.queue.asyncAfter(deadline: .now() + 0.25) {
                    self.publishPending = false
                    let snapshot = self.buffer
                    DispatchQueue.main.async { self.lines = snapshot }
                }
            }
        }
        #if targetEnvironment(simulator)
        // Para las pruebas de Herramientas/pantallas.sh, que lo leen desde afuera.
        queue.async {
            let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("registro.txt")
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            try? (old + "\(self.formatter.string(from: now)) [\(tag)] \(message)\n").write(to: file, atomically: true, encoding: .utf8)
        }
        #elseif DEBUG
        print("[\(tag)] \(message)")
        #endif
    }

    func clear() {
        queue.async {
            self.buffer.removeAll()
            DispatchQueue.main.async { self.lines = [] }
        }
    }

    var text: String { lines.joined(separator: "\n") }
}

func dlog(_ tag: String, _ message: String) {
    AppLog.shared.log(tag, message)
}

/// Un valor protegido por un candado, para leerlo desde los hilos del tablero.
final class Locked<T> {
    private var value: T
    private let lock = NSLock()

    init(_ value: T) { self.value = value }

    func get() -> T {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set(_ newValue: T) {
        lock.lock(); value = newValue; lock.unlock()
    }

    func update(_ change: (inout T) -> Void) {
        lock.lock(); change(&value); lock.unlock()
    }
}

extension Array where Element == UInt8 {
    var hex: String { map { String(format: "%02X", $0) }.joined() }
}
