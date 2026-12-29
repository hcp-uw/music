import MusicEngine
import SwiftUI

func percent(_ x: Double) -> String { String(format: "%.0f%%", 100 * x) }

extension Date {
    /// "Today, 2:05 PM", "Yesterday", "Dec 28", or "Dec 28, 2025" for another year.
    var short: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "Today, " + formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        if calendar.isDate(self, equalTo: .now, toGranularity: .year) { return formatted(.dateTime.month(.abbreviated).day()) }
        return formatted(.dateTime.month(.abbreviated).day().year())
    }
}

/// Runs one save at a time and says how far along it is.
@Observable
final class Saver {
    private(set) var progress: Double?     // nil when nothing is being saved
    var problem: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isBusy: Bool { progress != nil }

    func run(_ work: @escaping (@escaping @Sendable (Double) -> Void) async throws -> Void) {
        guard !isBusy else { return }
        Player.stopAll()
        problem = nil
        progress = 0
        task = Task {
            do {
                try await work { p in Task { @MainActor in if self.isBusy { self.progress = p } } }
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
            progress = nil
        }
    }

    func cancel() { task?.cancel() }
}

struct SavingRow: View {
    let text: String
    let saver: Saver

    var body: some View {
        if let progress = saver.progress {
            ProgressView(value: progress) { Text(text).font(.callout) }
        }
        if let problem = saver.problem {
            Text(problem).foregroundStyle(.red)
        }
    }
}

/// "1:02.5"
func preciseClock(_ s: Double) -> String { String(format: "%d:%04.1f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60)) }

/// What a list of scores depends on; when it changes they are worked out again.
struct ScoringWork: Equatable {
    var recordings: [UUID]
    var settings: ScoreSettings
}

/// An attempt or a take in a list, with its scores once they are known.
struct AttemptRow: View {
    let attempt: Attempt
    let result: ScoreResult?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(attempt.title).font(.headline)
                Text(attempt.createdAt.short).font(.subheadline).foregroundStyle(.secondary)
                if let r = result, !r.fellBack {
                    Text(r.parts.filter(\.counted).map { "\($0.metric.rawValue.lowercased()) \(percent($0.score ?? 0))" }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let r = result {
                Text(percent(r.score)).font(.title3.weight(.semibold)).monospacedDigit()
            } else {
                ProgressView()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func deleteAttemptAlert(_ doomed: Binding<Attempt?>, delete: @escaping (Attempt) -> Void) -> some View {
        alert("Delete “\(doomed.wrappedValue?.title ?? "")”?", isPresented: .init(get: { doomed.wrappedValue != nil }, set: { if !$0 { doomed.wrappedValue = nil } }), presenting: doomed.wrappedValue) { attempt in
            Button("Delete", role: .destructive) { delete(attempt) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its recording is deleted too. This cannot be undone.")
        }
    }

    /// The dialog for renaming a project or an attempt.
    func renameAlert(_ title: String, isPresented: Binding<Bool>, text: Binding<String>, save: @escaping () -> Void) -> some View {
        alert(title, isPresented: isPresented) {
            TextField("Title", text: text)
            Button("Save", action: save)
            Button("Cancel", role: .cancel) {}
        }
    }
}
