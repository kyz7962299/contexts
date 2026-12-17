import AppKit
import Foundation

@MainActor
final class ShockwaveSoundPlayer: NSObject, NSSoundDelegate {
    static let shared = ShockwaveSoundPlayer()

    private lazy var cachedAudioData: Data? = {
        guard let url = Bundle.main.url(
            forResource: "C-halo-v3",
            withExtension: "wav",
            subdirectory: "Sounds"
        ) else {
            return nil
        }
        return try? Data(contentsOf: url)
    }()

    private var activeSounds: [NSSound] = []
    private var lastPlayedEventId: UUID?
    private var lastPlayedAt: ContinuousClock.Instant?

    private override init() {
        super.init()
    }

    func play(for event: ShockwaveEvent) {
        if lastPlayedEventId == event.id {
            return
        }
        let now = ContinuousClock.now
        if let lastPlayedAt, (now - lastPlayedAt) < .milliseconds(120) {
            return
        }
        guard let data = cachedAudioData, let sound = NSSound(data: data) else {
            return
        }

        lastPlayedEventId = event.id
        lastPlayedAt = now
        pruneFinished()
        if activeSounds.count >= 3, let oldest = activeSounds.first {
            oldest.stop()
            activeSounds.removeFirst()
        }

        sound.volume = event.intensity == .full ? 0.85 : 0.58
        sound.delegate = self
        activeSounds.append(sound)
        sound.play()
    }

    private func pruneFinished() {
        activeSounds.removeAll { !$0.isPlaying }
    }

    nonisolated func sound(_: NSSound, didFinishPlaying _: Bool) {
        Task { @MainActor in
            ShockwaveSoundPlayer.shared.pruneFinished()
        }
    }
}
