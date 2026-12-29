import MusicEngine
import SwiftData
import SwiftUI

/// What a tap on a record button asks for.
struct RecordRequest: Identifiable {
    var id = UUID()
    var passage: Passage?            // nil is the whole song
    var startsNow = false            // start recording at once, without choosing anything first
}

/// The button that is always within reach at the bottom of a screen, with less common choices beside it.
struct RecordBar<More: View>: View {
    let title: String
    let record: () -> Void
    @ViewBuilder let more: More

    var body: some View {
        HStack(spacing: 12) {
            Button(action: record) {
                Label(title, systemImage: "record.circle.fill").foregroundStyle(.white).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Menu { more } label: {
                Image(systemName: "ellipsis").frame(height: 22)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("More ways to record")
        }
        .controlSize(.large)
        .padding(.horizontal).padding(.vertical, 10)
        .background(.bar)
    }
}

/// Recording or choosing an attempt at the whole song, or a take of one part of it.
/// It is compared as soon as it is there.
struct NewAttemptView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    let project: Project
    let request: RecordRequest
    var onCreate: (Attempt) -> Void
    @State private var justAPart: Bool
    @State private var chosen: Passage?
    @State private var custom: Passage?
    @State private var trimming = false
    @State private var suggested: [HardPassage] = []
    @State private var draft: Draft?
    @State private var recorder = Recorder()
    @State private var saver = Saver()
    @State private var opening: Bool     // the microphone is about to start, so there is nothing to choose

    init(project: Project, request: RecordRequest, onCreate: @escaping (Attempt) -> Void) {
        self.project = project
        self.request = request
        self.onCreate = onCreate
        _justAPart = State(initialValue: request.passage != nil)
        _chosen = State(initialValue: request.passage)
        _opening = State(initialValue: request.startsNow)
    }

    private var isRecording: Bool { recorder.isRecording || recorder.isStarting }
    private var subject: String {
        guard justAPart, let chosen else { return "The whole song" }
        let name = project.part(at: chosen)?.title ?? ""
        return name.isEmpty ? "Part \(chosen.times)" : "\(name), \(chosen.times)"
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isRecording, !saver.isBusy, !opening {
                    Section {
                        Picker("What to play", selection: $justAPart) {
                            Text("Whole song").tag(false)
                            Text("A part").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                    if justAPart { PartPicker(project: project, suggested: suggested, custom: custom, chosen: $chosen) { trimming = true } }
                }
                Section {
                    if !saver.isBusy {
                        RecorderSlot(draft: $draft, recorder: recorder, playing: subject, startsNow: request.startsNow && opening)
                    }
                    SavingRow(text: "Listening to your recording…", saver: saver)
                } footer: {
                    if saver.isBusy {
                    } else if justAPart {
                        Text(chosen == nil ? "Choose a part first." : "Play only this part. Its score does not count toward the song's scores.")
                    } else {
                        Text("Put the phone close to the piano. Silence before and after you play is removed.")
                    }
                }
                .disabled(justAPart && chosen == nil)
            }
            .navigationTitle(isRecording || opening ? "Recording" : "New attempt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        saver.cancel()
                        dismiss()
                    }
                }
                if draft != nil, !saver.isBusy {     // only when it was interrupted or could not be compared
                    ToolbarItem(placement: .confirmationAction) { Button("Compare", action: compare).disabled(justAPart && chosen == nil) }
                }
            }
        }
        .sheet(isPresented: $trimming) {
            if let reference = project.reference {
                TrimmerView(reference: reference, initial: chosen, spots: suggested.map(\.passage)) {
                    custom = $0
                    chosen = $0
                }
            }
        }
        .task {
            guard let reference = project.reference?.take else { return }
            let takes = project.newestFirst.compactMap { $0.recording?.take }
            if case .found(let list) = await Library.scorer.hardest(reference: reference, takes: takes, settings: settings.score) { suggested = list }
            if chosen == nil { chosen = suggested.first?.passage ?? project.partsInOrder.first?.passage }
        }
        .onChange(of: isRecording) { if !isRecording { opening = false } }
        .onChange(of: draft) {
            saver.problem = nil
            if let draft, !draft.wasInterrupted { compare() }
        }
        .onDisappear {
            recorder.discard()
            draft?.discard()
        }
        .interactiveDismissDisabled(isRecording || saver.isBusy || draft != nil)
    }

    private func compare() {
        guard let draft else { return }
        let passage = justAPart ? chosen : nil
        saver.run { progress in
            let attempt = try await Library.addAttempt(draft, to: project, passage: passage, in: context, progress: progress)
            dismiss()
            onCreate(attempt)
        }
    }
}
