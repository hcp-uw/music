import CoreML
import XCTest
@testable import MusicEngine

private struct Expected: Decodable {
    var file: String?
    var notes: [[Double]]
    var audioLength, silenceStart, silenceEnd: Double
}

/// The Xcode project's folder, which holds this package and the model.
private let projectFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

private func makeTranscriber() async throws -> Transcriber {
    let compiled = try await MLModel.compileModel(at: projectFolder.appendingPathComponent("MusicTool/BasicPitch.mlpackage"))
    return Transcriber(modelURL: compiled)
}

/// Share of notes that have a partner of the same pitch starting within 50 ms in the other list, counted both ways.
private func agreement(_ a: [Note], _ b: [Note]) -> Double {
    var free = b, pairs = 0
    for n in a {
        if let i = free.firstIndex(where: { $0.pitch == n.pitch && abs($0.start - n.start) <= 0.05 }) {
            free.remove(at: i)
            pairs += 1
        }
    }
    return a.isEmpty && b.isEmpty ? 1 : 2 * Double(pairs) / Double(a.count + b.count)
}

final class TranscriptionTests: XCTestCase {
    /// At the model's own sample rate there is no conversion, so the notes must be the same.
    func testMadeUpPieceMatchesPythonExactly() async throws {
        let want = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: fixture("synth.json")))
        let got = try await makeTranscriber().transcribe(fixture("synth.wav"))
        XCTAssertEqual(got.audioLength, want.audioLength, accuracy: 1e-6)
        XCTAssertEqual(got.silenceStart, want.silenceStart, accuracy: 1e-6)
        XCTAssertEqual(got.silenceEnd, want.silenceEnd, accuracy: 1e-6)
        XCTAssertEqual(got.notes.count, want.notes.count)
        for (a, b) in zip(got.notes, unpack(want.notes)) {
            XCTAssertEqual(a.pitch, b.pitch)
            XCTAssertEqual(a.start, b.start, accuracy: 1e-6)
            XCTAssertEqual(a.end, b.end, accuracy: 1e-6)
            XCTAssertEqual(a.loudness, b.loudness, accuracy: 1e-3)
        }
    }

    func testMIDIFileMatchesPython() async throws {
        let want = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: fixture("tempo.json")))
        let got = try await makeTranscriber().transcribe(fixture("tempo.mid"))
        XCTAssertTrue(got.isMIDI)
        XCTAssertEqual(got.notes.count, want.notes.count)
        for (a, b) in zip(got.notes, unpack(want.notes)) {
            XCTAssertEqual(a.pitch, b.pitch)
            XCTAssertEqual(a.start, b.start, accuracy: 1e-6)
            XCTAssertEqual(a.end, b.end, accuracy: 1e-6)
            XCTAssertEqual(a.loudness, b.loudness, accuracy: 1e-9)
        }
    }

    func testDamagedFilesAreRefused() async throws {
        let t = try await makeTranscriber()
        for name in ["bad.mid", "bad.m4a"] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + name)
            try Data("MThd, but not really".utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                _ = try await t.transcribe(url)
                XCTFail("\(name) was accepted")
            } catch {}
        }
    }

    // The find_sound tests from the Python project.

    private func tone(_ seconds: Double, level: Double = 0.3) -> [Float] {
        (0..<Int(22050 * seconds)).map { Float(level * sin(2 * .pi * 440 * Double($0) / 22050)) }
    }
    private func noise(_ seconds: Double) -> [Float] {
        var g = SystemRandomNumberGenerator()
        return (0..<Int(22050 * seconds)).map { _ in Float.random(in: -0.0035...0.0035, using: &g) }
    }

    func testSilenceTrimming() {
        let both = Audio(samples: noise(1) + tone(2) + noise(4), rate: 22050).findSound()
        XCTAssertEqual(both.start, 0.85, accuracy: 0.15)
        XCTAssertEqual(both.end, 5, accuracy: 0.3)
        let none = Audio(samples: tone(3), rate: 22050).findSound()
        XCTAssertEqual(none.start, 0)
        XCTAssertEqual(none.end, 3)
        let silent = Audio(samples: noise(2), rate: 22050).findSound()
        XCTAssertEqual(silent.end - silent.start, 2)
        var click = [Float](repeating: 0, count: 11025)
        for i in 100..<200 { click[i] = 0.5 }
        XCTAssertGreaterThan(Audio(samples: noise(0.5) + click + noise(1) + tone(2) + noise(0.5), rate: 22050).findSound().start, 1.5)
    }

    func testResamplingKeepsTimeAndPitch() throws {
        let rate = 48000.0
        let y = (0..<96000).map { i -> Float in i < 48000 ? 0 : Float(sin(2 * .pi * 440 * Double(i) / rate)) }
        let out = try Audio(samples: y, rate: rate).resampled(to: 22050)
        XCTAssertEqual(out.samples.count, 44100)
        for i in stride(from: 23000, to: 43000, by: 97) {   // same wave at the same moments
            XCTAssertEqual(Double(out.samples[i]), sin(2 * .pi * 440 * Double(i) / 22050), accuracy: 0.01)
        }
    }
}

private struct SavedAttempt: Decodable {
    var name: String
    var reference, attempt: Expected
    var score: Double
}

/// The attempts saved on the website, from audio to final score, one test each so they can
/// run side by side. The audio is read from the website's data folder; without it, or
/// without saved-recordings.json (see scripts/export_fixtures.py), they are skipped.
final class SavedRecordingTests: XCTestCase {
    private func check(_ index: Int) async throws {
        let list = fixture("saved-recordings.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: list.path), "no saved attempts exported")
        let all = try JSONDecoder().decode([SavedAttempt].self, from: Data(contentsOf: list))
        try XCTSkipIf(index >= all.count, "no such attempt")
        let saved = all[index], transcriber = try await makeTranscriber()

        func notes(_ want: Expected) async throws -> [Note] {
            let url = projectFolder.deletingLastPathComponent().appendingPathComponent("data/recordings/\(want.file!)")
            try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "recording not on this computer")
            let got = try await transcriber.transcribe(url)
            let same = agreement(got.notes, unpack(want.notes))
            print(String(format: "RECORDING %d: %d notes, Python %d, agreement %.2f%%, %.1f s for %.0f s of audio",
                         index, got.notes.count, want.notes.count, 100 * same, got.secondsTaken, got.audioLength))
            XCTAssertEqual(got.audioLength, want.audioLength, accuracy: 0.1)
            XCTAssertGreaterThan(same, 0.99)
            return got.notes
        }
        let reference = try await notes(saved.reference), attempt = try await notes(saved.attempt)
        let r = scoreTake(reference: reference, student: attempt, settings: ScoreSettings())
        print(String(format: "ATTEMPT %@: %.2f%%, Python %.2f%%", saved.name, 100 * r.score, 100 * saved.score))
        // Notes can land one model frame (12 ms) apart, which now and then moves a note into or
        // out of a chord, so scores are close and not equal.
        XCTAssertEqual(r.score, saved.score, accuracy: 0.01)
    }

    func testAttempt0() async throws { try await check(0) }
    func testAttempt1() async throws { try await check(1) }
}
