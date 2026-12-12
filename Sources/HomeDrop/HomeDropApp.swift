import BackgroundTasks
import SwiftUI

@main
struct HomeDropApp: App {
    @UIApplicationDelegateAdaptor(HomeDropAppDelegate.self) private var appDelegate
    @AppStorage("appearance") private var appearance = "system"
    @Environment(\.scenePhase) private var scenePhase
    @State private var connection: CloudConnection
    @State private var backup: MediaBackup
    @State private var appLock = AppLock()
    @State private var cloudLibrary = CloudLibrary()

    init() {
        BackgroundUploader.shared.restore()
        let connection = CloudConnection()
        let backup = MediaBackup(connection: connection)
        _connection = State(initialValue: connection)
        _backup = State(initialValue: backup)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: MediaBackup.taskIdentifier, using: nil
        ) { task in
            let work = Task { @MainActor in
                backup.schedule()
                var succeeded = true
                if backup.isEnabled || backup.hasPendingManualBackup {
                    succeeded = await backup.run()
                }
                task.setTaskCompleted(success: succeeded)
            }
            task.expirationHandler = { work.cancel() }
        }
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
            ZStack {
                HomeView()
                    .allowsHitTesting(!appLock.isLocked)
                    .accessibilityHidden(appLock.isLocked)
                if appLock.isLocked { LockScreen() }
            }
                .environment(connection)
                .environment(backup)
                .environment(cloudLibrary)
                .environment(appLock)
                .tint(.purple)
                .preferredColorScheme(colorScheme)
                .task {
                    await connection.connect()
                    backup.schedule()
                    await backup.runIfDue()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        appLock.lock()
                        PhonePreviews.shared.clear()
                        connection.clearThumbnails()
                    }
                    guard phase == .active else { return }
                    Task { await backup.runIfDue() }
                }
        }
    }
}
