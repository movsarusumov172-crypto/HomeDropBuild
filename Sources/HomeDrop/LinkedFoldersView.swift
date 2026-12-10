import SwiftUI

struct LinkedFoldersView: View {
    @Environment(CloudConnection.self) private var connection
    @State private var folders: [LinkedFolder] = []
    @State private var name = ""
    @State private var password = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        Form {
            Section("Подключённые папки") {
                if folders.isEmpty { Text("Нет дополнительных папок") }
                ForEach(folders) { folder in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(folder.name)
                            if !folder.isUnlocked {
                                Text("Нужен пароль").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if !folder.isUnlocked {
                            Button("Открыть") { name = folder.name }
                        }
                        Button("Отключить", role: .destructive) {
                            Task { await change(action: "remove", name: folder.name) }
                        }
                    }
                }
            }
            Section("Подключить папку") {
                TextField("Имя папки устройства на NAS", text: $name)
                SecureField("Пароль папки, если установлен", text: $password)
                Button("Подключить") { Task { await change(action: "connect", name: name) } }
                    .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty)
                Text("Подключайте только папки, к которым у вас есть доступ. "
                     + "После перезапуска сервера защищённую папку нужно открыть снова.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Папки NAS")
        .task { await load() }
    }

    private func load() async {
        do { folders = try await connection.linkedFolders(); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func change(action: String, name: String) async {
        working = true
        defer { working = false; password = "" }
        do {
            try await connection.changeLinkedFolder(action: action, name: name, password: password)
            await load()
        } catch { self.error = error.localizedDescription }
    }
}
