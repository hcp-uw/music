import Foundation

public struct Note: Codable, Hashable, Sendable {
    public var start: Double      // seconds from the first sound in the recording
    public var end: Double
    public var pitch: Int         // MIDI number, 60 is middle C
    public var loudness: Double   // 0 to 1: how clearly the note was detected, or how hard the key was pressed in a MIDI file

    public init(start: Double, end: Double, pitch: Int, loudness: Double) {
        self.start = start
        self.end = end
        self.pitch = pitch
        self.loudness = loudness
    }

    public var name: String { noteName(pitch) }
    public var length: Double { end - start }
}

public func noteName(_ pitch: Int) -> String {
    let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    let semitone = ((pitch % 12) + 12) % 12
    return "\(names[semitone])\((pitch - semitone) / 12 - 1)"
}

extension Array {
    /// Sorted by a number, keeping the original order of equal elements.
    func stablySorted(by key: (Element) -> Double) -> [Element] {
        enumerated()
            .map { (offset: $0.offset, key: key($0.element), element: $0.element) }
            .sorted { ($0.key, $0.offset) < ($1.key, $1.offset) }
            .map(\.element)
    }
}

func median(_ values: [Double]) -> Double {
    let v = values.sorted()
    let mid = v.count / 2
    return v.count % 2 == 1 ? v[mid] : (v[mid - 1] + v[mid]) / 2
}
