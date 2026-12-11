import BackgroundTasks
import Foundation
import Observation
import Photos
import UIKit

struct BackupRecord: Codable {
    let version: String
    let files: [UploadedFile]
}

struct BackupPhotoReadError: LocalizedError {
    let name: String
    let underlying: NSError

    var errorDescription: String? {
        "Не удалось получить оригинал «\(name)»: "
            + "\(underlying.domain) (\(underlying.code)), \(underlying.localizedDescription)"
    }
}

@MainActor
@Observable
final class MediaBackup {
    static let taskIdentifier = "com.homedrop.personal.backup"
    private static let minimumInterval: TimeInterval = 24 * 60 * 60
    private static let maximumPhotoReadFailures = 10
    private static let photoReadAttempts = 2
    private let connection: CloudConnection
    private let defaults: UserDefaults
    private let manualRequestKey = "manualBackupPending"
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var backgroundTimeExpired = false

    var isRunning = false
    var status = "Резервное копирование ещё не запускалось"
    var completedCount = 0
    var totalCount = 0
    var uploadedCount = 0
    var hasPendingManualBackup: Bool { defaults.bool(forKey: manualRequestKey) }
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: "backupEnabled")
            if isEnabled { schedule() }
            else if !hasPendingManualBackup {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
            }
        }
    }

    init(connection: CloudConnection, defaults: UserDefaults = .standard) {
        self.connection = connection
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: "backupEnabled")
    }

    func schedule() {
        guard isEnabled || hasPendingManualBackup else { return }
        let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = hasPendingManualBackup
            ? Date() : Date().addingTimeInterval(Self.minimumInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            status = "Не удалось запланировать фоновое копирование: \(error.localizedDescription)"
        }
    }

    func runIfDue() async {
        guard isEnabled || hasPendingManualBackup else { return }
        let last = defaults.object(forKey: completionKey) as? Date ?? .distantPast
        if hasPendingManualBackup || Date().timeIntervalSince(last) >= Self.minimumInterval {
            await run()
        }
    }

    func runNow() async {
        guard !isRunning else { return }
        defaults.set(true, forKey: manualRequestKey)
        schedule()
        await run()
    }

    @discardableResult
    func run() async -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        uploadedCount = 0
        backgroundTimeExpired = false
        beginBackgroundTime()
        defer {
            endBackgroundTime()
            isRunning = false
            if uploadedCount > 0 { connection.mediaRevision += 1 }
            if hasPendingManualBackup { schedule() }
            if backgroundTimeExpired && UIApplication.shared.applicationState == .active {
                Task { await runIfDue() }
            }
        }
        do {
            let authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard authorization == .authorized else {
                throw ConnectionError.server("Для резервной копии нужен полный доступ к медиатеке.")
            }
            await connection.connect()
            if connection.needsUnlock && !connection.deviceName.isEmpty {
                let password = try FolderPasswordStore().load(
                    address: connection.address, device: connection.deviceName
                )
                if let password { await connection.unlock(password: password) }
            }
            guard connection.isConnected else {
                throw ConnectionError.server(connection.errorMessage ?? "Сервер недоступен")
            }
            var index = try readIndex()
            async let photos = connection.files(kind: "photo")
            async let videos = connection.files(kind: "video")
            async let other = connection.files(kind: "file")
            let (photoFiles, videoFiles, otherFiles) = try await (photos, videos, other)
            var stored = Set(photoFiles.map {
                UploadedFile(kind: "photo", name: $0.name, size: $0.size)
            })
            stored.formUnion(videoFiles.map {
                UploadedFile(kind: "video", name: $0.name, size: $0.size)
            })
            stored.formUnion(otherFiles.map {
                UploadedFile(kind: "file", name: $0.name, size: $0.size)
            })
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            options.predicate = NSPredicate(
                format: "mediaType == %d OR mediaType == %d",
                PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
            )
            let result = PHAsset.fetchAssets(with: options)
            totalCount = result.count
            completedCount = 0
            uploadedCount = 0
            var failedCount = 0
            var lastPhotoError: BackupPhotoReadError?
            for position in 0..<result.count {
                try Task.checkCancellation()
                if backgroundTimeExpired {
                    throw ConnectionError.server(
                        "iOS приостановила копирование; оно продолжится при следующем запуске."
                    )
                }
                let asset = result.object(at: position)
                let version = asset.modificationDate?.timeIntervalSince1970.description
                    ?? "original"
                if Self.needsBackup(
                    record: index[asset.localIdentifier], version: version, stored: stored
                ) {
                    do {
                        let uploaded = try await upload(asset: asset)
                        index[asset.localIdentifier] = BackupRecord(version: version, files: uploaded)
                        try writeIndex(index)
                        stored.formUnion(uploaded)
                        uploadedCount += 1
                    } catch let photoError as BackupPhotoReadError {
                        if backgroundTimeExpired { throw photoError }
                        failedCount += 1
                        lastPhotoError = photoError
                    }
                }
                completedCount += 1
                status = "Проверено \(completedCount) из \(totalCount), "
                    + "скопировано \(uploadedCount), ошибок \(failedCount)"
                if failedCount >= Self.maximumPhotoReadFailures { break }
            }
            if let lastPhotoError {
                status = "Проверено \(completedCount) из \(totalCount), "
                    + "скопировано \(uploadedCount), не удалось прочитать \(failedCount). "
                    + "Они будут проверены снова. \(lastPhotoError.localizedDescription)"
                return false
            }
            defaults.set(Date(), forKey: completionKey)
            defaults.set(false, forKey: manualRequestKey)
            if !isEnabled {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
            }
            status = "Готово: проверено \(completedCount), скопировано \(uploadedCount)"
            return true
        } catch {
            status = "Резервное копирование остановлено: \(error.localizedDescription)"
            return false
        }
    }

    private func beginBackgroundTime() {
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "HomeDrop backup") {
            [weak self] in
            guard let self else { return }
            self.backgroundTimeExpired = true
            self.status = "iOS приостановила копирование; оно продолжится при следующем запуске."
            self.endBackgroundTime()
        }
    }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    static func needsBackup(
        record: BackupRecord?, version: String, stored: Set<UploadedFile>
    ) -> Bool {
        guard let record, record.version == version, !record.files.isEmpty else { return true }
        return !record.files.allSatisfy { stored.contains($0) }
    }

    private var completionKey: String {
        "backupCompletedAt:\(connection.address):\(connection.deviceName)"
    }

    private var indexKey: String {
        "backupIndexV2:\(connection.address):\(connection.deviceName)"
    }

    var requiresBackupRescan: Bool {
        let oldKey = "backupIndex:\(connection.address):\(connection.deviceName)"
        return defaults.object(forKey: oldKey) != nil && defaults.object(forKey: indexKey) == nil
    }

    private func readIndex() throws -> [String: BackupRecord] {
        guard let value = defaults.object(forKey: indexKey) else { return [:] }
        guard let data = value as? Data else {
            throw ConnectionError.server("Журнал резервного копирования повреждён")
        }
        return try JSONDecoder().decode([String: BackupRecord].self, from: data)
    }

    private func writeIndex(_ index: [String: BackupRecord]) throws {
        defaults.set(try JSONEncoder().encode(index), forKey: indexKey)
    }

    func uploadSelected(asset: PHAsset) async throws {
        guard !isRunning else {
            throw ConnectionError.server("Другая передача медиатеки уже выполняется")
        }
        isRunning = true
        defer { isRunning = false }
        let files = try await upload(asset: asset)
        var index = try readIndex()
        let version = asset.modificationDate?.timeIntervalSince1970.description ?? "original"
        index[asset.localIdentifier] = BackupRecord(version: version, files: files)
        try writeIndex(index)
        connection.mediaRevision += 1
    }

    private func upload(asset: PHAsset) async throws -> [UploadedFile] {
        guard connection.isConnected else {
            throw ConnectionError.server("Подключитесь к HomeDrop в настройках")
        }
        let resources = PHAssetResource.assetResources(for: asset).filter {
            [.photo, .video, .pairedVideo, .alternatePhoto].contains($0.type)
        }
        guard !resources.isEmpty else {
            throw ConnectionError.server("Не удалось получить оригинал медиаматериала")
        }
        var uploaded: [UploadedFile] = []
        for resource in resources {
            try Task.checkCancellation()
            uploaded.append(try await upload(resource: resource, date: asset.creationDate))
        }
        return uploaded
    }

    private func upload(resource: PHAssetResource, date: Date?) async throws -> UploadedFile {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { removeTemporaryDirectory(directory) }
        let name = (resource.originalFilename as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else {
            throw ConnectionError.server("Некорректное имя медиаматериала")
        }
        let file = directory.appendingPathComponent(name)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await Self.readPhotoResource(name: name) {
            try await PHAssetResourceManager.default().writeData(
                for: resource, toFile: file, options: options
            )
        } prepareRetry: {
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
        }
        if let date {
            try FileManager.default.setAttributes(
                [.modificationDate: date], ofItemAtPath: file.path
            )
        }
        try Task.checkCancellation()
        return try await connection.uploadOriginal(at: file)
    }

    static func readPhotoResource(
        name: String, operation: () async throws -> Void, prepareRetry: () throws -> Void
    ) async throws {
        for attempt in 1...Self.photoReadAttempts {
            do {
                try await operation()
                return
            } catch {
                let underlying = error as NSError
                guard underlying.domain == PHPhotosErrorDomain else { throw error }
                if attempt == Self.photoReadAttempts {
                    throw BackupPhotoReadError(name: name, underlying: underlying)
                }
                try prepareRetry()
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
}
