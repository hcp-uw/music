import SwiftData
import SwiftUI

/// The first screen: every song being practised.
struct ProjectsView: View {
    @Environment(\.modelContext) private var context
    @Query private var projects: [Project]
    @State private var path = NavigationPath()
    @State private var adding = false
    @State private var showingSettings = false
    @State private var doomed: Project?

    var body: some View {
        let ordered = Library.inOrder(projects)
        NavigationStack(path: $path) {
            List {
                ForEach(ordered) { project in
                    NavigationLink(value: project) { row(project) }
                        .swipeActions {
                            Button("Delete", systemImage: "trash") { doomed = project }.tint(.red)
                        }
                }
                .onMove { from, to in
                    var moved = ordered
                    moved.move(fromOffsets: from, toOffset: to)
                    for (place, project) in moved.enumerated() { project.position = place }
                    try? context.save()
                }
            }
            .overlay {
                if projects.isEmpty {
                    ContentUnavailableView {
                        Label("No songs yet", systemImage: "music.note")
                    } description: {
                        Text("Add a song with a recording of it played well. Then record yourself and see what to work on.")
                    } actions: {
                        Button("New song") { adding = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Your songs")
            .navigationDestination(for: Project.self) { ProjectView(project: $0, path: $path) }
            .navigationDestination(for: Attempt.self) {
                AttemptView(attempt: $0, path: $path).id($0.id)   // "Record again" swaps the attempt in place; without this the old score stays
            }
            .navigationDestination(for: PartLink.self) { PartView(project: $0.project, passage: $0.passage, path: $path) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New song", systemImage: "plus") { adding = true }
                }
            }
            .sheet(isPresented: $adding) { NewProjectView { path.append($0) } }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .alert("Delete “\(doomed?.title ?? "")”?", isPresented: .init(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { project in
                Button("Delete", role: .destructive) { Library.delete(project, in: context) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its reference recording and all its attempts are deleted too. This cannot be undone.")
            }
        }
    }

    private func row(_ project: Project) -> some View {
        let count = project.attempts?.count ?? 0
        return VStack(alignment: .leading, spacing: 2) {
            Text(project.title).font(.headline)
            Text(count == 0 ? "No attempts yet" : "\(count) attempt\(count == 1 ? "" : "s") · \(project.lastUsed.short)")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

struct NewProjectView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var onCreate: (Project) -> Void
    @State private var title = ""
    @State private var untitled = "Untitled song"
    @State private var draft: Draft?
    @State private var recorder = Recorder()
    @State private var saver = Saver()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("For example: Für Elise", text: $title)
                } header: {
                    Text("Title")
                } footer: {
                    Text("Leave it empty to call it “\(untitled)”. You can rename it later.")
                }
                Section {
                    RecorderSlot(draft: $draft, recorder: recorder)
                } header: {
                    Text("Reference recording")
                } footer: {
                    Text("The version your attempts are compared to: a recording of the piece played well, or a MIDI file. It cannot be changed later.")
                }
                .disabled(saver.isBusy)
                SavingRow(text: "Listening to the reference recording…", saver: saver)
            }
            .navigationTitle("New song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        saver.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: create)
                        .disabled(draft == nil || recorder.isRecording || saver.isBusy)
                }
            }
        }
        .onAppear { untitled = Library.untitled(in: context) }
        .onChange(of: draft) { saver.problem = nil }
        .onDisappear {
            recorder.discard()
            draft?.discard()
        }
        .interactiveDismissDisabled(recorder.isRecording || recorder.isStarting || saver.isBusy || draft != nil)
    }

    private func create() {
        guard let draft else { return }
        let typed = Library.cleanTitle(title)
        saver.run { progress in
            let project = try await Library.addProject(title: typed.isEmpty ? untitled : typed, reference: draft, in: context, progress: progress)
            dismiss()
            onCreate(project)
        }
    }
}
