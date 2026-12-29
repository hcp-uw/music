import Foundation

// Tempo and rhythm, measured from the pairing that Comparison.swift produces.
// Ported from timing.py in the music project, which explains the reasoning in full.
//
// Each matched note is judged against a short line through the matched notes around it
// (about 4 seconds of the reference). How far it is from that line is the rhythm; the
// slope of the line is the speed at that moment.

public struct Timing: Sendable {
    public var tolerance: Double
    public var matched: Int                 // matched notes and chords with a timing
    public var tempoPercent: Double?        // whole take: +12 is 12% slower than the reference, -8 is 8% faster
    public var rhythmScore: Double?         // share of matched events within the tolerance
    public var withinTolerance = 0
    public var typicalErrorMs: Double?
    public var usedForLine = 0
    public var localTempo: [Double] = []    // speed around each matched event, as tempoPercent
    public var tempoStartPercent: Double?   // typical speed over the first quarter of the take
    public var tempoEndPercent: Double?     // and over the last quarter
}

public let minTimingPoints = 4              // fewer matched notes than this and timing is not reported
private let window = 4.0                    // seconds of the reference each short line covers
private let minWindowPoints = 6             // a sparse passage widens the window until it holds this many other notes
private let driftShare = 0.25
private let driftWorthSaying = 5.0          // percent

/// Straight line stu = slope * ref + offset, ignoring stray points.
private func fitLine(_ ref: [Double], _ stu: [Double], tolerance: Double) -> (slope: Double, kept: Int) {
    var keep = Array(ref.indices), slope = 1.0
    for _ in 0..<3 {
        let count = Double(keep.count)
        let mx = keep.reduce(0) { $0 + ref[$1] } / count, my = keep.reduce(0) { $0 + stu[$1] } / count
        let sxx = keep.reduce(0) { $0 + (ref[$1] - mx) * (ref[$1] - mx) }
        let sxy = keep.reduce(0) { $0 + (ref[$1] - mx) * (stu[$1] - my) }
        slope = sxy / sxx
        let offset = my - slope * mx
        let distance = ref.indices.map { abs(stu[$0] - (slope * ref[$0] + offset)) }
        let cutoff = max(3 * median(keep.map { distance[$0] }), tolerance)
        let newKeep = ref.indices.filter { distance[$0] <= cutoff }
        if newKeep.count < minTimingPoints || newKeep == keep { break }
        keep = newKeep
    }
    return (slope, keep.count)
}

/// Line through a handful of points that a few stray ones cannot tilt: the slope is the
/// median of the slopes between every pair of points.
private func localLine(_ ref: ArraySlice<Double>, _ stu: ArraySlice<Double>, without skip: Int) -> (slope: Double, offset: Double) {
    let points = ref.indices.filter { $0 != skip }
    var slopes: [Double] = []
    slopes.reserveCapacity(points.count * (points.count - 1) / 2)
    for (n, a) in points.enumerated() {
        for b in points[(n + 1)...] where ref[b] > ref[a] {
            slopes.append((stu[b] - stu[a]) / (ref[b] - ref[a]))
        }
    }
    let slope = median(slopes)
    return (slope, median(points.map { stu[$0] - slope * ref[$0] }))
}

/// The range of notes that note i is judged against (it includes i itself).
private func neighbours(_ ref: [Double], _ i: Int) -> Range<Int> {
    var lo = i, hi = i + 1
    while lo > 0 && ref[lo - 1] >= ref[i] - window / 2 { lo -= 1 }
    while hi < ref.count && ref[hi] <= ref[i] + window / 2 { hi += 1 }
    while hi - lo - 1 < minWindowPoints && (lo > 0 || hi < ref.count) {
        if hi == ref.count || (lo > 0 && ref[i] - ref[lo - 1] <= ref[hi] - ref[i]) {
            lo -= 1
        } else {
            hi += 1
        }
    }
    return lo..<hi
}

/// Fill in each row's offsetMs and return the tempo and rhythm figures.
public func measureTiming(_ c: inout Comparison, tolerance: Double = 0.15) -> Timing {
    let rows = c.rows.indices.filter { i in
        let r = c.rows[i]
        return r.refTime != nil && r.stuTime != nil && r.notes.contains { $0.label == .correct || $0.label == .octave }
    }
    var t = Timing(tolerance: tolerance, matched: rows.count)
    guard rows.count >= minTimingPoints else { return t }

    let ref = rows.map { c.rows[$0].refTime! }, stu = rows.map { c.rows[$0].stuTime! }
    var off: [Double] = []
    for i in ref.indices {
        let near = neighbours(ref, i)
        let line = localLine(ref[near], stu[near], without: i)
        off.append(stu[i] - (line.slope * ref[i] + line.offset))
        t.localTempo.append(100 * (line.slope - 1))
        c.rows[rows[i]].offsetMs = 1000 * off[i]
    }

    let whole = fitLine(ref, stu, tolerance: tolerance)
    let edge = max(1, Int((driftShare * Double(rows.count)).rounded(.toNearestOrEven)))
    t.tempoPercent = 100 * (whole.slope - 1)
    t.usedForLine = whole.kept
    t.withinTolerance = off.filter { abs($0) <= tolerance }.count
    t.rhythmScore = Double(t.withinTolerance) / Double(rows.count)
    t.typicalErrorMs = 1000 * median(off.map(abs))
    t.tempoStartPercent = median(Array(t.localTempo.prefix(edge)))
    t.tempoEndPercent = median(Array(t.localTempo.suffix(edge)))
    return t
}

private func whole(_ x: Double) -> String { String(format: "%.0f", abs(x)) }

public func describeTempo(_ percent: Double?) -> String {
    guard let percent else { return "not enough matched notes to tell" }
    if abs(percent) < 2 { return "same tempo as the reference" }
    return "\(whole(percent))% \(percent > 0 ? "slower" : "faster") than the reference"
}

/// A sentence about speeding up or slowing down over the take, or nil if there is nothing to say.
public func describeDrift(_ t: Timing) -> String? {
    guard let start = t.tempoStartPercent, let end = t.tempoEndPercent, abs(end - start) >= driftWorthSaying else { return nil }
    func at(_ p: Double) -> String {
        abs(p) < 2 ? "the reference's tempo" : "\(whole(p))% \(p > 0 ? "slower" : "faster")"
    }
    return "You \(end > start ? "slowed down" : "sped up") against the reference: from \(at(start)) at the start to \(at(end)) by the end."
}
