import SwiftUI
import UniformTypeIdentifiers

/// "Record or choose a file", the recording in progress, or the take that is ready.
/// The sheet around it owns the recorder, so scrolling this row away cannot end a recording.
struct RecorderSlot: View {
    @Binding var draft: Draft?
    let recorder: Recorder
    @State private var choosing = false
    @State private var problem: String?

    var body: some View {
        // One stack, not a Group: a Group would hand the modifiers below to each of its rows.
        VStack(alignment: .leading, spacing: 12) {
            if recorder.isRecording {
                recording
            } else if let draft {
                ready(draft)
            } else {
                idle
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.red)
            }
        }
        .onChange(of: draft) { old, _ in old?.discard() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio, .midi]) { result in
            do {
                draft = try copy(result.get())
                problem = nil
            } catch {
                problem = "That file could not be opened. Please try another one."
            }
        }
    }

    @ViewBuilder private var idle: some View {
        Button {
            Task { await record() }
        } label: {
            Label(recorder.isStarting ? "Starting…" : "Record", systemImage: "record.circle.fill").foregroundStyle(.white).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        Button {
            choosing = true
        } label: {
            Label("Choose a file", systemImage: "folder").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(recorder.isStarting)
    }

    private var recording: some View {
        VStack(spacing: 16) {
            Text(clock(recorder.seconds))
                .font(.system(size: 52, weight: .medium, design: .rounded)).monospacedDigit()
                .accessibilityLabel("Recording, \(clock(recorder.seconds))")
            ProgressView(value: recorder.level).tint(.red).accessibilityLabel("Sound level")
            Button {
                recorder.stop()
            } label: {
                Label("Stop", systemImage: "stop.fill").foregroundStyle(.white).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private func ready(_ d: Draft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(d.name).lineLimit(1)
            if d.isMIDI {
                Text("A MIDI file. Its notes are read directly.").font(.footnote).foregroundStyle(.secondary)
            } else {
                PlayerView(url: d.url)
            }
        }
        Button("Remove", role: .destructive) { draft = nil }.buttonStyle(.borderless)
    }

    private func record() async {
        problem = nil
        recorder.onFinish = { draft = Draft(url: $0, name: "Recorded in the app") }
        do {
            try await recorder.start()
        } catch let error as UserError {
            problem = error.localizedDescription
        } catch {
            problem = "Recording could not start. Another app may be using the microphone."
        }
    }

    /// The chosen file belongs to another app and may only be open to us for a moment, so take a copy.
    private func copy(_ url: URL) throws -> Draft {
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        let mine = URL.temporaryDirectory.appending(path: UUID().uuidString + "." + url.pathExtension)
        try FileManager.default.copyItem(at: url, to: mine)
        return Draft(url: mine, name: url.lastPathComponent)
    }
}

struct PlayerView: View {
    let url: URL
    @State private var player = Player()

    var body: some View {
        HStack(spacing: 12) {
            if player.failed {
                Text("This recording cannot be played.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 34))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Slider(value: $player.position, in: 0...max(player.duration, 0.1)) { editing in
                    player.isSeeking = editing
                    if !editing { player.seek() }
                }
                .accessibilityLabel("Position")
                .accessibilityValue(clock(player.position))
                Text(clock(player.position > 0 ? player.position : player.duration))
                    .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .task(id: url) { player.load(url) }
        .onDisappear { player.pause() }
    }
}

func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return "\(s / 60):" + String(format: "%02d", s % 60)
}
