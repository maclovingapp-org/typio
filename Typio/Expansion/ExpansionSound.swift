import AppKit

/// The short sound played after a snippet expands, chosen in Settings.
///
/// Uses the system's own alert sounds, loaded once so playing adds no
/// delay, and kept quiet: it confirms the expansion without calling
/// attention to itself.
@MainActor
final class ExpansionSound {
    /// The sounds on offer, from `/System/Library/Sounds`.
    static let choices = ["Pop", "Tink", "Bottle", "Purr", "Morse", "Frog"]
    static let defaultChoice = "Pop"
    /// An empty name turns the sound off.
    static let none = ""
    static let volume: Float = 0.35

    private var loaded: (name: String, sound: NSSound)?

    /// Plays the chosen sound, unless it's turned off.
    func play() {
        let name = UserDefaults.standard.string(forKey: SettingsKey.expansionSound) ?? Self.defaultChoice
        guard !name.isEmpty, let sound = sound(named: name) else { return }
        // Restart rather than overlap when expansions come quickly.
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    /// Plays a sound once, for previewing a choice in Settings.
    static func preview(_ name: String) {
        guard !name.isEmpty, let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        sound.volume = volume
        sound.play()
    }

    private func sound(named name: String) -> NSSound? {
        if let loaded, loaded.name == name { return loaded.sound }
        guard let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return nil }
        sound.volume = Self.volume
        loaded = (name, sound)
        return sound
    }
}
