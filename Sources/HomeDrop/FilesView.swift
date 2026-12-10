import SwiftUI
import UniformTypeIdentifiers
import QuickLook

struct FilesView: View {
    let space: StorageSpace
    @Environment(CloudConnection.self) private var connection
    @State private var files: [CloudFile] = []
    @State private var folders: [String] = []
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
                    NavigationLink("Скачанные файлы") { OfflineFilesView() }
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
            } else {
                CloudFilesList(files: $files, folders: $folders, path: "")
                    .refreshable { await load() }
            }
        }
        .task(id: "\(connection.isConnected):\(connection.mediaRevision)") { await load() }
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
            async let loadedFiles = connection.files(kind: "file")
            async let loadedFolders = connection.folders()
            (files, folders) = try await (loadedFiles, loadedFolders)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct OfflineFilesView: View {
    @State private var files: [URL] = []
    @State private var preview: URL?
    @State private var deleting: URL?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if files.isEmpty {
                ContentUnavailableView("Нет скачанных файлов", systemImage: "arrow.down.doc")
            }
            ForEach(files, id: \.self) { file in
                HStack {
                    Button { preview = file } label: {
                        Label(file.lastPathComponent, systemImage: "doc")
                    }
                    Spacer()
                    ShareLink(item: file)
                }
                .swipeActions {
                    Button("Удалить копию", role: .destructive) { deleting = file }
                }
            }
        }
        .navigationTitle("На телефоне")
        .quickLookPreview($preview)
        .alert("Удалить скачанную копию?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        )) {
            Button("Удалить", role: .destructive) {
                if let file = deleting { remove(file) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Оригинал на NAS сохранится.") }
        .task { load() }
    }

    private func load() {
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let directory = documents.appendingPathComponent("Offline")
            guard FileManager.default.fileExists(atPath: directory.path) else { files = []; return }
            guard let enumerator = FileManager.default.enumerator(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { throw ConnectionError.server("Не удалось открыть скачанные файлы") }
            var found: [URL] = []
            for case let url as URL in enumerator {
                let values = try url.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
                )
                if values.isRegularFile == true && values.isSymbolicLink != true {
                    found.append(url)
                }
            }
            files = found.sorted { $0.lastPathComponent < $1.lastPathComponent }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func remove(_ file: URL) {
        do {
            try FileManager.default.removeItem(at: file)
            load()
        } catch { self.error = error.localizedDescription }
    }
}

struct CloudFilesList: View {
    @Binding var files: [CloudFile]
    @Binding var folders: [String]
    let path: String
    @Environment(CloudConnection.self) private var connection
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var creating = false
    @State private var folderName = ""
    @State private var error: String?

    private var childFolders: [String] {
        let prefix = path.isEmpty ? "" : "\(path)/"
        let names = folders.compactMap { folder -> String? in
            guard folder.hasPrefix(prefix) else { return nil }
            let remainder = String(folder.dropFirst(prefix.count))
            guard !remainder.isEmpty else { return nil }
            guard let first = remainder.split(separator: "/", maxSplits: 1).first else {
                return nil
            }
            return String(first)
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
            if let error { Text(error).foregroundStyle(.red) }
            if childFolders.isEmpty && children.isEmpty {
                ContentUnavailableView("Папка пуста", systemImage: "folder")
            }
            ForEach(childFolders, id: \.self) { folder in
                NavigationLink {
                    CloudFilesList(
                        files: $files, folders: $folders,
                        path: path.isEmpty ? folder : "\(path)/\(folder)"
                    )
                        .navigationTitle(folder)
                } label: { Label(folder, systemImage: "folder.fill") }
            }
            ForEach(children) { file in CloudFileRow(file: file) }
        }
        .searchable(text: $search, prompt: "Поиск в папке")
        .searchFocused($searchFocused)
        .onSubmit(of: .search) { searchFocused = false }
        .task(id: connection.mediaRevision) { await reload() }
        .toolbar { Button("Создать папку", systemImage: "folder.badge.plus") { creating = true } }
        .alert("Новая папка", isPresented: $creating) {
            TextField("Название", text: $folderName)
            Button("Создать") { Task { await createFolder() } }
            Button("Отмена", role: .cancel) {}
        }
    }

    private func createFolder() async {
        let target = path.isEmpty ? folderName : "\(path)/\(folderName)"
        do {
            try await connection.createFolder(path: target)
            folderName = ""
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func reload() async {
        do {
            async let loadedFiles = connection.files(kind: "file")
            async let loadedFolders = connection.folders()
            (files, folders) = try await (loadedFiles, loadedFolders)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct CloudFileRow: View {
    let file: CloudFile
    @Environment(CloudConnection.self) private var connection
    @State private var preview: URL?
    @State private var savedURL: URL?
    @State private var error: String?
    @State private var loading = false
    @State private var confirmingDelete = false
    @State private var copying = false
    @State private var copyPath = ""
    @State private var moving = false
    @State private var movePath = ""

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
        .contextMenu {
            Button("Копировать") {
                copyPath = file.name
                copying = true
            }
            Button("Переместить или переименовать") {
                movePath = file.name
                moving = true
            }
            Button("Переместить в недавно удалённые", role: .destructive) {
                confirmingDelete = true
            }
        }
        .alert("Копировать файл", isPresented: $copying) {
            TextField("Путь новой копии", text: $copyPath)
            Button("Копировать") {
                Task {
                    do { try await connection.copyFile(source: file.name, destination: copyPath) }
                    catch { self.error = error.localizedDescription }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Укажите имя или путь внутри раздела файлов NAS.") }
        .alert("Переместить файл", isPresented: $moving) {
            TextField("Новый путь", text: $movePath)
            Button("Переместить") {
                Task {
                    do { try await connection.moveFile(source: file.name, destination: movePath) }
                    catch { self.error = error.localizedDescription }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("После проверки копии прежняя версия останется в недавно удалённых.")
        }
        .alert("Переместить файл в недавно удалённые?", isPresented: $confirmingDelete) {
            Button("Переместить", role: .destructive) {
                Task {
                    do { try await connection.moveToTrash(file, kind: "file") }
                    catch { self.error = error.localizedDescription }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Файл можно будет восстановить на NAS.") }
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
