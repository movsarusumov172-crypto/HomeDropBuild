import Foundation
import CryptoKit
import ImageIO
import Observation
import Photos
import UniformTypeIdentifiers
import UIKit

struct CloudFile: Codable, Identifiable {
    let name: String
    let size: Int64
    let modifiedAtMs: Double
    let url: String
    var id: String { url }
}

struct CloudStorageInfo: Decodable {
    let total: Int64
    let free: Int64
    let available: Int64
}

struct CloudAlbumItem: Codable, Hashable {
    let kind: String
    let name: String
}

struct CloudAlbum: Decodable, Identifiable {
    let id: String
    let name: String
    let items: [CloudAlbumItem]
}

struct TrashedFile: Decodable, Identifiable {
    let id: String
    let kind: String
    let name: String
    let deletedAt: String
    let size: Int64
}

private struct TrashResponse: Decodable {
    let files: [TrashedFile]
}

private struct TrashOperation: Encodable {
    let action: String
    var kind: String?
    var name: String?
    var id: String?
}

struct LinkedFolder: Decodable, Identifiable {
    let name: String
    let isUnlocked: Bool
    var id: String { name }
}

struct DeviceFolder: Decodable, Identifiable {
    let name: String
    let isLocked: Bool
    var id: String { name }
}

private struct DeviceFoldersResponse: Decodable {
    let folders: [DeviceFolder]
}

private struct LinkedFoldersResponse: Decodable {
    let folders: [LinkedFolder]
}

private struct LinkedFolderOperation: Encodable {
    let action: String
    let name: String
    let password: String?
}

private struct OperationResult: Decodable {
    let ok: Bool
}

private struct CloudAlbums: Decodable {
    let albums: [CloudAlbum]
}

private struct FavoritesResponse: Decodable {
    let items: [CloudAlbumItem]
}

private struct AlbumOperation: Encodable {
    let action: String
    var id: String?
    var name: String?
    var item: CloudAlbumItem?
}

private struct CloudFiles: Decodable {
    let files: [CloudFile]
}

struct CloudLibraryItem: Decodable {
    let name: String
    let size: Int64
    let modifiedAtMs: Double
    let url: String
    let kind: String

    var file: CloudFile {
        CloudFile(name: name, size: size, modifiedAtMs: modifiedAtMs, url: url)
    }
}

struct CloudLibraryPage: Decodable {
    let files: [CloudLibraryItem]
    let nextCursor: String?
    let lockedFolders: [String]
    let supportsThumbnails: Bool?
}

private struct FolderList: Decodable {
    let folders: [String]
}

private struct CreateFolderOperation: Encodable {
    let path: String
}

private struct CopyFileOperation: Encodable {
    let source: String
    let destination: String
}

struct UploadedFile: Codable, Hashable {
    let kind: String
    let name: String
    let size: Int64
}

private struct SavedUpload: Decodable {
    let kind: String
    let name: String
}

private struct ServerError: Decodable {
    let error: String
}

enum ConnectionError: LocalizedError {
    case invalidAddress
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            "Укажите полный адрес сервера, например http://192.168.0.57:8090"
        case .server(let message):
            message
        }
    }
}

@MainActor
@Observable
final class CloudConnection {
    let transfers = TransferHistory()
    private let maximumOfflineCopies = 10_000
    private let session: URLSession
    private let uploadSession: URLSession
    @ObservationIgnored private var thumbnails = CloudThumbnails()
    private let useBackgroundUploads: Bool

