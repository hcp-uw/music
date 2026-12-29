import Foundation

// User settings and the final score. Ported from scoring.py in the music project.
// The final score is the plain average of the metrics the user has chosen to count.

public struct ScoreSettings: Codable, Hashable, Sendable {
    public var includeNotes = true
    public var includeRhythm = true
    public var includeTempo = true
    public var rhythmToleranceMs = 150       // how far from its local line a note may be and still count as on time
    public var minLoudness = 0.3             // the student's notes fainter than this are ignored
    public var referenceMinLoudness = 0.4    // reference notes fainter than this are not scored
    public var octaveOK = true               // a right note in the wrong octave counts as correct

    public init() {}

    public var rhythmTolerance: Double { Double(rhythmToleranceMs) / 1000 }
}

private let tempoFree = 5.0     // percent off the reference tempo that still gets full marks
private let tempoZero = 50.0    // percent off at which the tempo score reaches zero

public func tempoScore(_ percent: Double) -> Double {
    min(1, max(0, 1 - (abs(percent) - tempoFree) / (tempoZero - tempoFree)))
}

/// The speed around each matched note scored on its own, then averaged, so a take that
/// starts too slow and ends too fast loses points for both halves.
public func tempoScore(over t: Timing) -> Double? {
    guard let whole = t.tempoPercent else { return nil }
    if t.localTempo.isEmpty { return tempoScore(whole) }
    return t.localTempo.reduce(0) { $0 + tempoScore($1) } / Double(t.localTempo.count)
}

public struct ScorePart: Hashable, Sendable, Identifiable {
    public enum Metric: String, Sendable { case notes = "Notes", rhythm = "Rhythm", tempo = "Tempo" }
    public var metric: Metric
    public var score: Double?    // nil when it could not be measured
    public var included: Bool    // the user asked for it to count
    public var counted: Bool     // it went into the average
    public var id: Metric { metric }
}

/// One attempt scored against its reference with one set of settings.
public struct ScoreResult: Sendable {
    public var comparison: Comparison
    public var timing: Timing
    public var score: Double
    public var parts: [ScorePart]    // notes, rhythm, tempo, in that order
    public var fellBack: Bool        // nothing usable was chosen, so this is the note score

    public func part(_ metric: ScorePart.Metric) -> ScorePart { parts.first { $0.metric == metric }! }
}

/// Compare two takes and work out the final score.
///
/// Loudness in a MIDI file is how hard a key was pressed, not how surely the note was
/// heard, so the cut-offs do not apply to a side that came from one.
public func scoreTake(reference: [Note], student: [Note], settings s: ScoreSettings,
                      referenceIsMIDI: Bool = false, studentIsMIDI: Bool = false) -> ScoreResult {
    var c = compare(reference: reference, student: student, minLoudness: studentIsMIDI ? 0 : s.minLoudness,
                    octaveCountsAsCorrect: s.octaveOK, referenceMinLoudness: referenceIsMIDI ? 0 : s.referenceMinLoudness)
    let t = measureTiming(&c, tolerance: s.rhythmTolerance)
    var parts = [
        ScorePart(metric: .notes, score: c.score, included: s.includeNotes, counted: false),
        ScorePart(metric: .rhythm, score: t.rhythmScore, included: s.includeRhythm, counted: false),
        ScorePart(metric: .tempo, score: tempoScore(over: t), included: s.includeTempo, counted: false),
    ]
    for i in parts.indices { parts[i].counted = parts[i].included && parts[i].score != nil }
    let used = parts.filter(\.counted).compactMap(\.score)
    if used.isEmpty {
        parts[0].counted = true
        return ScoreResult(comparison: c, timing: t, score: c.score, parts: parts, fellBack: true)
    }
    return ScoreResult(comparison: c, timing: t, score: used.reduce(0, +) / Double(used.count), parts: parts, fellBack: false)
}
