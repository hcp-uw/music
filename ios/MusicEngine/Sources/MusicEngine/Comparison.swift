import Foundation

// Compares a student's notes to a reference performance, note by note.
// Ported from comparison.py in the music project. Keep the two in step: after a change
// there, run scripts/export_fixtures.py and then the tests of this package.
//
// Notes starting within 50 ms of each other are one chord. The two sequences are lined
// up with an edit-distance table, and every reference note gets a label. Student notes
// with no counterpart are "extra"; they are reported but never lower the score. Faint
// notes are dropped first, with a separate cut-off for each side.

public enum NoteLabel: String, Codable, Sendable {
    case correct
    case octave   // the same note name, in another octave
    case wrong    // a different note was played in its place
    case missed
}

public struct RowNote: Hashable, Sendable {
    public var name: String
    public var label: NoteLabel
    public var played: String?   // what was played instead, for octave and wrong
}

/// One line of the note-by-note breakdown: a note or a chord.
public struct Row: Hashable, Sendable {
    public var refTime: Double?
    public var stuTime: Double?
    public var notes: [RowNote]
    public var extras: [String]
    public var offsetMs: Double?   // filled in by measureTiming: positive is late, negative is early
}

public struct Counts: Hashable, Sendable {
    public var correct = 0, octave = 0, wrong = 0, missed = 0, extra = 0

    mutating func add(_ label: NoteLabel) {
        switch label {
        case .correct: correct += 1
        case .octave: octave += 1
        case .wrong: wrong += 1
        case .missed: missed += 1
        }
    }
}

public struct Comparison: Sendable {
    public var score: Double          // 0 to 1
    public var counts: Counts
    public var referenceNotes: Int    // after the loudness filter
    public var studentNotes: Int
    public var reachedNote: Int       // the last reference note the student got to, counted from 1; 0 if none
    public var shift: Int             // semitones the student was above the reference; 0 if none detected
    public var octaveCountsAsCorrect: Bool
    public var rows: [Row]

    /// Reference notes that count as played correctly under the octave setting.
    public var good: Int { counts.correct + (octaveCountsAsCorrect ? counts.octave : 0) }
}

private let chordWindow = 0.05        // notes starting this close together are one chord
private let extraCost = 0.5           // cost of an unmatched student note when lining up
private let missedCost = 1.0
private let minNotesForShift = 8.0    // do not guess a transposition from fewer notes

/// One moment in a performance: a single note or a chord.
struct Event: Equatable {
    var start: Double
    var pitches: [Int]
}

func groupEvents(_ notes: [Note], minLoudness: Double) -> [Event] {
    var events: [Event] = []
    for n in notes.stablySorted(by: \.start) where n.loudness >= minLoudness {
        if let last = events.last, n.start - last.start <= chordWindow {
            events[events.count - 1].pitches.append(n.pitch)
        } else {
            events.append(Event(start: n.start, pitches: [n.pitch]))
        }
    }
    for i in events.indices { events[i].pitches.sort() }
    return events
}

/// Semitones the student is above the reference, if the whole take is transposed.
/// Only reported when clearly better than no shift, so a few wrong notes never trigger it.
func detectShift(_ ref: [Event], _ stu: [Event]) -> Int {
    func histogram(_ events: [Event]) -> [Double] {
        var h = [Double](repeating: 0, count: 12)
        for e in events { for p in e.pitches { h[p % 12] += 1 } }
        return h
    }
    let hr = histogram(ref), hs = histogram(stu)
    func flat(_ h: [Double]) -> Bool { h.allSatisfy { $0 == h[0] } }
    guard hr.reduce(0, +) >= minNotesForShift, hs.reduce(0, +) >= minNotesForShift, !flat(hr), !flat(hs) else { return 0 }

    let meanR = hr.reduce(0, +) / 12, meanS = hs.reduce(0, +) / 12
    let spread = (hr.reduce(0) { $0 + ($1 - meanR) * ($1 - meanR) } * hs.reduce(0) { $0 + ($1 - meanS) * ($1 - meanS) }).squareRoot()
    func correlation(_ shift: Int) -> Double {
        (0..<12).reduce(0.0) { $0 + (hs[($1 + shift + 12) % 12] - meanS) * (hr[$1] - meanR) } / spread
    }
    var best = -6
    for k in -6..<6 where correlation(k) > correlation(best) { best = k }
    return correlation(best) - correlation(0) > 0.1 ? best : 0
}

struct ChordPairing {
    var cost: Double
    var labels: [(pitch: Int, label: NoteLabel, played: Int?)]
    var extras: [Int]
}

/// Pair the notes of one reference chord with one student chord: exact matches first,
/// then octave matches, then whatever is left as wrong notes, closest pitch first.
func pairChord(_ ref: [Int], _ stu: [Int]) -> ChordPairing {
    var left = stu
    var labels: [(pitch: Int, label: NoteLabel, played: Int?)] = []
    var pending: [Int] = [], still: [Int] = []
    var cost = 0.0
    for p in ref {
        if let i = left.firstIndex(of: p) {
            left.remove(at: i)
            labels.append((p, .correct, p))
        } else {
            pending.append(p)
        }
    }
    for p in pending {
        if let i = left.firstIndex(where: { $0 % 12 == p % 12 }) {
            labels.append((p, .octave, left.remove(at: i)))
            cost += 0.5
        } else {
            still.append(p)
        }
    }
    for p in still {
        cost += 1
        if let i = left.indices.min(by: { abs(left[$0] - p) < abs(left[$1] - p) }) {
            labels.append((p, .wrong, left.remove(at: i)))
        } else {
            labels.append((p, .missed, nil))
        }
    }
    return ChordPairing(cost: cost + extraCost * Double(left.count), labels: labels, extras: left)
}

