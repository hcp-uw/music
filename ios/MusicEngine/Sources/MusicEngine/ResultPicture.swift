import Foundation

// What the app needs to draw a result on top of the song: how each reference note went,
// the rough spots, and where each moment of the song is in the player's own recording.

public struct MarkedNote: Hashable, Sendable {
    public enum Mark: Sendable { case right, wrong, missed }
    public var note: Note
    public var mark: Mark
}

/// A stretch that went clearly worse than the rest of the same take.
public struct RoughSpot: Hashable, Sendable {
    public var passage: Passage
    public var score: Double
    public var wrong, missed, offBeat: Int
}

/// Translates between the time in the reference and the time in the player's recording.
/// Between two matched notes it is a straight line; outside them, both run at the same speed.
public struct TimeMap: Hashable, Sendable {
    private var ref: [Double] = [], stu: [Double] = []

    init(_ rows: [Row]) {
        let paired = rows.filter { $0.refTime != nil && $0.stuTime != nil }
        let matched = paired.filter { $0.offsetMs != nil }
        for row in matched.count >= 2 ? matched : paired where row.refTime! > ref.last ?? -1 && row.stuTime! > stu.last ?? -1 {
            ref.append(row.refTime!)
            stu.append(row.stuTime!)
        }
    }

    public func played(at time: Double) -> Double { max(0, Self.translate(time, ref, stu)) }
    public func reference(at time: Double) -> Double { max(0, Self.translate(time, stu, ref)) }

    private static func translate(_ t: Double, _ a: [Double], _ b: [Double]) -> Double {
        guard let first = a.first, let last = a.last else { return t }
        if t <= first { return b[0] + t - first }
        if t >= last { return b[b.count - 1] + t - last }
        var lo = 0, hi = a.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if a[mid] <= t { lo = mid } else { hi = mid }
        }
        return b[lo] + (t - a[lo]) / (a[hi] - a[lo]) * (b[hi] - b[lo])
    }
}

public struct ResultPicture: Sendable {
    public var notes: [MarkedNote]
    public var spots: [RoughSpot]     // in the order they come in the song
    public var tooUnlike: Bool        // too unlike the reference to say where the rough spots are
    public var times: TimeMap
}

/// `reference` must be the notes that were scored: those above the cut-off and inside the part.
func markNotes(_ reference: [Note], in c: Comparison) -> [MarkedNote] {
    let rows = c.rows.filter { $0.refTime != nil }
    var used = rows.map { _ in Set<Int>() }, i = 0
    return reference.stablySorted(by: \.start).compactMap { n in
        // Rows and notes are both in time order, and a chord's row starts at its first note.
        while i + 1 < rows.count, rows[i + 1].refTime! <= n.start { i += 1 }
        guard i < rows.count, let k = rows[i].notes.indices.first(where: { rows[i].notes[$0].name == n.name && !used[i].contains($0) }) else { return nil }
        used[i].insert(k)
        switch rows[i].notes[k].label {
        case .correct: return MarkedNote(note: n, mark: .right)
        case .octave: return MarkedNote(note: n, mark: c.octaveCountsAsCorrect ? .right : .wrong)
        case .wrong: return MarkedNote(note: n, mark: .wrong)
        case .missed: return MarkedNote(note: n, mark: .missed)
        }
    }
}

func picture(reference: [Note], passages: [Passage], result r: ScoreResult, settings: ScoreSettings) -> ResultPicture {
    let notes = markNotes(reference, in: r.comparison)
    let hardest = passages.isEmpty ? .noneStandsOut : hardestPassages(passages, in: [r], settings: settings)
    var spots: [RoughSpot] = []
    if case .found(let list) = hardest {
        spots = list.map { hard in
            let inside = notes.filter { hard.passage.contains($0.note.start) }
            let offBeat = r.comparison.rows.filter { row in
                row.refTime.map(hard.passage.contains) ?? false && abs(row.offsetMs ?? 0) > 1000 * r.timing.tolerance
            }
            return RoughSpot(passage: hard.passage, score: hard.score, wrong: inside.filter { $0.mark == .wrong }.count,
                             missed: inside.filter { $0.mark == .missed }.count, offBeat: offBeat.count)
        }
        .sorted { $0.passage.start < $1.passage.start }
    }
    return ResultPicture(notes: notes, spots: spots, tooUnlike: hardest == .tooUnlike, times: TimeMap(r.comparison.rows))
}
