import SwiftUI

@main
struct HomeDropApp: App {
    @AppStorage("appearance") private var appearance = "system"
    @State private var connection = CloudConnection()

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
                .tint(.purple)
                .preferredColorScheme(colorScheme)
                .task { await connection.connect() }
        }
    }
}
