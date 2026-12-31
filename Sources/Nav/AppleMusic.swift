import MediaPlayer

/// Maneja la música de la app Música (Apple Music) desde el menú del tablero. iOS no deja manejar Spotify así.
final class AppleMusic {
    private var player: MPMusicPlayerController { .systemMusicPlayer }

    static var allowed: Bool { MPMediaLibrary.authorizationStatus() == .authorized }

    static func ask(_ done: @escaping (Bool) -> Void) {
        MPMediaLibrary.requestAuthorization { status in DispatchQueue.main.async { done(status == .authorized) } }
    }

    /// Si hay una canción puesta, sonando o en pausa.
    var ready: Bool { Self.allowed && player.nowPlayingItem != nil }
    var playing: Bool { player.playbackState == .playing }

    var song: String? {
        guard let item = player.nowPlayingItem, let title = item.title, !title.isEmpty else { return nil }
        return item.artist.map { "\(title) · \($0)" } ?? title
    }

    func toggle() { if playing { player.pause() } else { player.play() } }
    func next() { player.skipToNextItem() }
    func previous() { player.skipToPreviousItem() }
}