/// Line up two event lists. Returns pairs of indexes; nil means no counterpart.
/// Each cell of the table is the cheapest way to line up the first i reference events
/// with the first j student events; walking back from the last cell gives the pairing.
func align(_ ref: [Event], _ stu: [Event]) -> [(Int?, Int?)] {
    // The same few chords come up again and again, so each pair of chords is costed once.
    func number(_ events: [Event]) -> (ids: [Int], chords: [[Int]]) {
        var known: [[Int]: Int] = [:], chords: [[Int]] = []
        let ids = events.map { e -> Int in
            if let id = known[e.pitches] { return id }
            known[e.pitches] = chords.count
            chords.append(e.pitches)
            return chords.count - 1
        }
        return (ids, chords)
    }
    let n = ref.count, m = stu.count, width = m + 1
    let (refIDs, refChords) = number(ref), (stuIDs, stuChords) = number(stu)
    var pairCosts = [Double](repeating: -1, count: refChords.count * stuChords.count)
    let extra = stu.map { Double($0.pitches.count) * extraCost }

    var move = [UInt8](repeating: 0, count: (n + 1) * width)   // 0 diagonal, 1 up, 2 left
    var prev = [Double](repeating: 0, count: width), row = prev
    for j in 0..<m {
        prev[j + 1] = prev[j] + extra[j]
        move[j + 1] = 2
    }
    for i in 0..<n {
        let missed = Double(ref[i].pitches.count) * missedCost
        let base = (i + 1) * width, chordBase = refIDs[i] * stuChords.count
        row[0] = prev[0] + missed
        move[base] = 1
        for j in 0..<m {
            var pair = pairCosts[chordBase + stuIDs[j]]
            if pair < 0 {
                pair = pairChord(ref[i].pitches, stu[j].pitches).cost
                pairCosts[chordBase + stuIDs[j]] = pair
            }
            let diagonal = prev[j] + pair, up = prev[j + 1] + missed, left = row[j] + extra[j]
            if diagonal <= up && diagonal <= left {
                row[j + 1] = diagonal
            } else if up <= left {
                row[j + 1] = up
                move[base + j + 1] = 1
            } else {
                row[j + 1] = left
                move[base + j + 1] = 2
            }
        }
        swap(&prev, &row)
    }

    var steps: [(Int?, Int?)] = []
    var i = n, j = m
    while i > 0 || j > 0 {
        switch move[i * width + j] {
        case 0: steps.append((i - 1, j - 1)); i -= 1; j -= 1
        case 1: steps.append((i - 1, nil)); i -= 1
        default: steps.append((nil, j - 1)); j -= 1
        }
    }
    return steps.reversed()
}

public func compare(reference: [Note], student: [Note], minLoudness: Double = 0.3,
                    octaveCountsAsCorrect: Bool = true, referenceMinLoudness: Double? = nil,
                    mayBeTransposed: Bool = true) -> Comparison {
    let ref = groupEvents(reference, minLoudness: referenceMinLoudness ?? minLoudness)
    var stu = groupEvents(student, minLoudness: minLoudness)
    let shift = mayBeTransposed ? detectShift(ref, stu) : 0
    if shift != 0 {
        for i in stu.indices { stu[i].pitches = stu[i].pitches.map { $0 - shift } }
    }

    var counts = Counts(), rows: [Row] = [], reached = 0, seen = 0
    for (i, j) in align(ref, stu) {
        var row = Row(refTime: i.map { ref[$0].start }, stuTime: j.map { stu[$0].start }, notes: [], extras: [])
        if let i {
            let pairing = pairChord(ref[i].pitches, j.map { stu[$0].pitches } ?? [])
            row.notes = pairing.labels.map { l in
                RowNote(name: noteName(l.pitch), label: l.label, played: l.label == .correct ? nil : l.played.map(noteName))
            }
            row.extras = pairing.extras.map(noteName)
            seen += ref[i].pitches.count
            if j != nil { reached = seen }
        } else if let j {
            row.extras = stu[j].pitches.map(noteName)
        }
        for n in row.notes { counts.add(n.label) }
        counts.extra += row.extras.count
        rows.append(row)
    }

    let referenceNotes = ref.reduce(0) { $0 + $1.pitches.count }
    var c = Comparison(score: 0, counts: counts, referenceNotes: referenceNotes,
                       studentNotes: stu.reduce(0) { $0 + $1.pitches.count }, reachedNote: reached, shift: shift,
                       octaveCountsAsCorrect: octaveCountsAsCorrect, rows: rows)
    c.score = referenceNotes > 0 ? Double(c.good) / Double(referenceNotes) : 0
    return c
}
