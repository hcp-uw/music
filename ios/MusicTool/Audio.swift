import AVFoundation
import Observation
import UIKit

/// Records the microphone to an M4A file, without the voice processing that ruins piano sound.
@Observable
final class Recorder: NSObject {
    private(set) var isRecording = false
    private(set) var isStarting = false
    private(set) var seconds = 0.0
    private(set) var level = 0.0     // 0 to 1, for the meter
    /// Called with the finished file when a recording ends, including when a phone call ends it.
    @ObservationIgnored var onFinish: ((URL) -> Void)?

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var interruptions: Task<Void, Never>?

    func start() async throws {
        guard !isRecording, !isStarting else { return }
        isStarting = true
        cancelled = false
        defer { isStarting = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            throw UserError("The app is not allowed to use the microphone. You can change that in the Settings app, or choose a file instead.")
        }
        Player.stopAll()
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        let r = try await Self.open(url)
        if cancelled {   // the screen was closed while the microphone was starting
            r.stop()
            try? FileManager.default.removeItem(at: url)
            return
        }
        recorder = r
        isRecording = true
        seconds = 0
        UIApplication.shared.isIdleTimerDisabled = true

        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.tick()
            }
        }
        interruptions = Task { [weak self] in
            for await n in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) {
                let kind = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if kind == AVAudioSession.InterruptionType.began.rawValue { self?.stop() }
            }
        }
    }

    /// Switching the microphone on can take a moment, so it happens away from the main thread.
    @concurrent private nonisolated static func open(_ url: URL) async throws -> sending AVAudioRecorder {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let r = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000,
        ])
        r.isMeteringEnabled = true
        guard r.record() else { throw UserError("Recording could not start. Please try again.") }
        return r
    }

    /// Stop and hand over what was recorded.
    func stop() {
        guard let url = finish() else { return }
        onFinish?(url)
    }

    /// Stop and throw the recording away.
    func discard() {
        cancelled = true
        guard let url = finish() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func tick() {
        guard let recorder, isRecording else { return }
        seconds = recorder.currentTime
        recorder.updateMeters()
        level = min(1, max(0, 1 + Double(recorder.averagePower(forChannel: 0)) / 60))
    }

    private func finish() -> URL? {
        guard let recorder, isRecording else { return nil }
        recorder.stop()
        ticking?.cancel()
        interruptions?.cancel()
        self.recorder = nil
        isRecording = false
        level = 0
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return recorder.url
    }
}

/// Plays one file. Starting one player stops any other.
@Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    private static weak var current: Player?

    private(set) var isPlaying = false
    private(set) var duration = 0.0
    private(set) var failed = false
    var position = 0.0
    @ObservationIgnored var isSeeking = false   // while the slider is held, playback must not move it

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticking: Task<Void, Never>?

    static func stopAll() { current?.pause() }

    func load(_ url: URL) {
        pause()
        player = try? AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        failed = player == nil
        duration = player?.duration ?? 0
        position = 0
    }

    func toggle() { isPlaying ? pause() : play() }

    func seek() { player?.currentTime = position }

    func pause() {
        player?.pause()
        ticking?.cancel()
        isPlaying = false
    }

    private func play() {
        guard let player else { return }
        if Self.current !== self { Self.stopAll() }
        Self.current = self
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        isPlaying = player.play()
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.tick()
            }
        }
    }

    private func tick() {
        guard let player, isPlaying else { return }
        if !player.isPlaying {
            pause()   // a phone call did this
        } else if !isSeeking {
            position = player.currentTime
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.pause()
            self.position = 0
        }
    }
}
