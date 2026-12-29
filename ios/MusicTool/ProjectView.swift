import MusicEngine
import SwiftData
import SwiftUI

/// One song: how it is going, every attempt, and the reference recording.
struct ProjectView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    let project: Project
    @Binding var path: NavigationPath
    @State private var results: [UUID: ScoreResult] = [:]
    @State private var adding = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var deleting = false
    @State private var doomed: Attempt?

    private struct Work: Equatable {
        var recordings: [UUID]
        var settings: ScoreSettings
    }

    var body: some View {
        if project.modelContext == nil {
            Color.clear   // just deleted; this screen is on its way out
        } else {
            content
        }
    }

    private var content: some View {
        let attempts = project.newestFirst
        return List {
            if !attempts.isEmpty { overview(attempts) }
            Section {
                Button { adding = true } label: {
                    Label(attempts.isEmpty ? "Record your first attempt" : "New attempt", systemImage: "mic.fill")
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            } footer: {
                if attempts.isEmpty { Text("Play the piece, then see how it compares to the reference recording.") }
            }
            if !attempts.isEmpty {
                Section("Attempts") {
                    ForEach(attempts) { attempt in
                        NavigationLink(value: attempt) { row(attempt) }
                            .swipeActions { Button("Delete", systemImage: "trash") { doomed = attempt }.tint(.red) }
                    }
                }
            }
            if let reference = project.reference {
                Section("Reference recording") {
                    Text(reference.name).lineLimit(1)
                    if reference.isMIDI {
                        Text("A MIDI file, so there is nothing to play.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        PlayerView(url: reference.url)
                    }
                }
            }
        }
        .navigationTitle(project.title)
        .toolbar {
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Rename", systemImage: "pencil") {
                    newTitle = project.title
                    renaming = true
                }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
            }
        }
        .task(id: Work(recordings: attempts.compactMap { $0.recording?.id }, settings: settings.score)) { await score(attempts) }
        .sheet(isPresented: $adding) { NewAttemptView(project: project) { path.append($0) } }
        .renameAlert("Rename project", isPresented: $renaming, text: $newTitle) {
            let title = Library.cleanTitle(newTitle)
            if !title.isEmpty { project.title = title }   // an empty title keeps the old one
            try? context.save()
        }
        .alert("Delete this project?", isPresented: $deleting) {
            Button("Delete", role: .destructive) {
                dismiss()
                Library.delete(project, in: context)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its reference recording and all its attempts are deleted too. This cannot be undone.")
        }
        .alert("Delete “\(doomed?.title ?? "")”?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { attempt in
            Button("Delete", role: .destructive) { Library.delete(attempt, in: context) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its recording is deleted too. This cannot be undone.")
        }
    }

    private func score(_ attempts: [Attempt]) async {
        guard let reference = project.reference?.take else { return }
        let current = settings.score
        for take in attempts.compactMap({ $0.recording?.take }) {
            let r = await Library.scorer.result(reference: reference, student: take, settings: current)
            if Task.isCancelled { return }
            results[take.id] = r
        }
    }

    private func result(_ attempt: Attempt) -> ScoreResult? { attempt.recording.flatMap { results[$0.id] } }

    private func row(_ attempt: Attempt) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(attempt.title).font(.headline)
                Text(attempt.createdAt.short).font(.subheadline).foregroundStyle(.secondary)
                if let r = result(attempt), !r.fellBack {
                    Text(r.parts.filter(\.counted).map { "\($0.metric.rawValue.lowercased()) \(percent($0.score ?? 0))" }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let r = result(attempt) {
                Text(percent(r.score)).font(.title3.weight(.semibold)).monospacedDigit()
            } else {
                ProgressView()
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Latest, best and improvement (latest minus first), in the whole percents shown on
    /// the page so that the sums add up.
    @ViewBuilder private func overview(_ attempts: [Attempt]) -> some View {
        let scores = attempts.compactMap { a in result(a).map { (attempt: a, score: Int((100 * $0.score).rounded(.toNearestOrEven))) } }
        if scores.count == attempts.count, let latest = scores.first, let first = scores.last,
           let best = scores.max(by: { $0.score < $1.score }) {
            Section {
                HStack(alignment: .top) {
                    let isBest = latest.score == best.score
                    figure("Latest score", "\(latest.score)%", isBest && scores.count > 1 ? "your best" : latest.attempt.title)
                    if !isBest { figure("Best score", "\(best.score)%", best.attempt.title) }
                    if scores.count > 1 {
                        let change = latest.score - first.score
                        figure("Improvement", (change > 0 ? "+" : "") + "\(change)", "since \(first.attempt.title)", good: change > 0)
                    }
                }
            }
        }
    }

    private func figure(_ label: String, _ value: String, _ note: String, good: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title.weight(.bold)).monospacedDigit().foregroundStyle(good ? Color.green : .primary)
            Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct NewAttemptView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let project: Project
    var onCreate: (Attempt) -> Void
    @State private var draft: Draft?
    @State private var recorder = Recorder()
    @State private var saver = Saver()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    RecorderSlot(draft: $draft, recorder: recorder)
                } footer: {
                    Text("Put the phone close to the piano. Silence before and after you play is removed.")
                }
                .disabled(saver.isBusy)
                SavingRow(text: "Listening to your recording…", saver: saver)
            }
            .navigationTitle("New attempt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        saver.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Compare", action: compare).disabled(draft == nil || recorder.isRecording || saver.isBusy)
                }
            }
        }
        .onChange(of: draft) { saver.problem = nil }
        .onDisappear {
            recorder.discard()
            draft?.discard()
        }
        .interactiveDismissDisabled(recorder.isRecording || saver.isBusy || draft != nil)
    }

    private func compare() {
        guard let draft else { return }
        saver.run { progress in
            let attempt = try await Library.addAttempt(draft, to: project, in: context, progress: progress)
            dismiss()
            onCreate(attempt)
        }
    }
}
