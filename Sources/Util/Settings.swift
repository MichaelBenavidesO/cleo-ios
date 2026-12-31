import Foundation
import Combine

/// Cómo se mandan los comandos al tablero.
enum SendMode: String, CaseIterable, Identifiable {
    /// Primero broadcast (como Android); si iOS lo bloquea o el tablero no contesta, directo a 192.168.1.1.
    case auto
    /// Siempre a 192.168.1.255 (lo que hace la app de Android).
    case broadcast
    /// Siempre a 192.168.1.1.
    case direct

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Automático"
        case .broadcast: return "Broadcast (192.168.1.255)"
        case .direct: return "Directo (192.168.1.1)"
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    /// Nombre exacto del Wi-Fi del Tripper (RE_…). El tablero lo comprueba dentro del cifrado.
    @Published var ssid: String { didSet { d.set(ssid, forKey: "ssid") } }
    @Published var sendMode: SendMode { didSet { d.set(sendMode.rawValue, forKey: "sendMode") } }
    /// Cuadros por segundo del video al tablero (4 o 6 funcionan en Android).
    @Published var fps: Int { didSet { d.set(fps, forKey: "fps") } }
    @Published var bitrateKbps: Int { didSet { d.set(bitrateKbps, forKey: "bitrateKbps") } }
    @Published var decimalComma: Bool { didSet { d.set(decimalComma, forKey: "decimalComma") } }
    @Published var avoidHighways: Bool { didSet { d.set(avoidHighways, forKey: "avoidHighways") } }
    @Published var excludeUnpaved: Bool { didSet { d.set(excludeUnpaved, forKey: "excludeUnpaved") } }
    @Published var showWeather: Bool { didSet { d.set(showWeather, forKey: "showWeather") } }
    /// La tarjeta de Cleo con el giro, arriba del mapa, en vez de la burbuja del tablero.
    @Published var cardOnTop: Bool { didSet { d.set(cardOnTop, forKey: "cardOnTop") } }
    /// El anillo del clima y la batería, cuando no hay guía.
    @Published var showRing: Bool { didSet { d.set(showRing, forKey: "showRing") } }
    /// Las cámaras de velocidad: en el mapa y con aviso 500 m antes.
    @Published var showCameras: Bool { didSet { d.set(showCameras, forKey: "showCameras") } }
    /// La voz de los giros y las cámaras, solo con un casco o intercomunicador conectado.
    @Published var helmetVoice: Bool { didSet { d.set(helmetVoice, forKey: "helmetVoice") } }
    /// La música de Apple Music en el menú del joystick.
    @Published var appleMusic: Bool { didSet { d.set(appleMusic, forKey: "appleMusic") } }
    /// Este iPhone ya mostró que manda el mapa con la pantalla apagada: entonces se deja apagar sola.
    @Published var darkWorks: Bool { didSet { d.set(darkWorks, forKey: "darkWorks") } }
    @Published var appTheme: AppTheme { didSet { d.set(appTheme.rawValue, forKey: "appTheme") } }
    @Published var detailedLog: Bool { didSet { d.set(detailedLog, forKey: "detailedLog") } }
    /// Tema del mapa propio: Automático (según el sol), Día o Noche.
    @Published var mapTheme: MapTheme { didSet { d.set(mapTheme.rawValue, forKey: "mapTheme") } }

    private init() {
        ssid = d.string(forKey: "ssid") ?? ""
        sendMode = SendMode(rawValue: d.string(forKey: "sendMode") ?? "") ?? .auto
        let storedFps = d.integer(forKey: "fps")
        fps = storedFps == 0 ? 4 : storedFps
        let storedBitrate = d.integer(forKey: "bitrateKbps")
        bitrateKbps = storedBitrate == 0 ? 400 : storedBitrate
        decimalComma = d.object(forKey: "decimalComma") as? Bool ?? true
        avoidHighways = d.object(forKey: "avoidHighways") as? Bool ?? false
        excludeUnpaved = d.object(forKey: "excludeUnpaved") as? Bool ?? false
        showWeather = d.object(forKey: "showWeather") as? Bool ?? true
        cardOnTop = d.object(forKey: "cardOnTop") as? Bool ?? true
        showRing = d.object(forKey: "showRing") as? Bool ?? true
        showCameras = d.object(forKey: "showCameras") as? Bool ?? true
        helmetVoice = d.object(forKey: "helmetVoice") as? Bool ?? true
        appleMusic = d.object(forKey: "appleMusic") as? Bool ?? false
        darkWorks = d.bool(forKey: "darkWorks")
        appTheme = AppTheme(rawValue: d.string(forKey: "appTheme") ?? "") ?? .dark
        detailedLog = d.object(forKey: "detailedLog") as? Bool ?? false
        mapTheme = MapTheme(rawValue: d.string(forKey: "mapTheme") ?? "") ?? .auto
    }
}
