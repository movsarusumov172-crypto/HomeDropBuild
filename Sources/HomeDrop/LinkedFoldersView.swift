import SwiftUI

struct LinkedFoldersView: View {
    private enum Field { case name, password }

    @Environment(CloudConnection.self) private var connection
    @State private var folders: [LinkedFolder] = []
    @State private var name = ""
    @State private var password = ""
    @State private var error: String?
    @State private var working = false
    @FocusState private var focusedField: Field?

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
                    .focused($focusedField, equals: .name)
                SecureField("Пароль папки, если установлен", text: $password)
                    .focused($focusedField, equals: .password)
                Button("Подключить") {
                    focusedField = nil
                    Task { await change(action: "connect", name: name) }
                }
                .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty)
                Text("Подключайте только папки, к которым у вас есть доступ. "
                     + "После перезапуска сервера защищённую папку нужно открыть снова.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Папки NAS")
        .scrollDismissesKeyboard(.interactively)
        .onSubmit { focusedField = nil }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") { focusedField = nil }
            }
        }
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
