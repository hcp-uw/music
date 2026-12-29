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
    @Relationship(deleteRule: .cascade, inverse: \Attempt.project) var attempts: [Attempt]? = []

    init(title: String, reference: Recording) {
        self.title = title
        self.reference = reference
    }

    var newestFirst: [Attempt] { (attempts ?? []).sorted { $0.number > $1.number } }
    var lastUsed: Date { (attempts ?? []).map(\.createdAt).max() ?? createdAt }
}

@Model
final class Attempt {
    var number = 0
    var title = ""
    var createdAt = Date.now
    var project: Project?
    @Relationship(deleteRule: .cascade) var recording: Recording?

    init(number: Int, recording: Recording) {
        self.number = number
        self.title = Self.defaultTitle(number)
        self.recording = recording
    }

    static func defaultTitle(_ number: Int) -> String { "Attempt #\(number)" }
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
    var take: Take { Take(id: id, notes: notesData, isMIDI: isMIDI) }
    var notes: [Note] { (try? JSONDecoder().decode([Note].self, from: notesData)) ?? [] }
}
