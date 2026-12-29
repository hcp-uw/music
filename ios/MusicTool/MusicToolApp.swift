import SwiftData
import SwiftUI

@main
struct MusicToolApp: App {
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            ProjectsView()
                .environment(settings)
        }
        .modelContainer(for: [Project.self, Attempt.self, Recording.self])
    }
}