    init(session: URLSession = .shared, uploadSession: URLSession? = nil) {
        self.session = session
        self.useBackgroundUploads = uploadSession == nil
        if let uploadSession {
            self.uploadSession = uploadSession
            return
        }
        let configuration = URLSessionConfiguration.default
        // Вне дома телефон работает через доменный адрес по мобильной сети, её не блокируем.
        configuration.allowsCellularAccess = true
        configuration.allowsExpensiveNetworkAccess = true
        configuration.allowsConstrainedNetworkAccess = true
        self.uploadSession = URLSession(configuration: configuration)
    }
    private static let homeServer = "http://192.168.0.57:8090"
    // Ключ доступа nginx на VPS, намеренно вшит в IPA. Старый ключ отозван
    // заменой location на сервере 13 декабря 2026.
    // Реальный ключ вшивает CI из GitHub Secret HOME_DROP_ENTRY_CODE.
    private static let internetEntryCode = "__HOME_DROP_ENTRY_CODE__"
    static let internetServer = "https://saverstt.ru/" + internetEntryCode
    // Адрес из сборок с VPN-фолбэком; больше не работает, нужен только для миграции.
    private static let legacyVpnServer = "http://10.8.1.3:8090"

    static func savedPrimary(in defaults: UserDefaults) -> String {
        let saved = defaults.string(forKey: "serverAddress") ?? homeServer
        let fallback = defaults.string(forKey: "serverFallbackAddress") ?? internetServer
        // Старые сборки могли перезаписать домашний адрес VPN-адресом по умолчанию.
        if (saved == internetServer && fallback == internetServer)
            || (saved == legacyVpnServer && fallback == legacyVpnServer) {
            return homeServer
        }
        return saved
    }

    static func savedFallback(in defaults: UserDefaults) -> String {
        let saved = defaults.string(forKey: "serverFallbackAddress") ?? internetServer
        return saved == legacyVpnServer ? internetServer : saved
    }

    var address = CloudConnection.savedPrimary(in: .standard) {
        didSet {
            if address != oldValue { resetRoute() }
        }
    }
    var fallbackAddress = CloudConnection.savedFallback(in: .standard) {
        didSet {
            if fallbackAddress != oldValue { resetRoute() }
        }
    }
    private(set) var activeServer: URL?
    var serverAddress: String { activeServer?.absoluteString ?? address }
    @ObservationIgnored private var attempt = UUID()
    @ObservationIgnored private var cellularOnly = false

    private func resetRoute() {
        attempt = UUID()
        activeServer = nil
        supportsThumbnails = false
        clearThumbnails()
        isConnected = false
        deviceName = ""
        needsUnlock = false
        folderHasPassword = false
    }
    var deviceName = "" {
        didSet { if deviceName != oldValue { clearThumbnails() } }
    }
    var errorMessage: String?
    var isConnected = false {
        didSet { if !isConnected && oldValue { clearThumbnails() } }
    }
    var needsUnlock = false
    var folderHasPassword = false
    var linkedRevision = 0 {
        didSet { clearThumbnails() }
    }
    var mediaRevision = 0
    private(set) var galleryRevision = 0
    private var supportsThumbnails = false

    func galleryDidChange() {
        galleryRevision += 1
        mediaRevision += 1
    }

