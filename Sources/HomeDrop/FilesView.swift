import SwiftUI

struct FilesView: View {
    let space: StorageSpace
    @Environment(CloudConnection.self) private var connection
    @State private var files: [CloudFile] = []
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        Group {
            if space == .phone {
                ContentUnavailableView("Файлы телефона пока недоступны", systemImage: "folder")
            } else if loading {
                ProgressView("Загрузка файлов")
            } else if let error {
                ContentUnavailableView {
                    Label("Не удалось загрузить файлы", systemImage: "folder")
                } description: {
                    Text(error)
                }
            } else if files.isEmpty {
                ContentUnavailableView("Нет файлов", systemImage: "folder")
            } else {
                List(files) { file in
                    VStack(alignment: .leading, spacing: 4) {
                        Label(file.name, systemImage: "doc")
                        Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .refreshable { await load() }
            }
        }
        .task(id: connection.isConnected) { await load() }
    }

    private func load() async {
        guard connection.isConnected else {
            files = []
            error = "Подключите устройство к серверу в настройках."
            return
        }
        loading = true
        defer { loading = false }
        do {
            files = try await connection.files(kind: "file")
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
