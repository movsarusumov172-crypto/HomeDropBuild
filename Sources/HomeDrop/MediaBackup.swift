import BackgroundTasks
import Foundation
import Observation
import Photos

@MainActor
@Observable
final class MediaBackup {
    static let taskIdentifier = "com.homedrop.personal.backup"
    private static let minimumInterval: TimeInterval = 24 * 60 * 60
    private let connection: CloudConnection
    private let defaults: UserDefaults

    var isRunning = false
    var status = "Резервное копирование ещё не запускалось"
    var completedCount = 0
    var totalCount = 0

    init(connection: CloudConnection, defaults: UserDefaults = .standard) {
        self.connection = connection
        self.defaults = defaults
    }

    var isEnabled: Bool {
        get { defaults.bool(forKey: "backupEnabled") }
        set {
            defaults.set(newValue, forKey: "backupEnabled")
            if newValue { schedule() }
            else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier) }
        }
    }

    func schedule() {
        guard isEnabled else { return }
        let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = Date().addingTimeInterval(Self.minimumInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            status = "Не удалось запланировать фоновое копирование: \(error.localizedDescription)"
        }
    }

    func runIfDue() async {
        guard isEnabled else { return }
        let last = defaults.object(forKey: completionKey) as? Date ?? .distantPast
        if Date().timeIntervalSince(last) >= Self.minimumInterval { await run() }
    }

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            let authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard authorization == .authorized else {
                throw ConnectionError.server("Для резервной копии нужен полный доступ к медиатеке.")
            }
            await connection.connect()
            guard connection.isConnected else {
                throw ConnectionError.server(connection.errorMessage ?? "Сервер недоступен")
            }
            let indexKey = "backupIndex:\(connection.address):\(connection.deviceName)"
            var index = defaults.dictionary(forKey: indexKey) as? [String: String] ?? [:]
            let result = PHAsset.fetchAssets(with: nil)
            totalCount = result.count
            completedCount = 0
            for position in 0..<result.count {
                try Task.checkCancellation()
                let asset = result.object(at: position)
                let version = asset.modificationDate?.timeIntervalSince1970.description ?? "original"
                if index[asset.localIdentifier] != version {
                    try await upload(asset: asset)
                    index[asset.localIdentifier] = version
                    defaults.set(index, forKey: indexKey)
                }
                completedCount += 1
                status = "Проверено \(completedCount) из \(totalCount)"
            }
            defaults.set(Date(), forKey: completionKey)
            status = "Резервное копирование завершено: \(completedCount) материалов"
        } catch {
            status = "Резервное копирование остановлено: \(error.localizedDescription)"
        }
    }

    private var completionKey: String {
        "backupCompletedAt:\(connection.address):\(connection.deviceName)"
    }

    func upload(asset: PHAsset) async throws {
        let resources = PHAssetResource.assetResources(for: asset).filter {
            [.photo, .video, .pairedVideo, .alternatePhoto].contains($0.type)
        }
        guard !resources.isEmpty else {
            throw ConnectionError.server("Не удалось получить оригинал медиаматериала")
        }
        for resource in resources {
            try Task.checkCancellation()
            try await upload(resource: resource, date: asset.creationDate)
        }
    }

    private func upload(resource: PHAssetResource, date: Date?) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let name = (resource.originalFilename as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else {
            throw ConnectionError.server("Некорректное имя медиаматериала")
        }
        let file = directory.appendingPathComponent(name)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options)
        if let date {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        try Task.checkCancellation()
        _ = try await connection.uploadFile(at: file, checkForDuplicate: false)
    }
}
