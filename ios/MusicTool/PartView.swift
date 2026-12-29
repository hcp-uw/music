import MusicEngine
import SwiftData
import SwiftUI

/// Where to go when a part is tapped. The part may not be saved yet: a suggested one is
/// saved with its first take.
struct PartLink: Hashable {
    var project: Project
    var passage: Passage
}

/// One part of the song: listen to it, practise it, and see its takes.
struct PartView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    let project: Project
    let passage: Passage
    @Binding var path: NavigationPath
    @State private var results: [UUID: ScoreResult] = [:]
    @State private var hard: HardPassage?
    @State private var notes: [PictureNote] = []
    @State private var wave: Waveform?
    @State private var player = Player()
    @State private var recording: RecordRequest?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var deleting = false
    @State private var doomed: Attempt?

    var body: some View {
        if project.modelContext == nil {
            Color.clear   // just deleted; this screen is on its way out
        } else {
            content
        }
    }

    private var content: some View {
        let part = project.part(at: passage), takes = part?.newestFirst ?? []
        return List {
            if project.reference != nil {
                Section {
                    PartPlayer(notes: notes, wave: wave, passage: passage, player: player, forPractice: true)
                } header: {
                    Text("Reference, \(passage.times)")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Tap the picture to play from there.")
                        if let hard {
                            Text("You scored \(percent(hard.score)) here in your recent attempts at the whole song, against \(percent(hard.usual)) on average.")
                        }
                    }
                }
            }
            ScoreOverTime(attempts: takes, results: results)
            Section {
                ForEach(takes) { take in
                    NavigationLink(value: take) { AttemptRow(attempt: take, result: take.recording.flatMap { results[$0.id] }) }
                        .swipeActions { Button("Delete", systemImage: "trash") { doomed = take }.tint(.red) }
                }
                if takes.isEmpty { Text("No takes yet").foregroundStyle(.secondary) }
            } header: {
                Text("Takes")
            } footer: {
                Text("Takes of a part do not count toward the song's scores.")
            }
        }
        .navigationTitle(part?.displayTitle ?? passage.times)
        .toolbar {
            if let part {
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Rename", systemImage: "pencil") {
                        newTitle = part.title
                        renaming = true
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
                }
            }
        }
        .task(id: ScoringWork(recordings: takes.compactMap { $0.recording?.id }, settings: settings.score)) { await score(takes) }
        .task(id: passage) {
            guard let reference = project.reference else { return }
            notes = reference.pictureNotes
            let sound = await reference.sound
            player.load(sound)
            wave = await Sounds.shared.waveform(of: sound)
        }
        .onDisappear { player.pause() }
        .safeAreaInset(edge: .bottom) {
            RecordBar(title: "Record this part") {
                recording = RecordRequest(passage: passage, startsNow: true)
            } more: {
                Button("Use a file…", systemImage: "folder") { recording = RecordRequest(passage: passage) }
            }
        }
        .sheet(item: $recording) { NewAttemptView(project: project, request: $0) { path.append($0) } }
        .renameAlert("Rename part", isPresented: $renaming, text: $newTitle) {
            part?.title = Library.cleanTitle(newTitle)   // an empty title goes back to showing the times
            try? context.save()
        }
        .alert("Delete this part?", isPresented: $deleting) {
            Button("Delete", role: .destructive) {
                dismiss()
                if let part { Library.delete(part, in: context) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All its takes are deleted too. The reference recording is kept. This cannot be undone.")
        }
        .deleteAttemptAlert($doomed) { Library.delete($0, in: context) }
    }

    private func score(_ takes: [Attempt]) async {
        guard let reference = project.reference?.take else { return }
        let current = settings.score, whole = project.newestFirst.compactMap { $0.recording?.take }
        if case .found(let list) = await Library.scorer.hardest(reference: reference, takes: whole, settings: current) {
            hard = list.first { $0.passage == passage }
        } else {
            hard = nil
        }
        for take in takes.compactMap({ $0.recording?.take }) {
            let r = await Library.scorer.result(reference: reference, student: take, settings: current, passage: passage)
            if Task.isCancelled { return }
            results[take.id] = r
        }
    }
}

/// Choosing which part to record, inside the New attempt sheet.
struct PartPicker: View {
    let project: Project
    let suggested: [HardPassage]
    let custom: Passage?             // chosen with the trimmer, and not saved until it is recorded
    @Binding var chosen: Passage?
    var trim: () -> Void             // the sheet shows the trimmer; from inside a form it would close both

    private struct Choice: Identifiable {
        var passage: Passage
        var name: String
        var detail: String
        var id: Passage { passage }
    }

    private var choices: [Choice] {
        var list = suggested.enumerated().map { i, hard in
            Choice(passage: hard.passage, name: project.part(at: hard.passage).flatMap { $0.title.isEmpty ? nil : $0.title } ?? (i == 0 ? "Hardest part" : "Hard part"),
                   detail: hard.passage.times)
        }
        for part in project.partsInOrder where !list.contains(where: { $0.passage == part.passage }) {
            list.append(Choice(passage: part.passage, name: part.displayTitle, detail: part.title.isEmpty ? "" : part.passage.times))
        }
        for p in [custom, chosen].compactMap({ $0 }) where !list.contains(where: { $0.passage == p }) {
            list.append(Choice(passage: p, name: p.times, detail: ""))
        }
        return list
    }

    var body: some View {
        Section {
            ForEach(choices) { choice in
                Button { chosen = choice.passage } label: {
                    HStack {
                        Text(choice.name).foregroundStyle(Color.primary)
                        Spacer()
                        Text(choice.detail).monospacedDigit().foregroundStyle(Color.secondary)
                        Image(systemName: "checkmark").fontWeight(.semibold).opacity(choice.passage == chosen ? 1 : 0).accessibilityHidden(true)
                    }
                }
                .accessibilityAddTraits(choice.passage == chosen ? .isSelected : [])
            }
            Button("Choose a part…") { trim() }
        } header: {
            Text("Part to play")
        }
    }
}