    static func validatedServerURL(_ address: String) -> URL? {
        guard var components = URLComponents(string: address),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            return nil
        }
        // Путь сохраняется: у доменного адреса это секретный префикс.
        // У адресов без пути слеш в конце не нужен, как раньше.
        if components.path.isEmpty || components.path == "/" {
            components.path = ""
        }
        return components.url
    }

    // Собирает URL запроса с учётом префикса базового адреса (например /homedrop-ключ).
    private static func serverURL(baseURL: URL, path: String) -> URL? {
        let prefix = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let combined = prefix.isEmpty ? path : "/" + prefix + path
        return URL(string: combined, relativeTo: baseURL)?.absoluteURL
    }

    private var baseURL: URL? { activeServer ?? Self.validatedServerURL(address) }

    func networkChanged(cellularOnly: Bool) async {
        self.cellularOnly = cellularOnly
        await connect()
    }

    func connect() async {
        let id = UUID()
        attempt = id
        guard let primary = Self.validatedServerURL(address) else {
            isConnected = false
            errorMessage = ConnectionError.invalidAddress.localizedDescription
            return
        }
        let fallback = Self.validatedServerURL(fallbackAddress)
        var candidates = [primary]
        if let fallback, fallback != primary {
            if cellularOnly && primary.absoluteString == Self.homeServer {
                candidates = [fallback]
            } else {
                candidates.append(fallback)
            }
        }

        for server in candidates {
            let device: CurrentDevice
            do {
                device = try await probe(server, attempt: id)
            } catch {
                guard attempt == id, !Task.isCancelled else { return }
                if let network = error as? URLError, NetworkRoute.canRetry(network) {
                    if server != candidates.last { continue }
                    activeServer = nil
                    let hint = server == fallback ? " Проверьте интернет на телефоне." : ""
                    errorMessage = "Нет связи с \(server.absoluteString).\(hint)"
                } else {
                    errorMessage = error.localizedDescription
                }
                isConnected = false
                return
            }
            await openSpace(device, server: server, attempt: id)
            return
        }
    }

    private func probe(_ server: URL, attempt id: UUID) async throws -> CurrentDevice {
        let url = server.appendingPathComponent("api/me")
        let timeout: TimeInterval = server.absoluteString == address ? 3 : 7
        let probe = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                               timeoutInterval: timeout)
        let (data, response) = try await session.data(for: probe)
        try Task.checkCancellation()
        guard attempt == id else { throw CancellationError() }
        // A 401 still identifies the reachable route for listing and selecting spaces.
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            activeServer = server
            needsUnlock = false
            deviceName = ""
            folderHasPassword = false
            throw ConnectionError.server(
                "Сервер доступен. Выберите своё пространство и войдите по этому адресу."
            )
        }
        try validate(response, data: data)
        return try JSONDecoder().decode(CurrentDevice.self, from: data)
    }

    private func openSpace(_ device: CurrentDevice, server: URL, attempt id: UUID) async {
        activeServer = server
        deviceName = device.name
        folderHasPassword = device.isLocked
        needsUnlock = device.isLocked && !device.isUnlocked
        do {
            if needsUnlock { try await unlockSavedPassword(for: device, server: server) }
            guard attempt == id, !Task.isCancelled else { return }
            needsUnlock = false
            isConnected = true
            errorMessage = nil
            UserDefaults.standard.set(address, forKey: "serverAddress")
        } catch {
            guard attempt == id, !Task.isCancelled else { return }
            isConnected = false
            errorMessage = error.localizedDescription
        }
    }

    private func unlockSavedPassword(for device: CurrentDevice, server: URL) async throws {
        let store = FolderPasswordStore()
        guard let password = try store.load(address: server.absoluteString, device: device.name)
        else {
            throw ConnectionError.server(
                "Папка защищена паролем. Разблокируйте её в настройках."
            )
        }
        let body = try JSONEncoder().encode(["password": password])
        let result: UnlockResponse = try await request(path: "/api/unlock", body: body)
        guard result.isUnlocked else {
            throw ConnectionError.server("Не удалось разблокировать пространство")
        }
    }

    @discardableResult
    func register(name: String, claimExisting: Bool, password: String) async -> Bool {
        do {
            let registration = Registration(
                name: name, claimExisting: claimExisting, password: password
            )
            let body = try JSONEncoder().encode(registration)
            let _: RegisteredDevice = try await request(path: "/api/devices", body: body)
            await connect()
            if isConnected {
                mediaRevision += 1
                linkedRevision += 1
            }
            return isConnected
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func unlock(password: String) async -> Bool {
        do {
            let body = try JSONEncoder().encode(["password": password])
            let _: UnlockResponse = try await request(path: "/api/unlock", body: body)
            await connect()
            return isConnected
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func files(kind: String) async throws -> [CloudFile] {
        let response: CloudFiles = try await request(path: "/api/files?kind=\(kind)")
        return response.files
    }

    func libraryPage(cursor: String? = nil) async throws -> CloudLibraryPage {
        var components = URLComponents()
        components.path = "/api/library"
        if let cursor {
            // Keep the first response small. Older servers ignore the optional limit.
            let continuationPageSize = 960
            components.queryItems = [
                URLQueryItem(name: "cursor", value: cursor),
                URLQueryItem(name: "limit", value: String(continuationPageSize))
            ]
        }
        guard let path = components.string else { throw ConnectionError.invalidAddress }
        let server = address
        let page: CloudLibraryPage = try await request(path: path)
        if address == server { supportsThumbnails = page.supportsThumbnails == true }
        return page
    }

    func deviceFolders() async throws -> [DeviceFolder] {
        let response: DeviceFoldersResponse = try await request(path: "/api/device-folders")
        return response.folders
    }

    func setFolderPassword(_ password: String, currentPassword: String) async throws {
        let body = try JSONEncoder().encode([
            "password": password, "currentPassword": currentPassword
        ])
        let response: FolderPasswordResponse = try await request(
            path: "/api/password", body: body, method: "PUT"
        )
        guard response.isLocked else {
            throw ConnectionError.server("Сервер не установил пароль пространства")
        }
        clearThumbnails()
        await connect()
        guard isConnected else {
            throw ConnectionError.server(errorMessage ?? "Не удалось подключиться к пространству")
        }
    }

    func storageInfo() async throws -> CloudStorageInfo {
        let info: CloudStorageInfo = try await request(path: "/api/storage")
        guard info.total > 0, info.free >= 0, info.free <= info.total,
              info.available >= 0, info.available <= info.free else {
            throw ConnectionError.server("Сервер вернул неверные данные о хранилище")
        }
        return info
    }

    func folders() async throws -> [String] {
        let response: FolderList = try await request(path: "/api/folders")
        return response.folders
    }

    func createFolder(path: String) async throws {
        let body = try JSONEncoder().encode(CreateFolderOperation(path: path))
        let response: OperationResult = try await request(path: "/api/folders", body: body)
        guard response.ok else { throw ConnectionError.server("Не удалось создать папку") }
        mediaRevision += 1
    }

    func copyFile(source: String, destination: String) async throws {
        let body = try JSONEncoder().encode(
            CopyFileOperation(source: source, destination: destination)
        )
        let response: OperationResult = try await request(path: "/api/files/copy", body: body)
        guard response.ok else { throw ConnectionError.server("Не удалось скопировать файл") }
        mediaRevision += 1
    }

    func moveFile(source: String, destination: String) async throws {
        let body = try JSONEncoder().encode(
            CopyFileOperation(source: source, destination: destination)
        )
        let response: OperationResult = try await request(path: "/api/files/move", body: body)
        guard response.ok else { throw ConnectionError.server("Не удалось переместить файл") }
        mediaRevision += 1
    }

    func albums() async throws -> [CloudAlbum] {
        let response: CloudAlbums = try await request(path: "/api/albums")
        return response.albums
    }

    func favorites() async throws -> [CloudAlbumItem] {
        let response: FavoritesResponse = try await request(path: "/api/favorites")
        return response.items
    }

    func toggleFavorite(_ file: CloudFile, isVideo: Bool) async throws -> [CloudAlbumItem] {
        guard file.url.hasPrefix("/media/") else {
            throw ConnectionError.server("Избранное доступно для основной папки")
        }
        let item = CloudAlbumItem(kind: isVideo ? "video" : "photo", name: file.name)
        let body = try JSONEncoder().encode(item)
        let response: FavoritesResponse = try await request(path: "/api/favorites", body: body)
        mediaRevision += 1
        return response.items
    }

    func trash() async throws -> [TrashedFile] {
        let response: TrashResponse = try await request(path: "/api/trash")
        return response.files
    }

    func moveToTrash(_ file: CloudFile, kind: String) async throws {
        guard file.url.hasPrefix("/media/") else {
            throw ConnectionError.server("Удаление из другой папки недоступно")
        }
        try await changeTrash(TrashOperation(action: "move", kind: kind, name: file.name))
        if kind == "photo" || kind == "video" { galleryRevision += 1 }
    }

    func restoreTrash(_ file: TrashedFile) async throws {
        try await changeTrash(TrashOperation(action: "restore", id: file.id))
        if file.kind == "photo" || file.kind == "video" { galleryRevision += 1 }
    }

    private func changeTrash(_ operation: TrashOperation) async throws {
        let body = try JSONEncoder().encode(operation)
        let response: OperationResult = try await request(path: "/api/trash", body: body)
        guard response.ok else { throw ConnectionError.server("Операция с файлом не выполнена") }
        mediaRevision += 1
    }

    func linkedFolders() async throws -> [LinkedFolder] {
        let response: LinkedFoldersResponse = try await request(path: "/api/linked-folders")
        return response.folders
    }

    func changeLinkedFolder(action: String, name: String, password: String? = nil) async throws {
        let body = try JSONEncoder().encode(
            LinkedFolderOperation(action: action, name: name, password: password)
        )
        let response: OperationResult = try await request(path: "/api/linked-folders", body: body)
        guard response.ok else { throw ConnectionError.server("Сервер не подключил папку") }
        linkedRevision += 1
    }

    func linkedFiles(folder: String, kind: String) async throws -> [CloudFile] {
        var components = URLComponents()
        components.path = "/api/linked-files"
        components.queryItems = [
            URLQueryItem(name: "folder", value: folder),
            URLQueryItem(name: "kind", value: kind),
        ]
        guard let path = components.string else { throw ConnectionError.invalidAddress }
        let response: CloudFiles = try await request(path: path)
        return response.files
    }

    func changeAlbum(
        action: String, id: String? = nil, name: String? = nil, item: CloudAlbumItem? = nil
    ) async throws -> [CloudAlbum] {
        let operation = AlbumOperation(action: action, id: id, name: name, item: item)
        let body = try JSONEncoder().encode(operation)
        let response: CloudAlbums = try await request(path: "/api/albums", body: body)
        return response.albums
    }

    func mediaURL(for file: CloudFile) -> URL? {
        guard file.url.hasPrefix("/media/") || file.url.hasPrefix("/linked/") else { return nil }
        guard let baseURL else { return nil }
        return Self.serverURL(baseURL: baseURL, path: file.url)
    }

    func thumbnail(
        for file: CloudFile, maxPixels: Int = 400, fallbackToOriginal: Bool = true
    ) async throws -> UIImage {
        guard let url = mediaURL(for: file) else { throw ConnectionError.invalidAddress }
        let current = thumbnails
        let image = try await current.photo(
            url: url, file: file, session: session, scope: deviceName, maxPixels: maxPixels,
            fallbackToOriginal: fallbackToOriginal, supportsThumbnails: supportsThumbnails,
            allowPreview: isConnected && maxPixels == 400
        )
        guard current === thumbnails else { throw CancellationError() }
        return image
    }

    func videoThumbnail(url: URL) async throws -> (UIImage, TimeInterval?) {
        try await thumbnails.video(url: url)
    }

    func videoDuration(for file: CloudFile) async throws -> TimeInterval? {
        guard let url = mediaURL(for: file) else { throw ConnectionError.invalidAddress }
        return try await thumbnails.videoDuration(url: url, file: file, scope: deviceName)
    }

    func clearThumbnails() {
        let previous = thumbnails
        thumbnails = CloudThumbnails()
        Task { await previous.clear() }
    }

    func saveToPhotoLibrary(_ file: CloudFile, isVideo: Bool) async throws {
        let retry = TransferRetry(
            address: address, deviceName: deviceName, file: file, mode: isVideo ? "video" : "photo"
        )
        let transfer = transfers.start(name: file.name, direction: "NAS → Телефон", retry: retry)
        do {
            try await importToPhotoLibrary(file, isVideo: isVideo, transfer: transfer)
            transfers.finish(transfer)
        } catch {
            transfers.finish(transfer, error: error)
            throw error
        }
    }

    private func importToPhotoLibrary(
        _ file: CloudFile, isVideo: Bool, transfer: UUID
    ) async throws {
        guard let url = mediaURL(for: file) else { throw ConnectionError.invalidAddress }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else {
            throw ConnectionError.server("Нет разрешения на сохранение в медиатеку")
        }
        let (download, response) = try await downloadTracked(url, transfer: transfer)
        defer { removeTemporaryFile(download) }
        try validate(response, data: Data())
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { removeTemporaryDirectory(directory) }
        let destination = directory
            .appendingPathComponent((file.name as NSString).lastPathComponent)
        try FileManager.default.moveItem(at: download, to: destination)
        let timestamp = file.modifiedAtMs / 1000
        let date = timestamp.isFinite && timestamp > 0
            && timestamp < Date.distantFuture.timeIntervalSince1970
            ? Date(timeIntervalSince1970: timestamp) : nil
        try await PHPhotoLibrary.shared().performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            creation.creationDate = date
            creation.addResource(
                with: isVideo ? .video : .photo, fileURL: destination, options: nil
            )
        }
    }

    func offlineURL(for file: CloudFile) throws -> URL {
        let documents = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let key = Data("\(address):\(deviceName):\(file.url)".utf8)
        let digest = SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined()
        let name = (file.name as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else {
            throw ConnectionError.server("Некорректное имя файла")
        }
        return documents.appendingPathComponent("Offline").appendingPathComponent(digest)
            .appendingPathComponent(name)
    }

    func downloadFile(_ file: CloudFile) async throws -> URL {
        let retry = TransferRetry(
            address: address, deviceName: deviceName, file: file, mode: "offline"
        )
        let transfer = transfers.start(name: file.name, direction: "NAS → Телефон", retry: retry)
        do {
            let url = try await downloadToOffline(file, transfer: transfer)
            transfers.finish(transfer)
            return url
        } catch {
            transfers.finish(transfer, error: error)
            throw error
        }
    }

    func downloadForSharing(_ file: CloudFile, directory: URL) async throws -> URL {
        guard let url = mediaURL(for: file) else { throw ConnectionError.invalidAddress }
        let name = (file.name as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else {
            throw ConnectionError.server("Некорректное имя файла")
        }
        let folder = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (download, response) = try await session.download(from: url)
        defer { removeTemporaryFile(download) }
        try validate(response, data: Data())
        let destination = folder.appendingPathComponent(name)
        try FileManager.default.moveItem(at: download, to: destination)
        return destination
    }

    func retryDownload(_ retry: TransferRetry) async throws {
        guard isConnected, address == retry.address, deviceName == retry.deviceName else {
            throw ConnectionError.server("Подключитесь к исходной папке и повторите попытку")
        }
        switch retry.mode {
        case "photo": try await saveToPhotoLibrary(retry.file, isVideo: false)
        case "video": try await saveToPhotoLibrary(retry.file, isVideo: true)
        case "offline": _ = try await downloadFile(retry.file)
        default: throw ConnectionError.server("Неизвестный тип передачи")
        }
    }

    private func downloadToOffline(_ file: CloudFile, transfer: UUID) async throws -> URL {
        guard let url = mediaURL(for: file) else { throw ConnectionError.invalidAddress }
        let destination = try offlineURL(for: file)
        let (download, response) = try await downloadTracked(url, transfer: transfer)
        defer { removeTemporaryFile(download) }
        try validate(response, data: Data())
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = try availableOfflineURL(destination)
        try FileManager.default.moveItem(at: download, to: target)
        return target
    }

    private func availableOfflineURL(_ destination: URL) throws -> URL {
        guard FileManager.default.fileExists(atPath: destination.path) else { return destination }
        let folder = destination.deletingLastPathComponent()
        let stem = destination.deletingPathExtension().lastPathComponent
        let ext = destination.pathExtension
        for number in 2...maximumOfflineCopies {
            let name = ext.isEmpty ? "\(stem) (\(number))" : "\(stem) (\(number)).\(ext)"
            let candidate = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        throw ConnectionError.server("Слишком много локальных копий этого файла")
    }

    func uploadFile(at url: URL, checkForDuplicate: Bool = true) async throws -> Bool {
        guard let baseURL else { throw ConnectionError.invalidAddress }
        let values = try url.resourceValues(
            forKeys: [.fileSizeKey, .contentTypeKey, .contentModificationDateKey]
        )
        guard let size = values.fileSize,
              let encodedName = url.lastPathComponent.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%"))
              ) else {
            throw ConnectionError.server("Не удалось прочитать сведения о файле")
        }
        let contentType = values.contentType?.preferredMIMEType ?? "application/octet-stream"
        let handle = try FileHandle(forReadingFrom: url)
        let head: Data
        do {
            head = try handle.read(upToCount: 64 * 1024) ?? Data()
            try handle.close()
        } catch {
            do {
                try handle.close()
            } catch {
                NSLog("Не удалось закрыть файл после ошибки чтения: %@", error.localizedDescription)
            }
            throw error
        }
        if checkForDuplicate {
            let exists = try await alreadyUploaded(
                baseURL: baseURL, name: encodedName, size: size,
                contentType: contentType, head: head
            )
            if exists { return false }
        }

        let uploaded = try await sendFile(
            at: url, baseURL: baseURL, encodedName: encodedName,
            contentType: contentType, modifiedAt: values.contentModificationDate
        )
        if uploaded.kind == "photo" || uploaded.kind == "video" { galleryDidChange() }
        return true
    }

    func uploadOriginal(at url: URL) async throws -> UploadedFile {
        guard let baseURL else { throw ConnectionError.invalidAddress }
        let values = try url.resourceValues(forKeys: [.contentTypeKey, .contentModificationDateKey])
        guard let name = url.lastPathComponent.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/%"))
        ) else { throw ConnectionError.server("Не удалось прочитать имя файла") }
        return try await sendFile(
            at: url, baseURL: baseURL, encodedName: name,
            contentType: values.contentType?.preferredMIMEType ?? "application/octet-stream",
            modifiedAt: values.contentModificationDate, background: useBackgroundUploads
        )
    }

    private func sendFile(
        at url: URL, baseURL: URL, encodedName: String, contentType: String, modifiedAt: Date?,
        background: Bool = false
    ) async throws -> UploadedFile {
        let transfer = transfers.start(name: url.lastPathComponent, direction: "Телефон → NAS")
        do {
            let saved = try await performUpload(
                at: url, baseURL: baseURL, encodedName: encodedName,
                contentType: contentType, modifiedAt: modifiedAt, transfer: transfer,
                background: background
            )
            transfers.finish(transfer)
            return saved
        } catch {
            transfers.finish(transfer, error: error)
            throw error
        }
    }

    private func performUpload(
        at url: URL, baseURL: URL, encodedName: String, contentType: String,
        modifiedAt: Date?, transfer: UUID, background: Bool
    ) async throws -> UploadedFile {
        var upload = URLRequest(url: baseURL.appendingPathComponent("api/upload"))
        upload.httpMethod = "POST"
        upload.setValue(encodedName, forHTTPHeaderField: "X-File-Name")
        upload.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if let date = modifiedAt {
            upload.setValue(String(Int64(date.timeIntervalSince1970 * 1000)),
                            forHTTPHeaderField: "X-File-Modified")
        }
        let (data, response): (Data, URLResponse)
        if background {
            (data, response) = try await withTaskCancellationHandler {
                try await BackgroundUploader.shared.upload(request: upload, file: url) { task in
                    transfers.bind(task, to: transfer)
                }
            } onCancel: {
                Task { @MainActor in self.transfers.cancel(transfer, byUser: false) }
            }
        } else {
            (data, response) = try await uploadTracked(upload, file: url, transfer: transfer)
        }
        try validate(response, data: data)
        let saved = try JSONDecoder().decode(SavedUpload.self, from: data)
        guard ["photo", "video", "file"].contains(saved.kind), !saved.name.isEmpty else {
            throw ConnectionError.server("Сервер вернул неверные данные о сохранённом файле")
        }
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values.fileSize else {
            throw ConnectionError.server("Не удалось определить размер отправленного файла")
        }
        return UploadedFile(kind: saved.kind, name: saved.name, size: Int64(size))
    }

    private func uploadTracked(
        _ request: URLRequest, file: URL, transfer: UUID
    ) async throws -> (Data, URLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = uploadSession.uploadTask(with: request, fromFile: file) {
                    data, response, error in
                    if let error { continuation.resume(throwing: error); return }
                    guard let data, let response else {
                        continuation.resume(throwing: ConnectionError.server("Нет ответа сервера"))
                        return
                    }
                    continuation.resume(returning: (data, response))
                }
                transfers.bind(task, to: transfer)
                if Task.isCancelled { task.cancel() }
                else { task.resume() }
            }
        } onCancel: {
            Task { @MainActor in self.transfers.cancel(transfer, byUser: false) }
        }
    }

    private func downloadTracked(_ url: URL, transfer: UUID) async throws -> (URL, URLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.downloadTask(with: url) { location, response, error in
                    if let error { continuation.resume(throwing: error); return }
                    guard let location, let response else {
                        continuation.resume(throwing: ConnectionError.server("Нет ответа сервера"))
                        return
                    }
                    let temporary = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString)
                    do {
                        try FileManager.default.moveItem(at: location, to: temporary)
                        continuation.resume(returning: (temporary, response))
                    } catch { continuation.resume(throwing: error) }
                }
                transfers.bind(task, to: transfer)
                if Task.isCancelled { task.cancel() }
                else { task.resume() }
            }
        } onCancel: {
            Task { @MainActor in self.transfers.cancel(transfer, byUser: false) }
        }
    }

    private func alreadyUploaded(
        baseURL: URL, name: String, size: Int, contentType: String, head: Data
    ) async throws -> Bool {
        var check = URLRequest(url: baseURL.appendingPathComponent("api/upload/check"))
        check.httpMethod = "POST"
        check.setValue(name, forHTTPHeaderField: "X-File-Name")
        check.setValue(String(size), forHTTPHeaderField: "X-File-Size")
        check.setValue(contentType, forHTTPHeaderField: "Content-Type")
        check.httpBody = head
        let (checkData, checkResponse) = try await uploadSession.data(for: check)
        try validate(checkResponse, data: checkData)
        return try JSONDecoder().decode(UploadCheck.self, from: checkData).exists
    }

    private func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw ConnectionError.server("Сервер вернул неизвестный ответ")
        }
        guard (200..<300).contains(http.statusCode) else {
            if [401, 403, 423].contains(http.statusCode) { clearThumbnails() }
            let message = (try? JSONDecoder().decode(ServerError.self, from: data).error)
                ?? "Ошибка сервера: \(http.statusCode)"
            throw ConnectionError.server(message)
        }
    }

    private func request<Response: Decodable>(
        path: String, body: Data? = nil, method: String = "POST"
    ) async throws -> Response {
        guard let baseURL,
              let url = Self.serverURL(baseURL: baseURL, path: path) else {
            throw ConnectionError.invalidAddress
        }
        var request = URLRequest(url: url)
        // Без этого недоступный адрес (например, локальный вне дома) висит минуту.
        request.timeoutInterval = 10
        if let body {
            request.httpMethod = method
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        try validate(response, data: data)
        return try await Self.decodeResponse(data)
    }

    nonisolated private static func decodeResponse<Response: Decodable>(
        _ data: Data
    ) async throws -> Response {
        try Task.checkCancellation()
        return try JSONDecoder().decode(Response.self, from: data)
    }
}

private struct CurrentDevice: Decodable {
    let name: String
    let isLocked: Bool
    let isUnlocked: Bool
}

private struct FolderPasswordResponse: Decodable {
    let isLocked: Bool
}

private struct RegisteredDevice: Decodable {
    let name: String
}

private struct Registration: Encodable {
    let name: String
    let claimExisting: Bool
    let password: String
}

private struct UnlockResponse: Decodable {
    let isUnlocked: Bool
}

private struct UploadCheck: Decodable {
    let exists: Bool
}
