import MusicEngine
import SwiftData
import SwiftUI

/// One song: how it is going, every attempt, its parts, and the reference recording.
struct ProjectView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    let project: Project
    @Binding var path: NavigationPath
    @State private var results: [UUID: ScoreResult] = [:]
    @State private var hardest: HardestPassages?     // nil while it is being worked out
    @State private var tab = Tab.attempts
    @State private var recording: RecordRequest?
    @State private var trimming = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var deleting = false
    @State private var doomed: Attempt?
    @State private var doomedPart: Part?

    private enum Tab: String, CaseIterable { case attempts = "Attempts", parts = "Parts" }

    var body: some View {
        if project.modelContext == nil {
            Color.clear   // just deleted; this screen is on its way out
        } else {
            content
        }
    }

    private var content: some View {
        let attempts = project.newestFirst, parts = project.partsInOrder
        return List {
            if let reference = project.reference { Section { ReferenceRow(reference: reference) } }
            ScoreOverTime(attempts: attempts, results: results)
            if attempts.isEmpty && parts.isEmpty {
                ContentUnavailableView("No attempts yet", systemImage: "music.note",
                                       description: Text("Tap Record and play the piece. When you stop, you will see how it compares to the reference recording."))
                    .listRowBackground(Color.clear)
            }
            if !attempts.isEmpty || !parts.isEmpty {
                Section {
                    Picker("Show", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                switch tab {
                case .attempts: attemptList(attempts)
                case .parts:
                    suggestions(hasAttempts: !attempts.isEmpty)
                    partList(parts)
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
        .task(id: ScoringWork(recordings: (attempts + parts.compactMap(\.newestFirst.first)).compactMap { $0.recording?.id }, settings: settings.score)) {
            await score(attempts, parts)
        }
        .safeAreaInset(edge: .bottom) {
            RecordBar(title: "Record") {
                recording = RecordRequest(startsNow: true)
            } more: {
                Button("Practise a part…", systemImage: "repeat") { trimming = true }
                Button("Use a file…", systemImage: "folder") { recording = RecordRequest() }
            }
        }
        .sheet(item: $recording) { NewAttemptView(project: project, request: $0) { path.append($0) } }
        .sheet(isPresented: $trimming) {
            if let reference = project.reference {
                TrimmerView(reference: reference, initial: hard.first, spots: hard) { path.append(PartLink(project: project, passage: $0)) }
            }
        }
        .renameAlert("Rename song", isPresented: $renaming, text: $newTitle) {
            let title = Library.cleanTitle(newTitle)
            if !title.isEmpty { project.title = title }   // an empty title keeps the old one
            try? context.save()
        }
        .alert("Delete this song?", isPresented: $deleting) {
            Button("Delete", role: .destructive) {
                dismiss()
                Library.delete(project, in: context)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its reference recording and all its attempts are deleted too. This cannot be undone.")
        }
        .deleteAttemptAlert($doomed) { Library.delete($0, in: context) }
        .alert("Delete “\(doomedPart?.displayTitle ?? "")”?", isPresented: .init(get: { doomedPart != nil }, set: { if !$0 { doomedPart = nil } }), presenting: doomedPart) { part in
            Button("Delete", role: .destructive) { Library.delete(part, in: context) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("All its takes are deleted too. The reference recording is kept. This cannot be undone.")
        }
    }

    private func score(_ attempts: [Attempt], _ parts: [Part]) async {
        guard let reference = project.reference?.take else { return }
        let current = settings.score, whole = attempts.compactMap { $0.recording?.take }
        let latest = parts.compactMap { part in part.newestFirst.first?.recording.map { (take: $0.take, passage: part.passage) } }
        for take in whole {
            let r = await Library.scorer.result(reference: reference, student: take, settings: current)
            if Task.isCancelled { return }
            results[take.id] = r
        }
        let found = await Library.scorer.hardest(reference: reference, takes: whole, settings: current)
        if Task.isCancelled { return }
        hardest = found
        for (take, passage) in latest {
            let r = await Library.scorer.result(reference: reference, student: take, settings: current, passage: passage)
            if Task.isCancelled { return }
            results[take.id] = r
        }
    }

    private var hard: [Passage] {
        if case .found(let list) = hardest { list.map(\.passage) } else { [] }
    }

    private func result(_ attempt: Attempt) -> ScoreResult? { attempt.recording.flatMap { results[$0.id] } }

    private func attemptList(_ attempts: [Attempt]) -> some View {
        Section {
            ForEach(attempts) { attempt in
                NavigationLink(value: attempt) { AttemptRow(attempt: attempt, result: result(attempt)) }
                    .swipeActions { Button("Delete", systemImage: "trash") { doomed = attempt }.tint(.red) }
            }
            if attempts.isEmpty { Text("No attempts at the whole song yet").foregroundStyle(.secondary) }
        }
    }

    private func suggestions(hasAttempts: Bool) -> some View {
        Section {
            if !hasAttempts {
                Text("Play the whole song once and the hardest parts will show up here.").foregroundStyle(.secondary)
            } else {
                switch hardest {
                case nil: ProgressView().frame(maxWidth: .infinity)
                case .noneStandsOut: Text("No part went clearly worse than the rest.").foregroundStyle(.secondary)
                case .tooUnlike: Text("Your recent attempts are too different from the reference recording to tell which parts are hardest.").foregroundStyle(.secondary)
                case .found(let list):
                    ForEach(Array(list.enumerated()), id: \.element.passage) { i, hard in
                        NavigationLink(value: PartLink(project: project, passage: hard.passage)) {
                            partRow(i == 0 ? "Hardest part" : "Hard part", hard.passage, detail: nil, score: hard.score)
                        }
                    }
                }
            }
        } header: {
            Text("Suggested")
        } footer: {
            if hasAttempts, case .found(let list) = hardest {
                Text("These went worse than the rest of the song in your recent attempts. The song as a whole averages \(percent(list[0].usual)).")
            }
        }
    }

    private func partList(_ parts: [Part]) -> some View {
        Section("Your parts") {
            ForEach(parts) { part in
                let count = part.takes?.count ?? 0
                NavigationLink(value: PartLink(project: project, passage: part.passage)) {
                    partRow(part.displayTitle, part.title.isEmpty ? nil : part.passage, detail: count == 0 ? "No takes" : "\(count) take\(count == 1 ? "" : "s")",
                            score: part.newestFirst.first.flatMap(result)?.score)
                }
                .swipeActions { Button("Delete", systemImage: "trash") { doomedPart = part }.tint(.red) }
            }
            if parts.isEmpty { Text("Parts you practise show up here.").foregroundStyle(.secondary) }
            Button("Choose a part…", systemImage: "plus") { trimming = true }
        }
    }

    private func partRow(_ name: String, _ passage: Passage?, detail: String?, score: Double?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text([passage?.times, detail].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let score { Text(percent(score)).font(.title3.weight(.semibold)).monospacedDigit() }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Listening to the reference: one line until it is played, then with a slider.
private struct ReferenceRow: View {
    let reference: Recording
    @State private var player = Player()

    var body: some View {
        if player.failed {
            title("This recording cannot be played")
        } else {
            HStack(spacing: 12) {
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 38))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(player.isPlaying ? "Pause the reference" : "Play the reference")
                if player.isPlaying || player.position > 0 {
                    Slider(value: $player.position, in: 0...max(player.duration, 0.1)) { editing in
                        player.isSeeking = editing
                        if !editing { player.seek() }
                    }
                    .accessibilityLabel("Position")
                    .accessibilityValue(clock(player.position))
                    Text(clock(player.position)).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    title("\(reference.isMIDI ? "MIDI file, played by the app" : "Reference recording") · \(clock(reference.audioLength))")
                }
            }
            .task(id: reference.id) { player.load(await reference.sound) }
            .onDisappear { player.pause() }
        }
    }

    private func title(_ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(player.failed ? "Reference: \(reference.name)" : "Listen to the song").font(.headline).lineLimit(1)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
