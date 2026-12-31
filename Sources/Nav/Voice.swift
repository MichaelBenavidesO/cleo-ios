import Foundation

// Portado de `Prompts` en maps/Guide.kt de Cleo Baquiano (AGPL-3.0).

/// Qué dice la voz de la próxima maniobra y cuándo: una vez de lejos y otra de cerca.
struct Prompts {
    enum Kind { case far, near }
    private var told: Int?
    private var far = false, near = false

    mutating func due(_ step: RouteStep, metres: Double, speed: Double) -> Kind? {
        if step.beginIndex != told {
            told = step.beginIndex
            far = false
            near = false
        }
        let closeBy = max(35, speed * 5)
        let fromAfar = speed > 22 ? 1000.0 : speed > 13 ? 500 : 250
        if !near && metres <= closeBy {
            near = true
            far = true
            return .near
        }
        if !far && metres <= fromAfar && metres > closeBy + 60 {
            far = true
            return .far
        }
        return nil
    }

    /// Los metros como se dicen: de cincuenta en cincuenta.
    static func spoken(_ metres: Double) -> Int { max(1, Int((metres + 25) / 50)) * 50 }

    static func words(_ kind: Kind, _ step: RouteStep, metres: Double) -> String {
        let what = step.say.trimmingCharacters(in: .whitespaces)
        guard kind == .far, !what.isEmpty else { return what }
        let then = what.prefix(1).lowercased() + what.dropFirst()
        let m = spoken(metres)
        return m >= 950 ? "En un kilómetro, \(then)" : "En \(m) metros, \(then)"
    }
}

#if os(iOS)
import AVFoundation

/// Dice los giros y las cámaras con la voz del iPhone, solo en el casco: sin un equipo Bluetooth conectado, calla.
/// La música baja un momento.
final class HelmetVoice: NSObject, AVSpeechSynthesizerDelegate {
    private let speaker = AVSpeechSynthesizer()
    private let voice = ["es-CO", "es-MX", "es-US", "es-ES"].lazy.compactMap { AVSpeechSynthesisVoice(language: $0) }.first

    override init() {
        super.init()
        speaker.delegate = self
    }

    func say(_ text: String) {
        guard !text.isEmpty, PhoneInfo.helmet != nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        if speaker.isSpeaking { speaker.stopSpeaking(at: .immediate) }
        let words = AVSpeechUtterance(string: text)
        words.voice = voice
        speaker.speak(words)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if !synthesizer.isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
}
#endif
