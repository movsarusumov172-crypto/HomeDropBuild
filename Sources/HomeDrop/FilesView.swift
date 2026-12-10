import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    let space: StorageSpace
    @Environment(CloudConnection.self) private var connection
    @State private var files: [CloudFile] = []
    @State private var error: String?
    @State private var loading = false
    @State private var choosingFile = false
    @State private var uploading = false
    @State private var uploadMessage: String?

    var body: some View {
        Group {
            if space == .phone {
                VStack(spacing: 16) {
                    ContentUnavailableView {
                        Label("Файлы телефона", systemImage: "folder")
                    } description: {
                        Text("Выберите файл в приложении «Файлы», чтобы отправить его на NAS.")
                    }
                    if uploading { ProgressView("Отправка файла") }
                    if let uploadMessage { Text(uploadMessage).font(.footnote) }
                    Button("Выбрать файл") { choosingFile = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(uploading || !connection.isConnected)
                    if !connection.isConnected {
                        Text("Сначала подключитесь к HomeDrop в настройках.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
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
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                Task { await upload(url) }
            case .failure(let error):
                uploadMessage = error.localizedDescription
            }
        }
    }

    private func upload(_ url: URL) async {
        guard url.startAccessingSecurityScopedResource() else {
            uploadMessage = "Не удалось получить доступ к файлу."
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        uploading = true
        defer { uploading = false }
        do {
            let uploaded = try await connection.uploadFile(at: url)
            uploadMessage = uploaded ? "Файл отправлен." : "Этот файл уже находится на NAS."
        } catch {
            uploadMessage = "Не удалось отправить файл: \(error.localizedDescription)"
        }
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
