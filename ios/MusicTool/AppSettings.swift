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

    init() {
        let saved = UserDefaults.standard.data(forKey: Self.key)
        score = saved.flatMap { try? JSONDecoder().decode(ScoreSettings.self, from: $0) } ?? ScoreSettings()
    }
}
