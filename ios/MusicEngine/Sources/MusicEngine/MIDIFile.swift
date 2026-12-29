import Foundation

/// Reads the notes out of a standard MIDI file. Drums (channel 10) are left out.
enum MIDIFile {
    private struct Reader {
        let bytes: [UInt8]
        var at = 0
        var end: Int

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
            end = bytes.count
        }

        mutating func byte() throws -> UInt8 {
            guard at < end else { throw TranscriptionError.unreadable }
            defer { at += 1 }
            return bytes[at]
        }
        mutating func number(_ count: Int) throws -> Int {
            var n = 0
            for _ in 0..<count { n = n << 8 | Int(try byte()) }
            return n
        }
        mutating func variableLength() throws -> Int {
            var n = 0
            for _ in 0..<4 {
                let b = try byte()
                n = n << 7 | Int(b & 0x7F)
                if b < 0x80 { return n }
            }
            throw TranscriptionError.unreadable
        }
        mutating func skip(_ count: Int) throws {
            guard at + count <= end else { throw TranscriptionError.unreadable }
            at += count
        }
    }

    static func notes(in data: Data) throws -> [Note] {
        var r = Reader([UInt8](data))
        guard try r.number(4) == 0x4D54_6864 else { throw TranscriptionError.unreadable }   // "MThd"
        let headerLength = try r.number(4)
        let headerStart = r.at
        _ = try r.number(2)
        _ = try r.number(2)
        let division = try r.number(2)
        guard division > 0, headerLength >= 6 else { throw TranscriptionError.unreadable }
        r.at = headerStart
        try r.skip(headerLength)

        var tempos: [(tick: Int, microseconds: Int)] = []
        var played: [(start: Int, end: Int, pitch: Int, velocity: Int)] = []
        while r.at + 8 <= r.bytes.count {
            let isTrack = try r.number(4) == 0x4D54_726B   // "MTrk"
            let length = try r.number(4)
            let next = min(r.bytes.count, r.at + length)
            if isTrack {
                r.end = next
                try readTrack(&r, &tempos, &played)
                r.end = r.bytes.count
            }
            r.at = next
        }

        let seconds = clock(division: division, tempos: tempos)
        return played.map { Note(start: seconds($0.start), end: seconds($0.end), pitch: $0.pitch, loudness: Double($0.velocity) / 127) }
            .stablySorted(by: \.start)
    }

    private static func readTrack(_ r: inout Reader, _ tempos: inout [(tick: Int, microseconds: Int)],
                                  _ played: inout [(start: Int, end: Int, pitch: Int, velocity: Int)]) throws {
        var tick = 0, status: UInt8 = 0
        var open: [Int: [(tick: Int, velocity: Int)]] = [:]   // by channel and key
        while r.at < r.end {
            tick += try r.variableLength()
            var first = try r.byte()
            if first == 0xFF {
                let kind = try r.byte(), length = try r.variableLength()
                if kind == 0x51 && length == 3 {
                    tempos.append((tick, try r.number(3)))
                } else {
                    try r.skip(length)
                }
                if kind == 0x2F { break }
                continue
            }
            if first == 0xF0 || first == 0xF7 {
                try r.skip(try r.variableLength())
                continue
            }
            if first >= 0x80 {
                status = first
                first = try r.byte()
            }   // otherwise the previous status carries on, and this byte is already data
            let channel = Int(status & 0x0F), pitch = Int(first & 0x7F)
            switch status & 0xF0 {
            case 0x80, 0x90:
                let velocity = Int(try r.byte() & 0x7F), key = channel << 8 | pitch
                if status & 0xF0 == 0x90 && velocity > 0 {
                    open[key, default: []].append((tick, velocity))
                } else {
                    // Everything held on this key ends, except a note that started at this very moment.
                    let held = open[key] ?? []
                    if channel != 9 {
                        for n in held where n.tick != tick { played.append((n.tick, tick, pitch, n.velocity)) }
                    }
                    let struckNow = held.filter { $0.tick == tick }
                    open[key] = struckNow.count < held.count ? struckNow : nil
                }
            case 0xA0, 0xB0, 0xE0: _ = try r.byte()
            case 0xC0, 0xD0: break
            default: throw TranscriptionError.unreadable
            }
        }
    }

    /// Converts ticks to seconds through the file's tempo changes.
    private static func clock(division: Int, tempos: [(tick: Int, microseconds: Int)]) -> (Int) -> Double {
        if division & 0x8000 != 0 {   // ticks are fractions of a film frame; tempo does not apply
            let perSecond = Double((256 - (division >> 8)) * (division & 0xFF))
            return { Double($0) / perSecond }
        }
        var points: [(tick: Int, seconds: Double, perTick: Double)] = [(0, 0, 0.5 / Double(division))]
        for t in tempos.enumerated().sorted(by: { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }).map(\.element) {
            let last = points.last!
            points.append((t.tick, last.seconds + Double(t.tick - last.tick) * last.perTick,
                           Double(t.microseconds) / 1_000_000 / Double(division)))
        }
        return { tick in
            let p = points.last { $0.tick <= tick }!
            return p.seconds + Double(tick - p.tick) * p.perTick
        }
    }
}
