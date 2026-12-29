import Foundation
import MusicEngine
import SwiftData

// What is saved on the phone. Every property has a default and every relationship is
// optional because iCloud sync, planned for later, requires it.

/// One song the user is practising: a reference recording and any number of attempts.
@Model
final class Project {
    var title = ""
    var createdAt = Date.now
    var nextAttemptNumber = 1     // only ever goes up, so numbers are never reused
    var position: Int?            // place in the user's own order; nil until they arrange their projects
    @Relationship(deleteRule: .cascade) var reference: Recording?
    @Relationship(deleteRule: .cascade, inverse: \Attempt.project) var attempts: [Attempt]? = []   // of the whole song
    @Relationship(deleteRule: .cascade, inverse: \Part.project) var parts: [Part]? = []

    init(title: String, reference: Recording) {
        self.title = title
        self.reference = reference
    }

    var newestFirst: [Attempt] { (attempts ?? []).sorted { $0.number > $1.number } }
    var lastUsed: Date { ((attempts ?? []) + (parts ?? []).flatMap { $0.takes ?? [] }).map(\.createdAt).max() ?? createdAt }
    var partsInOrder: [Part] { (parts ?? []).sorted { ($0.start, $0.end) < ($1.start, $1.end) } }
    func part(at passage: Passage) -> Part? { (parts ?? []).first { $0.passage == passage } }
}

/// A stretch of the song the user has practised on its own. Its takes are kept apart from
/// the project's attempts, so they never count toward the project's scores.
@Model
final class Part {
    var title = ""                // empty until the user names it; the times are shown instead
    var start = 0.0               // seconds in the reference, as in Passage
    var end = 0.0
    var createdAt = Date.now
    var nextTakeNumber = 1
    var project: Project?
    @Relationship(deleteRule: .cascade, inverse: \Attempt.part) var takes: [Attempt]? = []

    init(_ passage: Passage) {
        start = passage.start
        end = passage.end
    }

    var passage: Passage { Passage(start: start, end: end) }
    var newestFirst: [Attempt] { (takes ?? []).sorted { $0.number > $1.number } }
    var displayTitle: String { title.isEmpty ? passage.times : title }
}

/// One go at the whole song, or a take of one part of it. It belongs to a project or to a part, never both.
@Model
final class Attempt {
    var number = 0
    var title = ""
    var createdAt = Date.now
    var project: Project?
    var part: Part?
    @Relationship(deleteRule: .cascade) var recording: Recording?

    init(number: Int, recording: Recording) {
        self.number = number
        self.recording = recording
    }

    var defaultTitle: String { part == nil ? "Attempt #\(number)" : "Take #\(number)" }
    var reference: Recording? { (project ?? part?.project)?.reference }
}

@Model
final class Recording {
    var id = UUID()
    var name = ""                 // what the user's file was called, for display
    var fileName = ""             // name inside the recordings folder
    var isMIDI = false
    @Attribute(.externalStorage) var notesData = Data()   // JSON list of Note
    var noteCount = 0
    var audioLength = 0.0
    var secondsTaken = 0.0
    var silenceStart = 0.0
    var silenceEnd = 0.0
    var createdAt = Date.now

    init(name: String, fileName: String, transcription t: Transcription) throws {
        self.name = name
        self.fileName = fileName
        isMIDI = t.isMIDI
        notesData = try JSONEncoder().encode(t.notes)
        noteCount = t.notes.count
        audioLength = t.audioLength
        secondsTaken = t.secondsTaken
        silenceStart = t.silenceStart
        silenceEnd = t.silenceEnd
    }

    var url: URL { Library.folder.appendingPathComponent(fileName) }
    /// Where the music is in the file. Times in the app count from the start of this.
    var music: Passage { Passage(start: silenceStart, end: silenceStart + audioLength) }
    var take: Take { Take(id: id, notes: notesData, isMIDI: isMIDI) }
    var notes: [Note] { (try? JSONDecoder().decode([Note].self, from: notesData)) ?? [] }
}
