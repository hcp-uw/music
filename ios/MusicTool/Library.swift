import Foundation
import MusicEngine
import SwiftData

/// A recording the user has made or chosen but not saved yet. It is a copy in the temporary folder.
struct Draft: Equatable {
    var url: URL
    var name: String
    var isMIDI: Bool { Transcriber.midiExtensions.contains(url.pathExtension.lowercased()) }
    func discard() { try? FileManager.default.removeItem(at: url) }
}

nonisolated struct UserError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Saves and deletes projects, attempts and their files.
enum Library {
    static let maxTitle = 80
    static let scorer = Scorer()
    private static let transcriber = Transcriber(modelURL: Bundle.main.url(forResource: "BasicPitch", withExtension: "mlmodelc")!)

    static let folder: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "Recordings", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Collapse whitespace and cut to the longest title allowed. May return an empty string.
    static func cleanTitle(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxTitle))
    }

    /// Find the notes in a draft and copy its file into the library.
    private static func keep(_ draft: Draft, progress: @escaping @Sendable (Double) -> Void) async throws -> Recording {
        let found: Transcription
        do {
            found = try await transcriber.transcribe(draft.url, progress: progress)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw UserError("Could not read \(draft.name). It may be damaged, or not a kind of recording this app can open. Use M4A, WAV, MP3, AIFF or MIDI.")
        }
        try Task.checkCancellation()
        let fileName = UUID().uuidString + "." + draft.url.pathExtension.lowercased()
        try FileManager.default.copyItem(at: draft.url, to: folder.appendingPathComponent(fileName))
        return try Recording(name: draft.name, fileName: fileName, transcription: found)
    }

    static func addProject(title: String, reference draft: Draft, in context: ModelContext,
                           progress: @escaping @Sendable (Double) -> Void) async throws -> Project {
        let recording = try await keep(draft, progress: progress)
        guard recording.noteCount > 0 else {
            removeFile(recording.fileName)
            throw UserError("No notes were found in the reference recording. Please try another one.")
        }
        let project = Project(title: title, reference: recording)
        context.insert(project)
        try context.save()
        return project
    }

    static func addAttempt(_ draft: Draft, to project: Project, in context: ModelContext,
                           progress: @escaping @Sendable (Double) -> Void) async throws -> Attempt {
        let recording = try await keep(draft, progress: progress)
        let attempt = Attempt(number: project.nextAttemptNumber, recording: recording)
        project.nextAttemptNumber += 1
        context.insert(attempt)
        attempt.project = project
        try context.save()
        return attempt
    }

    static func delete(_ project: Project, in context: ModelContext) {
        let files = ([project.reference] + (project.attempts ?? []).map(\.recording)).compactMap { $0?.fileName }
        context.delete(project)
        finishDelete(files, in: context)
    }

    static func delete(_ attempt: Attempt, in context: ModelContext) {
        let files = [attempt.recording?.fileName].compactMap { $0 }
        attempt.project?.attempts?.removeAll { $0 === attempt }
        context.delete(attempt)
        finishDelete(files, in: context)
    }

    /// The files go only once the records are really gone.
    private static func finishDelete(_ files: [String], in context: ModelContext) {
        do {
            try context.save()
            for file in files { removeFile(file) }
        } catch {
            context.rollback()
        }
    }

    private static func removeFile(_ name: String) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }

    /// The user's own order. Projects without a place come first, most recently used first:
    /// all of them until the user arranges the list, and only new ones after that.
    static func inOrder(_ projects: [Project]) -> [Project] {
        projects.sorted { a, b in
            switch (a.position, b.position) {
            case let (x?, y?): x < y
            case (nil, _?): true
            case (_?, nil): false
            case (nil, nil): a.lastUsed > b.lastUsed
            }
        }
    }

    static func bytesUsed() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}
