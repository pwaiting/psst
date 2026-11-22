import AppKit
import PsstCore

/// Plays the sound for a delivery plan: system sounds, no bundled assets.
/// M7 makes the choice selectable.
///
/// Psst never touches the system volume or output device. "Louder" means a
/// fuller `NSSound` volume and playing twice. If a sound is missing it is
/// logged and the visual cues still happen.
@MainActor
final class NudgeSound {
    private struct Recipe {
        var name: String
        var volume: Float
        var plays: Int
    }

    private static func recipe(for cue: SoundCue) -> Recipe {
        switch cue {
        case .alert: Recipe(name: "Glass", volume: 0.7, plays: 1)
        case .urgent: Recipe(name: "Funk", volume: 0.9, plays: 1)
        case .urgentEscalated: Recipe(name: "Sosumi", volume: 1.0, plays: 2)
        }
    }

    /// Sounds that are playing; kept so they aren't released (and cut off) early.
    private var playing: [NSSound] = []

    func play(_ cue: SoundCue) {
        let recipe = Self.recipe(for: cue)
        guard let shared = NSSound(named: NSSound.Name(recipe.name)) else {
            PsstLog.alert.notice("sound \(recipe.name, privacy: .public) is missing; showing the nudge without it")
            return
        }
        let gap: TimeInterval = 0.15
        for index in 0..<recipe.plays {
            // NSSound(named:) hands out a shared instance that can't overlap
            // itself, so each play gets its own copy.
            guard let sound = shared.copy() as? NSSound else { continue }
            sound.volume = recipe.volume
            let delay = Double(index) * (shared.duration + gap)
            if delay == 0 {
                start(sound, name: recipe.name)
            } else {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    self?.start(sound, name: recipe.name)
                }
            }
        }
    }

    private func start(_ sound: NSSound, name: String) {
        playing.append(sound)
        if !sound.play() {
            PsstLog.alert.notice("sound \(name, privacy: .public) would not play (output unavailable?); the visual cues still happen")
        }
        let length = max(sound.duration, 0.1)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(length + 0.5))
            self?.playing.removeAll { $0 === sound }
        }
    }
}
