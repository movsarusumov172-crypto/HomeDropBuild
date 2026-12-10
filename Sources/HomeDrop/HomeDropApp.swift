import SwiftUI

@main
struct HomeDropApp: App {
    @AppStorage("appearance") private var appearance = "system"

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
                .tint(.purple)
                .preferredColorScheme(colorScheme)
        }
    }
}
