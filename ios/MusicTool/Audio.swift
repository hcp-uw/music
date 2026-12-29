import Accessibility
import AVFoundation
import MusicEngine
import Observation
import UIKit

/// Records the microphone to an M4A file, without the voice processing that ruins piano sound.
@Observable
final class Recorder: NSObject {
    private(set) var isRecording = false
    private(set) var isStarting = false
    private(set) var count: Int?     // 3, 2, 1 while counting down
    private(set) var seconds = 0.0
    private(set) var level = 0.0     // 0 to 1, for the meter
    /// Called with the finished file when a recording ends, and whether something like a phone call ended it.
    @ObservationIgnored var onFinish: ((URL, _ interrupted: Bool) -> Void)?

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var skipped = false
    @ObservationIgnored private var lead = 0.0       // recorded before the countdown was over
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var interruptions: Task<Void, Never>?

    /// Start now instead of waiting for the countdown.
    func skipCountdown() { skipped = true }

    /// A recording that is still running is thrown away first.
    func start(countingDown: Bool) async throws {
        guard !isStarting else { return }
        isStarting = true
        if isRecording { discard() }
        cancelled = false
        skipped = false
        defer {
            isStarting = false
            count = nil
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            throw UserError("The app is not allowed to use the microphone. You can change that in the Settings app, or choose a file instead.")
        }
        Player.stopAll()
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        let r = try await Self.open(url, withTicks: countingDown)
        if countingDown { await countDown(r) }
        if cancelled {   // the screen was closed while the microphone was starting
            r.stop()
            try? FileManager.default.removeItem(at: url)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        guard r.isRecording || r.record() else {
            try? FileManager.default.removeItem(at: url)
            throw UserError("Recording could not start. Please try again.")
        }
        lead = r.currentTime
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
                if kind == AVAudioSession.InterruptionType.began.rawValue { self?.stop(interrupted: true) }
            }
        }
    }

    /// 3, 2, 1 with a tick on each. The recording itself begins just after the last tick has died
    /// away, so a first note played a little early is not lost.
    private func countDown(_ r: AVAudioRecorder) async {
        let tick = try? await AVAudioPlayer(contentsOf: Sounds.shared.tick())
        tick?.prepareToPlay()
        for n in [3, 2, 1] where !skipped && !cancelled {
            count = n
            AccessibilityNotification.Announcement("\(n)").post()
            tick?.currentTime = 0
            tick?.play()
            if n == 1 {
                await wait(0.3)
                if !skipped, !cancelled { r.record() }
                await wait(0.7)
            } else {
                await wait(1)
            }
        }
        tick?.stop()
    }

    private func wait(_ seconds: Double) async {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end, !skipped, !cancelled { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// Switching the microphone on can take a moment, so it happens away from the main thread.
    /// Ticks need a session that can also play, through the speaker and never through a headset's
    /// poor microphone.
    @concurrent private nonisolated static func open(_ url: URL, withTicks: Bool) async throws -> sending AVAudioRecorder {
        let session = AVAudioSession.sharedInstance()
        if withTicks {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        } else {
            try session.setCategory(.record, mode: .measurement)
        }
        try session.setActive(true)
        let r = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000,
        ])
        r.isMeteringEnabled = true
        guard r.prepareToRecord() else { throw UserError("Recording could not start. Please try again.") }
        return r
    }

    /// Stop and hand over what was recorded.
    func stop(interrupted: Bool = false) {
        guard let url = finish() else { return }
        onFinish?(url, interrupted)
    }

    /// Stop and throw the recording away.
    func discard() {
        cancelled = true
        guard let url = finish() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func tick() {
        guard let recorder, isRecording else { return }
        seconds = max(0, recorder.currentTime - lead)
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

/// Plays one file, or a stretch of it, once or over and over. Starting one player stops any other.
@Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    private static weak var current: Player?

    private(set) var isPlaying = false
    private(set) var duration = 0.0
    private(set) var failed = false
    var position = 0.0               // from the start of the stretch, like duration
    var loops = false
    var speed = 1.0 { didSet { player?.rate = Float(speed) } }   // the pitch stays the same
    @ObservationIgnored var isSeeking = false   // while the slider is held, playback must not move it

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var from = 0.0          // where the stretch starts in the file
    @ObservationIgnored private var range: Passage?     // play only this much of the stretch; nil plays all of it
    @ObservationIgnored private var ticking: Task<Void, Never>?

    static func stopAll() { current?.pause() }

    func load(_ sound: Sound) { load(sound.url, stretch: sound.music) }

    func load(_ url: URL, stretch: Passage? = nil) {
        pause()
        if player?.url != url {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.delegate = self
            player?.enableRate = true
            player?.rate = Float(speed)
            failed = player == nil
        }
        let length = player?.duration ?? 0
        from = min(max(0, stretch?.start ?? 0), length)
        duration = min(stretch?.end ?? length, length) - from
        position = 0
        range = nil
        seek()
    }

    /// Play or pause. With a range, only that much is played, from where it was paused if that is inside.
    func toggle(in range: Passage? = nil) {
        if isPlaying { return pause() }
        if let range, !(range.contains(position) && position < range.end - 0.05) { return play(from: range.start, in: range) }
        self.range = range
        play()
    }

    func play(from start: Double, in range: Passage? = nil) {
        self.range = range
        position = min(max(0, start), duration)
        seek()
        if !isPlaying { play() }
    }

    func seek() { player?.currentTime = from + position }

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
                try? await Task.sleep(for: .milliseconds(30))
                self?.tick()
            }
        }
    }

    private func tick() {
        guard let player, isPlaying else { return }
        if !player.isPlaying {
            // The end of the file, or else a phone call.
            if position >= duration - 0.3 { reachedEnd() } else { pause() }
        } else if player.currentTime >= from + min(range?.end ?? duration, duration) {
            reachedEnd()
        } else if !isSeeking {
            position = max(0, player.currentTime - from)
        }
    }

    private func reachedEnd() {
        position = range?.start ?? 0
        seek()
        if loops { player?.play() } else { pause() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if self.isPlaying { self.reachedEnd() }
        }
    }
}
