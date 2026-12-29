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

extension View {
    /// The dialog for renaming a project or an attempt.
    func renameAlert(_ title: String, isPresented: Binding<Bool>, text: Binding<String>, save: @escaping () -> Void) -> some View {
        alert(title, isPresented: isPresented) {
            TextField("Title", text: text)
            Button("Save", action: save)
            Button("Cancel", role: .cancel) {}
        }
    }
}
