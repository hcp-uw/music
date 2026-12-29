//
// Derived from Basic Pitch (note_creation.py and inference.py), rewritten in Swift.
// Copyright 2022 Spotify AB. Licensed under the Apache License, Version 2.0:
// http://www.apache.org/licenses/LICENSE-2.0
//
import Foundation

/// What the model says about every instant (row) and piano key (column), 0 to 1.
struct Activations {
    static let keys = 88
    var frames: [Float] = []    // how likely each key is sounding
    var onsets: [Float] = []    // how likely a note is starting
    var count: Int { frames.count / Self.keys }
}

enum BasicPitch {
    static let sampleRate = 22050
    static let hop = 256                               // samples per model frame
    static let framesPerSecond = sampleRate / hop      // 86, rounded down as in Basic Pitch
    static let windowFrames = framesPerSecond * 2
    static let windowSamples = sampleRate * 2 - hop
    static let overlapFrames = 30
    static let windowStep = windowSamples - overlapFrames * hop

    static let onsetThreshold = 0.5
    static let frameThreshold = 0.3
    static let minNoteFrames = 11                      // about 128 ms
    static let energyTolerance = 11                    // frames a note may dip below the threshold and carry on
    static let lowestPitch = 21

    /// Seconds from the start for a frame number. The correction per window is Basic Pitch's own.
    static func time(ofFrame n: Int) -> Double {
        let frame = Double(hop) / Double(sampleRate)
        let windowOffset = frame * (Double(windowFrames) - Double(windowSamples) / Double(hop)) + 0.0018
        return Double(n) * frame - windowOffset * Double(n / windowFrames)
    }

    /// Onset strengths, raised where the sounding strength jumps up between frames.
    static func inferredOnsets(_ a: Activations) -> [Double] {
        let keys = Activations.keys
        var jump = [Double](repeating: 0, count: a.frames.count)
        var biggestJump = 0.0
        for i in stride(from: 2 * keys, to: max(a.frames.count, 2 * keys), by: 1) {
            let now = Double(a.frames[i])
            let d = max(0, min(now - Double(a.frames[i - keys]), now - Double(a.frames[i - 2 * keys])))
            jump[i] = d
            biggestJump = max(biggestJump, d)
        }
        guard biggestJump > 0 else { return a.onsets.map(Double.init) }
        let biggestOnset = Double(a.onsets.max() ?? 0)
        return a.onsets.indices.map { max(Double(a.onsets[$0]), biggestOnset * jump[$0] / biggestJump) }
    }

    /// Decide where each note begins and ends.
    static func findNotes(in a: Activations) -> [Note] {
        let keys = Activations.keys, n = a.count
        guard n > 2 else { return [] }
        let onsets = inferredOnsets(a)
        var energy = a.frames     // what no note has claimed yet
        var found: [(start: Int, end: Int, key: Int)] = []

        func isQuiet(_ i: Int, _ key: Int) -> Bool { Double(energy[i * keys + key]) < frameThreshold }
        func claim(_ i: Int, _ key: Int) {   // a note also uses up the two keys next to it
            energy[i * keys + key] = 0
            if key < keys - 1 { energy[i * keys + key + 1] = 0 }
            if key > 0 { energy[i * keys + key - 1] = 0 }
        }

        // First, notes with a clear start: peaks in the onsets, from the end of the recording backwards.
        for start in stride(from: n - 2, through: 1, by: -1) {
            for key in stride(from: keys - 1, through: 0, by: -1) {
                let o = onsets[start * keys + key]
                guard o >= onsetThreshold, o > onsets[(start - 1) * keys + key], o > onsets[(start + 1) * keys + key] else { continue }
                var i = start + 1, quiet = 0
                while i < n - 1 && quiet < energyTolerance {
                    quiet = isQuiet(i, key) ? quiet + 1 : 0
                    i += 1
                }
                i -= quiet
                if i - start <= minNoteFrames { continue }
                for f in start..<i { claim(f, key) }
                found.append((start, i, key))
            }
        }

        // Then, notes without one: grow outwards from the strongest energy left. Energy only
        // ever drops to zero, so one sorted pass visits the same peaks as searching for the
        // maximum again after every note, which is what Basic Pitch does.
        let peaks = energy.indices.filter { Double(energy[$0]) > frameThreshold }
            .sorted { (energy[$0], $1) > (energy[$1], $0) }
        for peak in peaks where energy[peak] > 0 {
            let middle = peak / keys, key = peak % keys
            energy[peak] = 0
            var i = middle + 1, quiet = 0
            while i < n - 1 && quiet < energyTolerance {
                quiet = isQuiet(i, key) ? quiet + 1 : 0
                claim(i, key)
                i += 1
            }
            let end = i - 1 - quiet
            i = middle - 1
            quiet = 0
            while i > 0 && quiet < energyTolerance {
                quiet = isQuiet(i, key) ? quiet + 1 : 0
                claim(i, key)
                i -= 1
            }
            let start = i + 1 + quiet
            if end - start > minNoteFrames { found.append((start, end, key)) }
        }

        return found.map { note in
            let sum = (note.start..<note.end).reduce(0.0) { $0 + Double(a.frames[$1 * keys + note.key]) }
            return Note(start: time(ofFrame: note.start), end: time(ofFrame: note.end), pitch: note.key + lowestPitch,
                        loudness: sum / Double(note.end - note.start))
        }.stablySorted(by: \.start)
    }
}
