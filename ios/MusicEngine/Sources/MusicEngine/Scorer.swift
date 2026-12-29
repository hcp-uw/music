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
    }
    private var remembered: [Key: ScoreResult] = [:]

    public init() {}

    public func result(reference: Take, student: Take, settings: ScoreSettings) -> ScoreResult {
        let key = Key(reference: reference.id, student: student.id, settings: settings)
        if let known = remembered[key] { return known }
        func notes(_ t: Take) -> [Note] { (try? JSONDecoder().decode([Note].self, from: t.notes)) ?? [] }
        let result = scoreTake(reference: notes(reference), student: notes(student), settings: settings,
                               referenceIsMIDI: reference.isMIDI, studentIsMIDI: student.isMIDI)
        if remembered.count >= 256 { remembered.removeAll() }
        remembered[key] = result
        return result
    }
}
