import Foundation

/// El menú de Cleo en el tablero, con el joystick: abajo lo abre, los lados eligen, el centro confirma y se cierra solo.
/// El tablero manda códigos distintos en su modo de mapa y en su modo de música, y con la tarjeta de Cleo arriba suele
/// estar en el de música: por eso valen los dos.
struct DashMenu {
    enum Entry: Equatable {
        case own(String)
        case fuel, stop, ring
        case pause, play, next, previous

        var title: String {
            switch self {
            case .own(let name): return name
            case .fuel: return "Gasolina"
            case .stop: return "Quitar la ruta"
            case .ring: return "Anillo del clima"
            case .pause: return "Pausar la música"
            case .play: return "Poner la música"
            case .next: return "Canción siguiente"
            case .previous: return "Canción anterior"
            }
        }
    }

    enum Button: Equatable {
        case left, right, down, centre, back

        init?(code: UInt8) {
            switch code {
            case 0x14, 0x0A: self = .left
            case 0x13, 0x09: self = .right
            case 0x15, 0x07: self = .down
            case 0x18, 0x05: self = .centre
            case 0x12: self = .back
            default: return nil
            }
        }
    }

    enum Step: Equatable {
        case none, zoomIn, zoomOut, changed
        case chosen(Entry)
    }

    /// En el modo de música del tablero (el centro lo cambia), los lados y el centro van derecho a la canción, sin menú.
    static func music(_ code: UInt8) -> Entry? {
        switch code {
        case 0x09: return .next
        case 0x0A: return .previous
        case 0x05: return .play
        default: return nil
        }
    }

    static let seconds = 8.0
    private(set) var entries: [Entry] = []
    private(set) var marked = 0
    private var until = Date.distantPast

    func open(_ now: Date) -> Bool { !entries.isEmpty && now < until }

    /// El renglón marcado, mientras el menú está abierto.
    func card(_ now: Date) -> MenuCard? {
        open(now) ? MenuCard(title: entries[marked].title, at: marked, of: entries.count) : nil
    }

    mutating func press(_ button: Button, _ now: Date, offer: () -> [Entry]) -> Step {
        guard open(now) else {
            entries = []
            switch button {
            case .left: return .zoomOut
            case .right: return .zoomIn
            case .down:
                entries = offer()
                marked = 0
                until = now.addingTimeInterval(Self.seconds)
                return .changed
            case .centre, .back: return .none
            }
        }
        until = now.addingTimeInterval(Self.seconds)
        switch button {
        case .left: marked = (marked + entries.count - 1) % entries.count
        case .right: marked = (marked + 1) % entries.count
        case .down, .back: entries = []
        case .centre:
            let entry = entries[marked]
            entries = []
            return .chosen(entry)
        }
        return .changed
    }
}

/// Lo que se dibuja del menú: un renglón a la vez, para leerlo de una mirada.
struct MenuCard: Equatable {
    let title: String
    let at: Int, of: Int
}
