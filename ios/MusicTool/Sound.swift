import Accelerate
import AVFoundation
import MusicEngine

/// Something the app can play: a file, and where the music is in it.
nonisolated struct Sound: Sendable {
    var url: URL
    var music: Passage
}

/// How loud the music is from moment to moment, for drawing it like a voice memo.
nonisolated struct Waveform: Sendable {
    static let perSecond = 50.0
    var levels: [Float]              // 0 to 1, from the start of the music

    /// The loudest moment between two times.
    func level(from: Double, to: Double) -> Double {
        let a = max(0, Int(from * Self.perSecond)), b = min(levels.count, max(a + 1, Int((to * Self.perSecond).rounded(.up))))
        return a < b ? Double(levels[a..<b].max() ?? 0) : 0
    }

    /// The same sound laid out on the clock of the reference, so that it fits the picture of the song.
    func onReferenceClock(_ times: TimeMap, length: Double) -> Waveform {
        let step = 1 / Self.perSecond
        return Waveform(levels: (0..<max(0, Int(length / step))).map { i in
            let t = Double(i) * step
            return Float(level(from: times.played(at: t), to: times.played(at: t + step)))
        })
    }
}

extension Recording {
    var sound: Sound {
        get async { await Sounds.shared.sound(file: url, music: music, midiNotes: isMIDI ? notes : nil) }
    }
}

