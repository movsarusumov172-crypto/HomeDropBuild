import SwiftUI
import UIKit

struct SearchKeyboardDismissal: ViewModifier {
    let focus: FocusState<Bool>.Binding

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content
                .searchFocused(focus)
                .onSubmit(of: .search) { focus.wrappedValue = false }
        } else {
            content.onSubmit(of: .search) {
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                )
            }
        }
    }
}

enum StorageSpace: String, CaseIterable, Identifiable {
    case nas = "NAS"
    case phone = "Телефон"

    var id: String { rawValue }
}

private enum AppTab: Hashable {
    case albums, library, files, settings
}

struct HomeView: View {
    @State private var space: StorageSpace = .nas
    @State private var tab: AppTab = .library

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                AlbumsView(space: space)
                    .navigationTitle("Альбомы")
                    .toolbar { spacePicker }
            }
            .tabItem { Label("Альбомы", systemImage: "square.stack") }
            .tag(AppTab.albums)

            NavigationStack {
                LibraryView(space: space)
                    .navigationTitle("Медиатека")
                    .toolbar { spacePicker }
            }
            .tabItem { Label("Медиатека", systemImage: "photo.on.rectangle") }
            .tag(AppTab.library)

            NavigationStack {
                FilesView(space: space)
                    .navigationTitle("Файлы")
                    .toolbar { spacePicker }
            }
            .tabItem { Label("Файлы", systemImage: "folder") }
            .tag(AppTab.files)

            NavigationStack {
                SettingsView()
                    .navigationTitle("Настройки")
                    .toolbar { spacePicker }
            }
            .tabItem { Label("Настройки", systemImage: "gearshape") }
            .tag(AppTab.settings)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ToolbarContentBuilder
    private var spacePicker: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Пространство", selection: $space) {
                ForEach(StorageSpace.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 190)
        }
    }
}
