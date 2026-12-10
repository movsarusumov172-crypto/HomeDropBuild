import SwiftUI
import UniformTypeIdentifiers
import QuickLook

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
                CloudFilesList(files: files, path: "")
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

struct CloudFilesList: View {
    let files: [CloudFile]
    let path: String
    @State private var search = ""

    private var folders: [String] {
        let prefix = path.isEmpty ? "" : "\(path)/"
        let names = files.compactMap { file -> String? in
            guard file.name.hasPrefix(prefix) else { return nil }
            let remainder = String(file.name.dropFirst(prefix.count))
            guard let slash = remainder.firstIndex(of: "/") else { return nil }
            return String(remainder[..<slash])
        }
        return Array(Set(names)).sorted().filter {
            search.isEmpty || $0.localizedCaseInsensitiveContains(search)
        }
    }

    private var children: [CloudFile] {
        let prefix = path.isEmpty ? "" : "\(path)/"
        return files.filter { file in
            guard file.name.hasPrefix(prefix) else { return false }
            let name = String(file.name.dropFirst(prefix.count))
            return !name.contains("/")
                && (search.isEmpty || name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        List {
            ForEach(folders, id: \.self) { folder in
                NavigationLink {
                    CloudFilesList(files: files, path: path.isEmpty ? folder : "\(path)/\(folder)")
                        .navigationTitle(folder)
                } label: { Label(folder, systemImage: "folder.fill") }
            }
            ForEach(children) { file in CloudFileRow(file: file) }
        }
        .searchable(text: $search, prompt: "Поиск в папке")
    }
}

struct CloudFileRow: View {
    let file: CloudFile
    @Environment(CloudConnection.self) private var connection
    @State private var preview: URL?
    @State private var savedURL: URL?
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                Task { await open() }
            } label: {
                Label((file.name as NSString).lastPathComponent, systemImage: "doc")
            }
            .disabled(loading)
            HStack {
                Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                if loading { ProgressView() }
                if let savedURL { ShareLink(item: savedURL) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .quickLookPreview($preview)
        .task {
            do {
                let url = try connection.offlineURL(for: file)
                if FileManager.default.fileExists(atPath: url.path) { savedURL = url }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func open() async {
        loading = true
        defer { loading = false }
        do {
            let url = try await connection.downloadFile(file)
            savedURL = url
            preview = url
            error = nil
        } catch {
            if let savedURL { preview = savedURL }
            else { self.error = error.localizedDescription }
        }
    }
}
