import XCTest
@testable import MusicEngine

/// The same random numbers every time, so a failure can be repeated.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

final class PassageTests: XCTestCase {
    private let settings = ScoreSettings()

    /// About 80 seconds of notes and chords, with a longer wait every 16.
    private func song(_ seed: UInt64) -> [Note] {
        var dice = Dice(state: seed), notes: [Note] = [], at = 0.0
        for i in 0..<200 {
            for p in (48..<80).shuffled(using: &dice).prefix(Int.random(in: 1...3, using: &dice)) {
                notes.append(Note(start: at, end: at + 0.3, pitch: p, loudness: 0.8))
            }
            at += i % 16 == 15 ? 1.2 : [0.25, 0.5].randomElement(using: &dice)!
        }
        return notes
    }

    /// Plays it with this share of wrong notes, and more of them inside the hard passage.
    private func play(_ ref: [Note], mistakes: Double, hard: Passage? = nil, _ seed: UInt64) -> [Note] {
        var dice = Dice(state: seed)
        return ref.map { n in
            var n = n
            let isHard = hard?.contains(n.start) ?? false
            if Double.random(in: 0...1, using: &dice) < (isHard ? 0.5 : mistakes) { n.pitch += [-3, -1, 1, 2].randomElement(using: &dice)! }
            n.start += Double.random(in: -0.04...0.04, using: &dice) + (isHard ? Double.random(in: -0.15...0.15, using: &dice) : 0)
            return n
        }.stablySorted(by: \.start)
    }

    private func results(_ ref: [Note], _ takes: [[Note]]) -> [ScoreResult] {
        takes.map { scoreTake(reference: ref, student: $0, settings: settings) }
    }

    func testPassagesCoverTheSongAndCutAtWaits() {
        for seed in 1...20 as ClosedRange<UInt64> {
            let ref = song(seed), passages = splitIntoPassages(ref, minLoudness: 0.4)
            XCTAssertEqual(passages.first?.start, 0)
            XCTAssertEqual(passages.last!.end, ref.map(\.end).max()!)
            for (a, b) in zip(passages, passages.dropFirst()) { XCTAssertEqual(a.end, b.start) }
            for p in passages { XCTAssertTrue((5.0...15.0).contains(p.length), "\(p.length)") }
            for n in ref { XCTAssertEqual(passages.filter { $0.contains(n.start) }.count, 1) }
            for p in passages.dropFirst() {
                XCTAssertGreaterThan(p.start - ref.last { $0.start < p.start - 0.01 }!.start, 1, "not cut at the long wait")
            }
        }
    }

    func testOddSongsAreSplitSafely() {
        XCTAssertEqual(splitIntoPassages([], minLoudness: 0.4), [])
        let one = Note(start: 1, end: 1.5, pitch: 60, loudness: 0.8)
        XCTAssertEqual(splitIntoPassages([one], minLoudness: 0.4), [Passage(start: 1, end: 1.5)])
        let gap = [0, 1, 40, 41, 42].map { Note(start: $0, end: $0 + 0.5, pitch: 60, loudness: 0.8) }   // a 39-second rest
        XCTAssertEqual(splitIntoPassages(gap, minLoudness: 0.4).last?.end, 42.5)
    }

    func testHardPassageIsFound() {
        var hits = 0
        for seed in 1...20 as ClosedRange<UInt64> {
            let ref = song(seed), passages = splitIntoPassages(ref, minLoudness: 0.4), hard = passages[passages.count / 2]
            let takes = (0..<3).map { play(ref, mistakes: 0.08, hard: hard, seed * 100 + $0) }
            if case .found(let list) = hardestPassages(passages, in: results(ref, takes), settings: settings), list.first?.passage == hard { hits += 1 }
        }
        XCTAssertGreaterThanOrEqual(hits, 19)
    }

    /// Mistakes spread evenly over the song must rarely be called a hard passage.
    func testEvenPlayingSuggestsNothing() {
        for (takes, allowed) in [(1, 4), (3, 2)] {
            var alarms = 0
            for seed in 1...40 as ClosedRange<UInt64> {
                let ref = song(seed), passages = splitIntoPassages(ref, minLoudness: 0.4)
                let played = (0..<UInt64(takes)).map { play(ref, mistakes: 0.15, seed * 100 + $0) }
                if case .found = hardestPassages(passages, in: results(ref, played), settings: settings) { alarms += 1 }
            }
            print("FALSE ALARMS with \(takes) takes: \(alarms) of 40")
            XCTAssertLessThanOrEqual(alarms, allowed)
        }
    }

