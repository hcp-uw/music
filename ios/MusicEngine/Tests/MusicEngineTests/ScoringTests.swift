import XCTest
@testable import MusicEngine

func fixture(_ name: String) -> URL {
    Bundle.module.resourceURL!.appendingPathComponent("Fixtures/\(name)")
}

func unpack(_ rows: [[Double]]) -> [Note] {
    rows.map { Note(start: $0[0], end: $0[1], pitch: Int($0[2]), loudness: $0[3]) }
}

private func assertClose(_ a: Double?, _ b: Double?, _ what: String, within tolerance: Double = 1e-6,
                         file: StaticString = #filePath, line: UInt = #line) {
    switch (a, b) {
    case (nil, nil): break
    case let (a?, b?): XCTAssertEqual(a, b, accuracy: tolerance, what, file: file, line: line)
    default: XCTFail("\(what): \(String(describing: a)) is not \(String(describing: b))", file: file, line: line)
    }
}

/// The Swift scoring must give the numbers the Python scoring gave for the same notes.
final class PythonParityTests: XCTestCase {
    struct Case: Decodable {
        struct Settings: Decodable {
            var include_notes, include_rhythm, include_tempo, octave_ok: Bool
            var rhythm_tolerance_ms: Int
            var min_loudness, reference_min_loudness: Double
        }
        struct ExpectedRow: Decodable {
            var refTime, stuTime, offsetMs: Double?
            var extras: [String]
            var notes: [[String?]]
        }
        var name: String
        var reference, student: [[Double]]
        var settings: Settings
        var noteScore: Double
        var counts: [String: Int]
        var referenceNotes, studentNotes, reachedNote, shift: Int
        var rows: [ExpectedRow]
        var matched, withinTolerance, usedForLine: Int
        var tempoPercent, rhythmScore, typicalErrorMs, tempoStart, tempoEnd: Double?
        var localTempo: [Double]
        var tempoText: String
        var driftText: String?
        var score: Double
        var parts: [Double?]
        var fellBack: Bool
    }

    func testEveryCaseMatchesPython() throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: fixture("scoring.json")))
        XCTAssertGreaterThanOrEqual(cases.count, 9)
        try check(cases)
    }

    /// The same for the attempts saved on the website, on a computer that has them.
    func testSavedAttempts() throws {
        let url = fixture("saved-scoring.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "no saved attempts exported")
        try check(JSONDecoder().decode([Case].self, from: Data(contentsOf: url)))
    }

    private func check(_ cases: [Case]) throws {
        for k in cases {
            var s = ScoreSettings()
            s.includeNotes = k.settings.include_notes
            s.includeRhythm = k.settings.include_rhythm
            s.includeTempo = k.settings.include_tempo
            s.octaveOK = k.settings.octave_ok
            s.rhythmToleranceMs = k.settings.rhythm_tolerance_ms
            s.minLoudness = k.settings.min_loudness
            s.referenceMinLoudness = k.settings.reference_min_loudness
            let r = scoreTake(reference: unpack(k.reference), student: unpack(k.student), settings: s)
            let c = r.comparison, t = r.timing

            assertClose(c.score, k.noteScore, "\(k.name): note score")
            XCTAssertEqual(["correct": c.counts.correct, "octave": c.counts.octave, "wrong": c.counts.wrong,
                            "missed": c.counts.missed, "extra": c.counts.extra], k.counts, k.name)
            XCTAssertEqual([c.referenceNotes, c.studentNotes, c.reachedNote, c.shift],
                           [k.referenceNotes, k.studentNotes, k.reachedNote, k.shift], k.name)
            XCTAssertEqual(c.rows.count, k.rows.count, k.name)
            for (n, (row, want)) in zip(c.rows, k.rows).enumerated() {
                XCTAssertEqual(row.refTime, want.refTime, "\(k.name) row \(n)")
                XCTAssertEqual(row.stuTime, want.stuTime, "\(k.name) row \(n)")
                XCTAssertEqual(row.extras, want.extras, "\(k.name) row \(n)")
                XCTAssertEqual(row.notes.map { [$0.name, $0.label.rawValue, $0.played] }, want.notes, "\(k.name) row \(n)")
                assertClose(row.offsetMs, want.offsetMs, "\(k.name) row \(n) offset")
            }
            XCTAssertEqual([t.matched, t.withinTolerance, t.usedForLine], [k.matched, k.withinTolerance, k.usedForLine], k.name)
            assertClose(t.tempoPercent, k.tempoPercent, "\(k.name): tempo")
            assertClose(t.rhythmScore, k.rhythmScore, "\(k.name): rhythm")
            assertClose(t.typicalErrorMs, k.typicalErrorMs, "\(k.name): typical error")
            assertClose(t.tempoStartPercent, k.tempoStart, "\(k.name): start")
            assertClose(t.tempoEndPercent, k.tempoEnd, "\(k.name): end")
            XCTAssertEqual(t.localTempo.count, k.localTempo.count, k.name)
            for (a, b) in zip(t.localTempo, k.localTempo) { assertClose(a, b, "\(k.name): local tempo") }
            XCTAssertEqual(describeTempo(t.tempoPercent), k.tempoText, k.name)
            XCTAssertEqual(describeDrift(t), k.driftText, k.name)
            assertClose(r.score, k.score, "\(k.name): final score")
            XCTAssertEqual(r.parts.count, k.parts.count)
            for (a, b) in zip(r.parts, k.parts) { assertClose(a.score, b, "\(k.name): \(a.metric)") }
            XCTAssertEqual(r.fellBack, k.fellBack, k.name)
        }
    }
}