/// Makes the sound of MIDI files, which hold only a list of notes, and measures waveforms.
/// An actor, so the work happens once and never on the main thread.
actor Sounds {
    static let shared = Sounds()
    private var waveforms: [URL: Waveform] = [:]
    private static let rate = 22050.0

    /// Made sounds can be made again at any time, so they go where iOS may clear them.
    nonisolated static func madeFile(for name: String) -> URL { URL.cachesDirectory.appending(path: name + ".wav") }

    func sound(file: URL, music: Passage, midiNotes: [Note]?) -> Sound {
        guard let midiNotes else { return Sound(url: file, music: music) }
        let made = Self.madeFile(for: file.lastPathComponent)
        if !FileManager.default.fileExists(atPath: made.path) {
            do { try Self.write(Self.play(midiNotes), to: made) } catch { return Sound(url: file, music: music) }   // the player will say it cannot be played
        }
        return Sound(url: made, music: music)
    }

    /// Empty if the file cannot be read.
    func waveform(of sound: Sound) -> Waveform {
        if let known = waveforms[sound.url] { return known }
        let w = (try? Self.measure(sound)) ?? Waveform(levels: [])
        waveforms[sound.url] = w
        return w
    }

    private static func measure(_ sound: Sound) throws -> Waveform {
        let file = try AVAudioFile(forReading: sound.url), format = file.processingFormat
        let size = Int(format.sampleRate / Waveform.perSecond)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size * 500)) else { throw UserError("Out of memory") }
        file.framePosition = min(file.length, AVAudioFramePosition(sound.music.start * format.sampleRate))
        let wanted = Int((sound.music.length * Waveform.perSecond).rounded(.up))
        var levels: [Float] = []
        while file.framePosition < file.length, levels.count < wanted {
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            for at in stride(from: 0, to: Int(buffer.frameLength), by: size) {
                var loudest: Float = 0
                for c in 0..<Int(format.channelCount) {
                    var peak: Float = 0
                    vDSP_maxmgv(data[c] + at, 1, &peak, vDSP_Length(min(size, Int(buffer.frameLength) - at)))
                    loudest = max(loudest, peak)
                }
                levels.append(loudest)
            }
        }
        // Against the loudest moment, with the quiet ones lifted a little so they can be seen.
        let top = max(levels.max() ?? 0, 0.001)
        return Waveform(levels: levels.prefix(wanted).map { pow($0 / top, 0.7) })
    }

    // MARK: Making sound

    private static let longest = 6.0, release = 0.15   // seconds

    /// A plain piano-like sound: a few overtones that die away, the high ones first.
    private static func play(_ notes: [Note]) throws -> AVAudioPCMBuffer {
        let end = (notes.map(\.end).max() ?? 0) + release
        let buffer = try silence(end + 0.1)
        let out = buffer.floatChannelData![0], total = Int(buffer.frameLength)
        for (pitch, same) in Dictionary(grouping: notes, by: \.pitch) {
            let held = min(longest, same.map(\.length).max()! + release)
            let tone = tone(pitch, seconds: held)
            for n in same {
                let start = max(0, Int(n.start * rate)), fade = Int(release * rate)
                let count = min(tone.count, Int((n.length + release) * rate), total - start)
                guard count > fade else { continue }
                var volume = Float(0.15 + 0.85 * n.loudness)
                vDSP_vsma(tone, 1, &volume, out + start, 1, out + start, 1, vDSP_Length(count - fade))
                var down = -volume / Float(fade)
                var ramp = [Float](repeating: 0, count: fade)
                vDSP_vramp(&volume, &down, &ramp, 1, vDSP_Length(fade))
                let tail = count - fade
                tone.withUnsafeBufferPointer { t in
                    vDSP_vma(t.baseAddress! + tail, 1, ramp, 1, out + start + tail, 1, out + start + tail, 1, vDSP_Length(fade))
                }
            }
        }
        var peak: Float = 0
        vDSP_maxmgv(out, 1, &peak, vDSP_Length(total))
        var gain = 0.8 / max(peak, 0.001)
        vDSP_vsmul(out, 1, &gain, out, 1, vDSP_Length(total))
        return buffer
    }

    private static func tone(_ pitch: Int, seconds: Double) -> [Float] {
        let count = max(1, Int(seconds * rate)), hz = 440 * pow(2, Double(pitch - 69) / 12)
        var sum = [Double](repeating: 0, count: count)
        for h in 1...8 where hz * Double(h) < rate * 0.45 {
            // Low strings ring longer than high ones.
            let fades = 1.6 * pow(2, Double(60 - pitch) / 24) / (1 + 0.35 * Double(h - 1))
            let phases = vDSP.ramp(withInitialValue: 0, increment: 2 * Double.pi * hz * Double(h) / rate, count: count)
            let decay = vForce.exp(vDSP.ramp(withInitialValue: 0, increment: -1 / (fades * rate), count: count))
            sum = vDSP.add(sum, vDSP.multiply(pow(Double(h), -1.4), vDSP.multiply(vForce.sin(phases), decay)))
        }
        for i in 0..<min(count, Int(0.004 * rate)) { sum[i] *= Double(i) / (0.004 * rate) }   // no click at the start
        return vDSP.doubleToFloat(sum)
    }

    /// The countdown's tick: a short knock without a pitch, so it could not be mistaken for a note.
    func tick() throws -> URL {
        let url = Self.madeFile(for: "tick")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let buffer = try Self.silence(0.08)
        let out = buffer.floatChannelData![0]
        for i in 0..<Int(buffer.frameLength) { out[i] = Float.random(in: -0.7...0.7) * exp(-Float(i) / Float(0.006 * Self.rate)) }
        try Self.write(buffer, to: url)
        return url
    }

    private static func silence(_ seconds: Double) throws -> AVAudioPCMBuffer {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate)) else { throw UserError("Out of memory") }
        buffer.frameLength = buffer.frameCapacity
        vDSP_vclr(buffer.floatChannelData![0], 1, vDSP_Length(buffer.frameLength))
        return buffer
    }

    /// Written under another name first, so a file that was cut short is never played.
    private static func write(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        let draft = URL.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        do {
            let file = try AVAudioFile(forWriting: draft, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ])
            try file.write(from: buffer)
        }   // letting go of the file finishes writing it
        try FileManager.default.moveItem(at: draft, to: url)
    }
}