    func testOneSlipIsForgivenOnceThereAreMoreTakes() {
        let ref = song(3), passages = splitIntoPassages(ref, minLoudness: 0.4), slip = passages[2]
        let good = (0..<3).map { play(ref, mistakes: 0.03, 50 + $0) }, bad = play(ref, mistakes: 0.03, hard: slip, 60)
        XCTAssertNotEqual(hardestPassages(passages, in: results(ref, [bad]), settings: settings), .noneStandsOut)
        XCTAssertEqual(hardestPassages(passages, in: results(ref, [bad] + good), settings: settings), .noneStandsOut)
    }

    func testPartsNotReachedAreNotBlamed() {
        var mistaken = 0, blamed = 0
        for seed in 1...20 as ClosedRange<UInt64> {
            let ref = song(seed), passages = splitIntoPassages(ref, minLoudness: 0.4), middle = passages.count / 2
            let first = play(ref, mistakes: 0.03, 70 + seed).filter { $0.start < passages[middle].start }
            let second = play(ref, mistakes: 0.03, 90 + seed).filter { $0.start >= passages[middle].start }
            for (take, range) in [(first, 0..<middle), (second, middle..<passages.count)] {
                let r = results(ref, [take])
                // Half of a song can be mistaken for the whole in another key, here and in the Python
                // project. Such a take scores next to nothing, which is a separate problem.
                if r[0].comparison.shift != 0 {
                    mistaken += 1
                    continue
                }
                if playedRange(passages, in: r[0]) != range || hardestPassages(passages, in: r, settings: settings) != .noneStandsOut { blamed += 1 }
            }
        }
        print("HALF TAKES: \(mistaken) of 40 in a mistaken key, \(blamed) blamed for the unplayed half")
        XCTAssertLessThanOrEqual(mistaken, 2)
        XCTAssertLessThanOrEqual(blamed, 2)
    }

    func testPartLeftOutInTheMiddleIsHard() {
        let ref = song(9), passages = splitIntoPassages(ref, minLoudness: 0.4)
        let take = play(ref, mistakes: 0.03, 71).filter { !passages[2].contains($0.start) }
        guard case .found(let list) = hardestPassages(passages, in: results(ref, [take]), settings: settings) else { return XCTFail("nothing found") }
        XCTAssertEqual(list.first?.passage, passages[2])
    }

    func testAnotherPieceIsNotJudged() {
        let ref = song(5), passages = splitIntoPassages(ref, minLoudness: 0.4)
        XCTAssertEqual(hardestPassages(passages, in: results(ref, [song(99)]), settings: settings), .tooUnlike)
        XCTAssertEqual(hardestPassages(passages, in: results(ref, [[]]), settings: settings), .tooUnlike)
        let good = play(ref, mistakes: 0.03, 1)
        XCTAssertEqual(hardestPassages(passages, in: results(ref, [song(98), song(99), good]), settings: settings), .tooUnlike)
        XCTAssertEqual(hardestPassages(passages, in: results(ref, [song(99), good]), settings: settings), .noneStandsOut)
        XCTAssertEqual(hardestPassages(passages, in: [], settings: settings), .noneStandsOut)
    }

    func testPlayingOnlyAPart() {
        let ref = song(6), part = splitIntoPassages(ref, minLoudness: 0.4)[3]
        let inside = ref.filter { part.contains($0.start) }
        let take = inside.map { Note(start: $0.start - part.start, end: $0.end - part.start, pitch: $0.pitch, loudness: 0.8) }
        let r = scoreTake(reference: ref, student: take, settings: settings, passage: part)
        XCTAssertEqual(r.score, 1, accuracy: 1e-9)
        XCTAssertEqual(r.comparison.referenceNotes, inside.count)
        XCTAssertLessThan(scoreTake(reference: ref, student: take, settings: settings).comparison.score, 0.3)

        // Starting two notes early and playing on costs nothing.
        let more = ref.filter { $0.start > part.start - 0.6 && $0.start < part.end + 1 }
        XCTAssertEqual(scoreTake(reference: ref, student: more, settings: settings, passage: part).comparison.score, 1)
    }

