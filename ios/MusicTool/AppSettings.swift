import Foundation
import MusicEngine
import Observation

/// The score settings, kept between launches.
@Observable
final class AppSettings {
    private static let key = "scoreSettings"

    var score: ScoreSettings {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(score), forKey: Self.key) }
    }

    /// What the picture of a whole song, and of the chosen part, is made of.
    var songPicture: PictureStyle { didSet { UserDefaults.standard.set(songPicture.rawValue, forKey: "songPicture") } }
    var partPicture: PictureStyle { didSet { UserDefaults.standard.set(partPicture.rawValue, forKey: "partPicture") } }
    /// Count 3, 2, 1 before recording.
    var countsDown: Bool { didSet { UserDefaults.standard.set(countsDown, forKey: "countsDown") } }

    init() {
        func picture(_ key: String) -> PictureStyle { UserDefaults.standard.string(forKey: key).flatMap(PictureStyle.init) ?? .waveform }
        songPicture = picture("songPicture")
        partPicture = picture("partPicture")
        countsDown = UserDefaults.standard.object(forKey: "countsDown") as? Bool ?? true
        let saved = UserDefaults.standard.data(forKey: Self.key)
        score = saved.flatMap { try? JSONDecoder().decode(ScoreSettings.self, from: $0) } ?? ScoreSettings()
    }
}

enum PictureStyle: String, CaseIterable, Identifiable {
    case waveform = "Waveform", notes = "Piano roll"
    var id: Self { self }
}

/// The three ready-made settings. Anything else was changed under Advanced.
enum Strictness: String, CaseIterable, Identifiable {
    case relaxed = "Relaxed", normal = "Normal", strict = "Strict"
    var id: Self { self }

    var score: ScoreSettings {
        var s = ScoreSettings()
        switch self {
        case .relaxed:
            s.includeTempo = false
            s.rhythmToleranceMs = 250
        case .normal: break
        case .strict:
            s.rhythmToleranceMs = 100
            s.octaveOK = false
        }
        return s
    }

    var explanation: String {
        switch self {
        case .relaxed: "For learning the notes. Your speed does not count, and timing can be loose."
        case .normal: "Notes, rhythm and speed all count."
        case .strict: "For polishing. Timing must be tight, and notes must be in the right octave."
        }
    }
}
