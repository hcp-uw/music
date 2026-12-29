import Foundation

// Finding the parts of a song the player finds hardest, and cutting out one part to
// practise. This is only in the app; the Python project has no counterpart.

/// A stretch of the reference, in the same seconds as its notes. A note belongs to it if
/// it starts at or after `start` and before `end`.
public struct Passage: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var length: Double { end - start }
    public func contains(_ time: Double) -> Bool { time >= start && time < end }
}

private let shortest = 5.0, longest = 15.0, ideal = 10.0   // seconds in a passage the app makes itself

/// The moments a part can start or end: the start of every note or chord, and the end of the song.
/// Cutting only there never splits a chord.
public func cutPoints(_ reference: [Note], minLoudness: Double) -> [Double] {
    let starts = groupEvents(reference, minLoudness: minLoudness).map(\.start)
    guard let last = starts.last else { return [] }
    let end = reference.filter { $0.loudness >= minLoudness }.map(\.end).max()!
    return starts + [max(end, last + 0.1)]
}

/// Split the song into passages of 5 to 15 seconds, each cut made at the longest wait
/// between notes that is within reach. A silence longer than that stays in one passage.
public func splitIntoPassages(_ reference: [Note], minLoudness: Double) -> [Passage] {
    let cuts = cutPoints(reference, minLoudness: minLoudness)
    guard cuts.count >= 2 else { return [] }
    let end = cuts.last!
    var passages: [Passage] = [], from = 0
    while end - cuts[from] > longest {
        let start = cuts[from]
        let inReach = (from + 1..<cuts.count - 1).filter {
            cuts[$0] - start >= shortest && cuts[$0] - start <= longest && end - cuts[$0] >= shortest
        }
        // Waits are compared in tenths of a second, so that among even notes the cut lands near 10 seconds.
        func rank(_ i: Int) -> (Double, Double) {
            ((10 * (cuts[i] - cuts[i - 1])).rounded(), -abs(cuts[i] - start - ideal))
        }
        guard let cut = inReach.max(by: { rank($0) < rank($1) })
                ?? (from + 1..<cuts.count - 1).first(where: { cuts[$0] - start > longest }) else { break }
        passages.append(Passage(start: start, end: cuts[cut]))
        from = cut
    }
    return passages + [Passage(start: cuts[from], end: end)]
}

struct PassageScore {
    var score: Double
    var likeness: Double   // the score with every metric on, whatever the settings: how much it resembles the reference
    var notes: Int         // reference notes it was judged on
}

/// How one passage went within a take of the whole song, by the same rules as the final score.
/// Nil if it holds too few notes to judge.
func score(_ p: Passage, in r: ScoreResult, settings: ScoreSettings) -> PassageScore? {
    var counts = Counts(), onTime = 0, tempo: [Double] = [], measured = 0
    for row in r.comparison.rows {
        guard let time = row.refTime else { continue }
        let inside = p.contains(time)
        if inside { for n in row.notes { counts.add(n.label) } }
        guard let off = row.offsetMs else { continue }
        if inside {
            if abs(off) <= 1000 * r.timing.tolerance { onTime += 1 }
            tempo.append(tempoScore(r.timing.localTempo[measured]))
        }
        measured += 1   // localTempo has one entry for every row with an offset, in order
    }
    let total = counts.correct + counts.octave + counts.wrong + counts.missed
    guard total >= minNotesToJudge else { return nil }
    let good = counts.correct + (r.comparison.octaveCountsAsCorrect ? counts.octave : 0)
    let enough = tempo.count >= minTimingPoints
    func combined(_ s: ScoreSettings) -> Double {
        combine(notes: Double(good) / Double(total), rhythm: enough ? Double(onTime) / Double(tempo.count) : nil,
                tempo: enough ? tempo.reduce(0, +) / Double(tempo.count) : nil, s).score
    }
    return PassageScore(score: combined(settings), likeness: combined(ScoreSettings()), notes: total)
}

private let minNotesToJudge = 8

/// The passages from the first to the last one that was played, for takes that start late or
/// stop early. Stray notes get lined up with stretches that were never played: in trials
/// up to 47% of the notes there had a counterpart, against 79% or more in a passage that
/// was played, however badly. A passage left out in the middle is within the range.
func playedRange(_ passages: [Passage], in r: ScoreResult) -> Range<Int> {
    let played = passages.indices.filter { i in
        let here = r.comparison.rows.filter { $0.refTime.map(passages[i].contains) ?? false }
        return !here.isEmpty && Double(here.filter { $0.stuTime != nil }.count) >= 0.6 * Double(here.count)
    }
    guard let first = played.first, let last = played.last else { return 0..<0 }
    return first..<last + 1
}

public struct HardPassage: Hashable, Sendable {
    public var passage: Passage
    public var score: Double       // average over the takes looked at
    public var usual: Double       // the average of all passages in those takes
}

public enum HardestPassages: Hashable, Sendable {
    case found([HardPassage])      // worst first
    case noneStandsOut
    case tooUnlike                 // most of the takes are too unlike the reference to tell its parts apart
}

private let takesLookedAt = 5      // the most recent ones, so that old mistakes are forgotten
private let leastGap = 0.05        // how far under the player's usual level a passage must be at the very least
private let leastLikeness = 0.5    // a different piece of music altogether reaches up to 0.37

/// The passages that went clearly worse than the rest. `takes` are results for the whole
/// song, newest first.
///
/// The fewer notes a passage has been judged on, the more its score moves by chance, so the
/// gap it needs grows with the uncertainty of a share measured on that many notes. A passage
/// must also be weak in more than half of the takes that reached it.
public func hardestPassages(_ passages: [Passage], in takes: [ScoreResult], settings: ScoreSettings, limit: Int = 3) -> HardestPassages {
    var scores: [[Double]] = passages.map { _ in [] }, gaps = scores, notes = passages.map { _ in 0 }
    let recent = takes.prefix(takesLookedAt)
    var usable = 0
    for take in recent {
        let range = playedRange(passages, in: take)
        let each = passages.indices.map { range.contains($0) ? score(passages[$0], in: take, settings: settings) : nil }
        let known = each.compactMap { $0 }
        guard !known.isEmpty, known.reduce(0, { $0 + $1.likeness }) >= leastLikeness * Double(known.count) else { continue }
        usable += 1
        guard known.count >= 3 else { continue }   // nothing to stand out from
        let usual = known.reduce(0) { $0 + $1.score } / Double(known.count)
        for (i, s) in each.enumerated() {
            guard let s else { continue }
            scores[i].append(s.score)
            gaps[i].append(usual - s.score)
            notes[i] += s.notes
        }
    }
    guard usable * 2 >= recent.count else { return .tooUnlike }
    let found = passages.indices.compactMap { i -> HardPassage? in
        guard !gaps[i].isEmpty else { return nil }
        let n = Double(gaps[i].count)
        let score = scores[i].reduce(0, +) / n, gap = gaps[i].reduce(0, +) / n
        let uncertainty = (score * (1 - score) / Double(notes[i])).squareRoot()
        guard gap >= max(leastGap, 1.5 * uncertainty), Double(gaps[i].filter { $0 >= leastGap }.count) > n / 2 else { return nil }
        return HardPassage(passage: passages[i], score: score, usual: score + gap)
    }
    .sorted { $0.usual - $0.score > $1.usual - $1.score }
    return found.isEmpty ? .noneStandsOut : .found(Array(found.prefix(limit)))
}