/// The Python project's own tests for the comparison and the timing.
final class ScoringTests: XCTestCase {
    let twinkle = [60, 60, 67, 67, 69, 69, 67, 65, 65, 64, 64, 62, 62, 60]

    func take(_ pitches: [Int], _ times: [Double]? = nil, loudness: Double = 0.8) -> [Note] {
        pitches.enumerated().map { i, p in
            let t = times?[i] ?? 0.5 * Double(i)
            return Note(start: t, end: t + 0.3, pitch: p, loudness: loudness)
        }
    }

    func testIdenticalTakesScoreFullMarks() {
        let r = scoreTake(reference: take(twinkle), student: take(twinkle), settings: ScoreSettings())
        XCTAssertEqual(r.score, 1, accuracy: 1e-9)
        XCTAssertEqual(r.comparison.counts, Counts(correct: 14))
        XCTAssertEqual(r.comparison.reachedNote, 14)
    }

    func testWrongMissedAndExtraNotes() {
        var wrong = twinkle; wrong[7] = 66
        let c = compare(reference: take(twinkle), student: take(wrong))
        XCTAssertEqual(c.rows.flatMap(\.notes).filter { $0.label == .wrong }, [RowNote(name: "F4", label: .wrong, played: "F#4")])
        XCTAssertEqual(c.score, 13.0 / 14, accuracy: 1e-9)

        var short = twinkle; short.remove(at: 4)
        XCTAssertEqual(compare(reference: take(twinkle), student: take(short)).counts, Counts(correct: 13, missed: 1))

        var long = twinkle; long.insert(61, at: 3)
        let extra = compare(reference: take(twinkle), student: take(long))
        XCTAssertEqual(extra.counts.extra, 1)
        XCTAssertEqual(extra.score, 1)
    }

    func testOctaveSetting() {
        var s = twinkle; s[2] = 79
        XCTAssertEqual(compare(reference: take(twinkle), student: take(s)).score, 1)
        XCTAssertEqual(compare(reference: take(twinkle), student: take(s), octaveCountsAsCorrect: false).score, 13.0 / 14, accuracy: 1e-9)
    }

    func testTransposedTakeIsLinedUp() {
        let c = compare(reference: take(twinkle), student: take(twinkle.map { $0 + 1 }))
        XCTAssertEqual(c.shift, 1)
        XCTAssertEqual(c.score, 1)
    }

    func testGroupingWindow() {
        let notes = [(0.0, 60), (0.04, 64), (0.09, 67)].map { Note(start: $0.0, end: 0.5, pitch: $0.1, loudness: 0.8) }
        XCTAssertEqual(groupEvents(notes, minLoudness: 0).map(\.pitches), [[60, 64], [67]])
    }

    func testSteadilySlowerIsTempoNotRhythm() {
        var c = compare(reference: take(twinkle), student: take(twinkle, twinkle.indices.map { 0.6 * Double($0) + 0.8 }))
        let t = measureTiming(&c)
        XCTAssertEqual(t.tempoPercent!, 20, accuracy: 1e-6)
        XCTAssertEqual(t.rhythmScore, 1)
    }

    func testOneLateNoteIsFlagged() {
        var times = twinkle.indices.map { 0.5 * Double($0) }
        times[6] += 0.3
        var c = compare(reference: take(twinkle), student: take(twinkle, times))
        let t = measureTiming(&c)
        XCTAssertEqual(t.withinTolerance, 13)
        XCTAssertEqual(c.rows[6].offsetMs!, 300, accuracy: 1e-3)
    }

    func testTempoScoreShape() {
        XCTAssertEqual(tempoScore(-5), 1)
        XCTAssertEqual(tempoScore(27.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(tempoScore(-80), 0)
    }

    func testSoftNotesInAMIDIReferenceAreScored() {
        let soft = take(twinkle, loudness: 0.2)
        let s = ScoreSettings()
        XCTAssertEqual(scoreTake(reference: soft, student: take(twinkle), settings: s).comparison.referenceNotes, 0)
        let r = scoreTake(reference: soft, student: take(twinkle), settings: s, referenceIsMIDI: true)
        XCTAssertEqual(r.comparison.referenceNotes, 14)
        XCTAssertEqual(r.score, 1, accuracy: 1e-9)
    }

    func testEmptyTakes() {
        XCTAssertEqual(scoreTake(reference: take(twinkle), student: [], settings: ScoreSettings()).score, 0)
        XCTAssertEqual(scoreTake(reference: [], student: [], settings: ScoreSettings()).score, 0)
    }
}
