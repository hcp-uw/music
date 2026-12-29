import CoreML
import Foundation

public enum TranscriptionError: LocalizedError {
    case unreadable
    case model

    public var errorDescription: String? {
        switch self {
        case .unreadable: "This file could not be read. It may be damaged, or not a real recording."
        case .model: "The note-finding model could not be run."
        }
    }
}

public struct Transcription: Sendable {
    public var notes: [Note]
    public var isMIDI: Bool
    public var secondsTaken: Double
    public var audioLength: Double     // seconds actually transcribed, after trimming
    public var silenceStart: Double    // seconds of silence removed from the beginning
    public var silenceEnd: Double
}

/// Turns a recording into notes with the Basic Pitch model. An actor, so one recording is
/// worked on at a time and never on the main thread.
public actor Transcriber {
    public static let midiExtensions: Set<String> = ["mid", "midi"]

    private let modelURL: URL
    private var model: MLModel?

    /// modelURL is the compiled model (.mlmodelc). It is loaded on first use and then kept.
    public init(modelURL: URL) {
        self.modelURL = modelURL
    }

    /// Silence at both ends is removed first, so note times count from the first sound.
    /// A MIDI file has its notes read directly.
    public func transcribe(_ url: URL, progress: (@Sendable (Double) -> Void)? = nil) throws -> Transcription {
        if Self.midiExtensions.contains(url.pathExtension.lowercased()) {
            let notes = try MIDIFile.notes(in: Data(contentsOf: url))
            return Transcription(notes: notes, isMIDI: true, secondsTaken: 0, audioLength: notes.map(\.end).max() ?? 0,
                                 silenceStart: 0, silenceEnd: 0)
        }
        let began = Date()
        let audio = try Audio(contentsOf: url)
        guard !audio.samples.isEmpty else { throw TranscriptionError.unreadable }
        let sound = audio.findSound()
        let kept = audio.samples[Int(sound.start * audio.rate)..<min(audio.samples.count, Int(sound.end * audio.rate))]
        let ready = try Audio(samples: Array(kept), rate: audio.rate).resampled(to: Double(BasicPitch.sampleRate))
        let notes = BasicPitch.findNotes(in: try activations(for: ready.samples, progress: progress))
        return Transcription(notes: notes, isMIDI: false, secondsTaken: Date().timeIntervalSince(began),
                             audioLength: sound.end - sound.start, silenceStart: sound.start, silenceEnd: audio.length - sound.end)
    }

    /// Run the model on overlapping two-second windows and join the middles together.
    private func activations(for samples: [Float], progress: (@Sendable (Double) -> Void)?) throws -> Activations {
        let model = try loadModel()
        let keys = Activations.keys, size = BasicPitch.windowSamples
        let padded = [Float](repeating: 0, count: BasicPitch.overlapFrames * BasicPitch.hop / 2) + samples
        let trim = BasicPitch.overlapFrames / 2
        let middle = trim * keys..<(BasicPitch.windowFrames - trim) * keys
        var result = Activations()
        let input = try MLMultiArray(shape: [1, NSNumber(value: size), 1], dataType: .float32)

        for start in stride(from: 0, to: padded.count, by: BasicPitch.windowStep) {
            try Task.checkCancellation()
            try autoreleasepool {
                let count = min(size, padded.count - start)
                input.withUnsafeMutableBufferPointer(ofType: Float.self) { window, _ in
                    for i in 0..<count { window[i] = padded[start + i] }
                    for i in count..<size { window[i] = 0 }
                }
                let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input_2": input]))
                guard let frames = output.featureValue(for: "Identity_1")?.multiArrayValue,
                      let onsets = output.featureValue(for: "Identity_2")?.multiArrayValue else { throw TranscriptionError.model }
                result.frames += MLShapedArray<Float>(converting: frames).scalars[middle]
                result.onsets += MLShapedArray<Float>(converting: onsets).scalars[middle]
            }
            progress?(min(1, Double(start + size) / Double(padded.count)))
        }
        let frameCount = Int(Double(samples.count) * (Double(BasicPitch.framesPerSecond) / Double(BasicPitch.sampleRate)))
        result.frames = Array(result.frames.prefix(frameCount * keys))
        result.onsets = Array(result.onsets.prefix(frameCount * keys))
        return result
    }

    private func loadModel() throws -> MLModel {
        if let model { return model }
        let c = MLModelConfiguration()
        c.computeUnits = .cpuOnly   // as on the website; it also keeps working while the screen is locked
        let loaded = try MLModel(contentsOf: modelURL, configuration: c)
        model = loaded
        return loaded
    }
}
