import MusicEngine
import SwiftData
import SwiftUI

/// The result of one attempt.
struct AttemptView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    let attempt: Attempt
    @State private var result: ScoreResult?
    @State private var showingSettings = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var deleting = false

    var body: some View {
        if attempt.modelContext == nil {
            Color.clear   // just deleted; this screen is on its way out
        } else {
            content
        }
    }

    private var content: some View {
        List {
            if let result {
                finalScore(result)
                notes(result)
                timing(result)
            } else {
                ProgressView("Comparing…").frame(maxWidth: .infinity)
            }
            if let r = attempt.recording { recording("Your recording", r) }
            if let r = attempt.project?.reference { recording("Reference recording", r) }
        }
        .navigationTitle(attempt.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Score settings", systemImage: "slider.horizontal.3") { showingSettings = true }
                Button("Rename", systemImage: "pencil") {
                    newTitle = attempt.title
                    renaming = true
                }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
            }
        }
        .task(id: settings.score) {
            guard let reference = attempt.project?.reference?.take, let student = attempt.recording?.take else { return }
            let r = await Library.scorer.result(reference: reference, student: student, settings: settings.score)
            if !Task.isCancelled { result = r }
        }
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .renameAlert("Rename attempt", isPresented: $renaming, text: $newTitle) {
            let title = Library.cleanTitle(newTitle)
            attempt.title = title.isEmpty ? Attempt.defaultTitle(attempt.number) : title
            try? context.save()
        }
        .alert("Delete this attempt?", isPresented: $deleting) {
            Button("Delete", role: .destructive) {
                dismiss()
                Library.delete(attempt, in: context)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its recording is deleted too. This cannot be undone.")
        }
    }

    private func finalScore(_ r: ScoreResult) -> some View {
        Section {
            VStack(spacing: 4) {
                Text(percent(r.score)).font(.system(size: 64, weight: .bold, design: .rounded))
                    .accessibilityLabel("Final score \(percent(r.score))")
                Text(attempt.createdAt.short).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            if !r.fellBack {
                ForEach(r.parts) { part in
                    VStack(spacing: 4) {
                        LabeledContent(part.metric.rawValue) {
                            Text(part.score.map(percent) ?? "–").monospacedDigit()
                            if !part.included { Text("not counted") }
                        }
                        ProgressView(value: part.score ?? 0).tint(part.counted ? .accentColor : .gray).accessibilityHidden(true)
                    }
                }
            }
        } header: {
            Text("Final score")
        } footer: {
            if r.fellBack {
                Text("No metric is switched on in Settings, so this is the note score.")
            } else if r.parts.contains(where: { $0.included && !$0.counted }) {
                Text("Metrics that could not be measured are left out of the average.")
            }
        }
    }

    private func notes(_ r: ScoreResult) -> some View {
        let c = r.comparison
        return Section {
            count("Correct", c.counts.correct, "checkmark.circle.fill", .green)
            count(c.octaveCountsAsCorrect ? "Right note, wrong octave" : "Wrong octave (counted as wrong)", c.counts.octave, "arrow.up.arrow.down.circle.fill", .teal)
            count("Wrong", c.counts.wrong, "xmark.circle.fill", .red)
            count("Missed", c.counts.missed, "minus.circle.fill", .orange)
            count("Extra", c.counts.extra, "plus.circle.fill", .gray)
            NavigationLink("Note by note") { BreakdownView(comparison: c, tolerance: r.timing.tolerance) }
        } header: {
            Text("Notes")
        } footer: {
            Text("\(c.good) of \(c.referenceNotes) reference notes played correctly. You reached note \(c.reachedNote) of \(c.referenceNotes). Extra notes never lower the score; many are faint sounds, not mistakes.")
        }
    }

    private func count(_ label: String, _ n: Int, _ icon: String, _ color: Color) -> some View {
        LabeledContent {
            Text("\(n)").monospacedDigit()
        } label: {
            Label { Text(label) } icon: { Image(systemName: icon).foregroundStyle(color) }
        }
    }

    private func timing(_ r: ScoreResult) -> some View {
        Section {
            if let error = r.timing.typicalErrorMs {
                Text(describeTempo(r.timing.tempoPercent).capitalizedFirst)
                if let drift = describeDrift(r.timing) { Text(drift) }
                LabeledContent("Typical error", value: String(format: "%.0f ms", error))
            } else {
                Text("Not enough matched notes to measure timing (need \(minTimingPoints), had \(r.timing.matched)).")
            }
        } header: {
            Text("Timing")
        }
    }

    private func recording(_ title: String, _ r: Recording) -> some View {
        Section(title) {
            Text(r.name).lineLimit(1)
            if !r.isMIDI { PlayerView(url: r.url) }
            LabeledContent("Length", value: clock(r.audioLength))
            if !r.isMIDI {
                LabeledContent("Silence removed", value: String(format: "%.1f s start, %.1f s end", r.silenceStart, r.silenceEnd))
                LabeledContent("Transcribed in", value: String(format: "%.1f s", r.secondsTaken))
            }
            NavigationLink { NotesView(title: title, notes: r.notes) } label: {
                LabeledContent("All notes", value: "\(r.noteCount)")
            }
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Every line of the comparison.
struct BreakdownView: View {
    let comparison: Comparison
    let tolerance: Double
    @State private var onlyMistakes = false

    private struct Line: Identifiable {
        var id: Int
        var row: Row
    }

    private var lines: [Line] {
        comparison.rows.enumerated().map { Line(id: $0.offset, row: $0.element) }.filter { !onlyMistakes || isMistake($0.row) }
    }

    private func isLate(_ row: Row) -> Bool { abs(row.offsetMs ?? 0) > 1000 * tolerance }

    private func isMistake(_ row: Row) -> Bool {
        isLate(row) || row.notes.contains { $0.label == .wrong || $0.label == .missed || ($0.label == .octave && !comparison.octaveCountsAsCorrect) }
    }

    var body: some View {
        List(lines) { line in
            HStack(alignment: .firstTextBaseline) {
                Text(time(line.row)).font(.footnote).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(line.row.notes.enumerated()), id: \.offset) { note($0.element) }
                    if !line.row.extras.isEmpty {
                        Text("Extra: " + line.row.extras.joined(separator: ", ")).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let ms = line.row.offsetMs {
                    Text(String(format: "%.0f ms %@", abs(ms), ms > 0 ? "late" : "early"))
                        .font(.footnote).monospacedDigit().foregroundStyle(isLate(line.row) ? .red : .secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .listStyle(.plain)
        .overlay { if lines.isEmpty { ContentUnavailableView("No mistakes", systemImage: "checkmark.circle") } }
        .navigationTitle("Note by note")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Toggle("Mistakes only", isOn: $onlyMistakes).toggleStyle(.button) }
    }

    /// Where it is in the attempt, or in the reference (in brackets) when nothing was played.
    private func time(_ row: Row) -> String {
        row.stuTime.map(precise) ?? "(\(precise(row.refTime ?? 0)))"
    }

    private func precise(_ s: Double) -> String { String(format: "%d:%04.1f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60)) }

    @ViewBuilder private func note(_ n: RowNote) -> some View {
        switch n.label {
        case .correct: Label(n.name, systemImage: "checkmark").foregroundStyle(.green)
        case .octave: Label("\(n.name), played \(n.played ?? "")", systemImage: "arrow.up.arrow.down").foregroundStyle(.teal)
        case .wrong: Label("\(n.name), played \(n.played ?? "")", systemImage: "xmark").foregroundStyle(.red)
        case .missed: Label("\(n.name) missed", systemImage: "minus").foregroundStyle(.orange)
        }
    }
}

/// Every note found in one recording.
struct NotesView: View {
    let title: String
    let notes: [Note]

    var body: some View {
        List(Array(notes.enumerated()), id: \.offset) { _, n in
            HStack {
                Text(n.name).font(.headline).frame(width: 52, alignment: .leading)
                VStack(alignment: .leading) {
                    Text(String(format: "at %.2f s", n.start))
                    Text(String(format: "%.2f s long", n.length)).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(format: "loudness %.2f", n.loudness)).font(.footnote).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
