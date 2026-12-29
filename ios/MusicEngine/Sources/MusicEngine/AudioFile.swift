import AVFoundation

/// Mono samples in memory.
struct Audio {
    var samples: [Float]
    var rate: Double
    var length: Double { Double(samples.count) / rate }

    /// Read any file iOS can decode and mix it down to one channel.
    init(contentsOf url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        rate = file.processingFormat.sampleRate
        samples = []
        samples.reserveCapacity(Int(max(0, file.length)))
        let channels = Int(file.processingFormat.channelCount)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 16) else { throw TranscriptionError.unreadable }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            for i in 0..<Int(buffer.frameLength) {
                var sum: Float = 0
                for c in 0..<channels { sum += data[c][i] }
                samples.append(sum / Float(channels))
            }
        }
    }

    init(samples: [Float], rate: Double) {
        self.samples = samples
        self.rate = rate
    }

    func resampled(to newRate: Double) throws -> Audio {
        if rate == newRate || samples.isEmpty { return self }
        guard let from = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let to = AVAudioFormat(standardFormatWithSampleRate: newRate, channels: 1),
              let converter = AVAudioConverter(from: from, to: to),
              let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 1 << 16)
        else { throw TranscriptionError.unreadable }
        // The "mastering" algorithm takes 40 times longer for a difference of -64 dB.
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Normal
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }

        let wanted = Int((Double(samples.count) * newRate / rate).rounded(.up))
        var result: [Float] = []
        result.reserveCapacity(wanted)
        var given = false
        while true {
            var problem: NSError?
            let status = converter.convert(to: output, error: &problem) { _, state in
                state.pointee = given ? .endOfStream : .haveData
                defer { given = true }
                return given ? nil : input
            }
            if let problem { throw problem }
            result.append(contentsOf: UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
            if status == .endOfStream || output.frameLength == 0 { break }
        }
        // The converter may stop a few samples short or long of the exact length.
        result = Array(result.prefix(wanted)) + [Float](repeating: 0, count: max(0, wanted - result.count))
        return Audio(samples: result, rate: newRate)
    }

    // Silence detection, ported from transcription.py. Loudness is measured in short
    // frames; a frame counts as sound when it is clearly above the recording's own noise.
    private static let frame = 0.05, hop = 0.025   // seconds
    private static let minRun = 4                  // loud frames in a row needed to count as sound
    private static let startMargin = 0.25          // seconds kept before the first sound
    private static let endMargin = 2.0             // and after the last, so a fading chord survives

    /// Start and end, in seconds, of the part that is not silence. Everything if no sound is found.
    func findSound() -> (start: Double, end: Double) {
        let size = Int(rate * Self.frame), step = Int(rate * Self.hop)
        guard samples.count >= size, size > 0, step > 0 else { return (0, length) }
        var energy = [0.0]
        energy.reserveCapacity(samples.count + 1)
        for s in samples { energy.append(energy.last! + Double(s) * Double(s)) }
        let db = stride(from: 0, through: samples.count - size, by: step).map { i in
            20 * log10((max(0, energy[i + size] - energy[i]) / Double(size)).squareRoot() + 1e-9)
        }
        let loudest = db.max()!
        let heard = db.filter { $0 > -90 }.sorted()   // exact zeros say nothing about the noise floor
        let place = 0.05 * Double(max(0, heard.count - 1)), below = Int(place)
        let floor = heard.isEmpty ? loudest
            : heard[below] + (place - Double(below)) * (heard[min(below + 1, heard.count - 1)] - heard[below])
        let threshold = min(floor + 10, loudest - 10)

        var run = 0, first: Int?, last = 0
        for (i, level) in db.enumerated() {
            run = level > threshold ? run + 1 : 0
            if run >= Self.minRun {
                first = first ?? i - Self.minRun + 1
                last = i
            }
        }
        guard let first else { return (0, length) }
        return (max(0, Double(first) * Self.hop - Self.startMargin),
                min(length, Double(last) * Self.hop + Self.frame + Self.endMargin))
    }
}
