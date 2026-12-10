import BackgroundTasks
import SwiftUI

@main
struct HomeDropApp: App {
    @AppStorage("appearance") private var appearance = "system"
    @State private var connection: CloudConnection
    @State private var backup: MediaBackup

    init() {
        let connection = CloudConnection()
        _connection = State(initialValue: connection)
        _backup = State(initialValue: MediaBackup(connection: connection))
    }

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(connection)
                .environment(backup)
                .tint(.purple)
                .preferredColorScheme(colorScheme)
                .task {
                    await connection.connect()
                    backup.schedule()
                    await backup.runIfDue()
                }
        }
        .backgroundTask(.processing(MediaBackup.taskIdentifier)) {
            backup.schedule()
            if backup.isEnabled { await backup.run() }
        }
    }
}
