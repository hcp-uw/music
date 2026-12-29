import Foundation

/// One recording as the scorer needs it. Recordings never change once saved, so the id stands for the notes.
public struct Take: Sendable {
    public var id: UUID
    public var notes: Data      // JSON list of Note, as stored
    public var isMIDI: Bool

    public init(id: UUID, notes: Data, isMIDI: Bool) {
        self.id = id
        self.notes = notes
        self.isMIDI = isMIDI
    }
}

/// Scores takes away from the main thread and remembers the results. Scores are never
/// saved: old attempts follow the current settings and any later change to the scoring.
public actor Scorer {
    private struct Key: Hashable {
        var reference, student: UUID
        var settings: ScoreSettings
        var passage: Passage?
    }
    private var remembered: [Key: ScoreResult] = [:]

    public init() {}

    public func result(reference: Take, student: Take, settings: ScoreSettings, passage: Passage? = nil) -> ScoreResult {
        let key = Key(reference: reference.id, student: student.id, settings: settings, passage: passage)
        if let known = remembered[key] { return known }
        let result = scoreTake(reference: notes(reference), student: notes(student), settings: settings,
                               referenceIsMIDI: reference.isMIDI, studentIsMIDI: student.isMIDI, passage: passage)
        if remembered.count >= 256 { remembered.removeAll() }
        remembered[key] = result
        return result
    }

    private func notes(_ t: Take) -> [Note] { (try? JSONDecoder().decode([Note].self, from: t.notes)) ?? [] }

    /// Where the player struggles, from their takes of the whole song, newest first.
    public func hardest(reference: Take, takes: [Take], settings: ScoreSettings) -> HardestPassages {
        hardestPassages(passages(reference), in: takes.map { result(reference: reference, student: $0, settings: settings) }, settings: settings)
    }

    /// What to draw for one take: of the whole song, or of one part of it.
    public func picture(reference: Take, student: Take, settings: ScoreSettings, passage: Passage? = nil) -> ResultPicture {
        let scored = notes(reference).filter { (reference.isMIDI || $0.loudness >= settings.referenceMinLoudness) && passage?.contains($0.start) ?? true }
        return MusicEngine.picture(reference: scored, passages: passage == nil ? passages(reference) : [],
                                   result: result(reference: reference, student: student, settings: settings, passage: passage), settings: settings)
    }

    /// The song is always cut up the same way, whatever the settings, so that a suggestion keeps its place.
    private func passages(_ reference: Take) -> [Passage] {
        splitIntoPassages(notes(reference), minLoudness: reference.isMIDI ? 0 : ScoreSettings().referenceMinLoudness)
    }
}