    func testWrongNotesInAPartAreNotTakenForAnotherKey() {
        let ref = song(7), part = splitIntoPassages(ref, minLoudness: 0.4)[1]
        let inside = ref.filter { part.contains($0.start) }
        let up = scoreTake(reference: ref, student: inside.map { var n = $0; n.pitch += 2; return n }, settings: settings, passage: part)
        XCTAssertEqual(up.comparison.shift, 2)
        XCTAssertEqual(up.comparison.score, 1)
        var dice = Dice(state: 8)
        for _ in 0..<20 {
            let random = inside.map { n in var n = n; n.pitch = Int.random(in: 48..<80, using: &dice); return n }
            let r = scoreTake(reference: ref, student: random, settings: settings, passage: part)
            XCTAssertEqual(r.comparison.shift, 0)
        }
    }

    func testPictureAgreesWithTheScore() {
        for seed in 1...10 as ClosedRange<UInt64> {
            let ref = song(seed), passages = splitIntoPassages(ref, minLoudness: 0.4), hard = passages[2]
            let r = results(ref, [play(ref, mistakes: 0.05, hard: hard, seed + 200)])[0]
            let p = picture(reference: ref, passages: passages, result: r, settings: settings)
            XCTAssertEqual(p.notes.count, ref.count)
            XCTAssertEqual(p.notes.filter { $0.mark == .right }.count, r.comparison.good)
            XCTAssertEqual(p.notes.filter { $0.mark == .missed }.count, r.comparison.counts.missed)
            XCTAssertEqual(p.spots.map(\.passage), p.spots.map(\.passage).sorted { $0.start < $1.start })
            if let spot = p.spots.first(where: { $0.passage == hard }) { XCTAssertGreaterThan(spot.wrong + spot.missed, 0) }
        }
    }

    func testTimesAreTranslatedBothWays() {
        // Played from the third passage on, a third slower, after two seconds of waiting.
        let ref = song(3), from = splitIntoPassages(ref, minLoudness: 0.4)[2].start
        let take = ref.filter { $0.start >= from }.map { n in
            Note(start: 2 + (n.start - from) * 1.33, end: 2 + (n.end - from) * 1.33, pitch: n.pitch, loudness: 0.8)
        }
        let map = picture(reference: ref, passages: [], result: results(ref, [take])[0], settings: settings).times
        for t in stride(from: from, to: ref.last!.start, by: 0.7) {
            XCTAssertEqual(map.played(at: t), 2 + (t - from) * 1.33, accuracy: 0.3)
            XCTAssertEqual(map.reference(at: map.played(at: t)), t, accuracy: 0.01)
        }
        let empty = picture(reference: ref, passages: [], result: results(ref, [[]])[0], settings: settings)
        XCTAssertEqual(empty.times.played(at: 5), 5)
        XCTAssertTrue(empty.notes.allSatisfy { $0.mark == .missed })
    }

    /// A stretch cut out of a saved attempt must score about what it scored within the whole song.
    func testPartsOfASavedAttempt() throws {
        struct Case: Decodable { var name: String; var reference, student: [[Double]] }
        let url = fixture("saved-scoring.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "no saved attempts exported")
        for k in try JSONDecoder().decode([Case].self, from: Data(contentsOf: url)) {
            let ref = unpack(k.reference), stu = unpack(k.student), r = scoreTake(reference: ref, student: stu, settings: settings)
            let passages = splitIntoPassages(ref, minLoudness: 0.4)
            print("HARDEST \(k.name): \(hardestPassages(passages, in: [r], settings: settings))")
            guard r.score > 0.5 else { continue }
            for p in passages {
                let times = r.comparison.rows.filter { $0.offsetMs != nil && p.contains($0.refTime!) }.compactMap(\.stuTime)
                let cut = stu.filter { $0.start >= times.first! - 0.3 && $0.start <= times.last! + 0.3 }
                let alone = scoreTake(reference: ref, student: cut, settings: settings, passage: p)
                XCTAssertEqual(alone.score, score(p, in: r, settings: settings)!.score, accuracy: 0.05, "\(k.name) at \(p.start)")
            }
        }
    }
}
