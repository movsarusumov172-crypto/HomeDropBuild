import Foundation
import Observation

@MainActor
@Observable
final class CloudLibrary {
    private(set) var files: [CloudMedia] = []
    private(set) var lockedFolders: [String] = []
    private(set) var error: String?
    private(set) var loading = false
    private(set) var loadingMore = false
    private(set) var changeVersion = 0
    private(set) var scope = ""
    private var revision = ""
    private var loadID = UUID()
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    static func scope(for connection: CloudConnection) -> String {
        "\(connection.address)|\(connection.deviceName)"
    }

    func startIfNeeded(connection: CloudConnection) {
        let nextScope = Self.scope(for: connection)
        let nextRevision = "\(nextScope)|\(connection.isConnected)|"
            + "\(connection.linkedRevision)|\(connection.mediaRevision)"
        guard nextRevision != revision else { return }
        beginLoad(connection: connection, scope: nextScope, revision: nextRevision)
    }

    func refresh(connection: CloudConnection) async {
        let nextScope = Self.scope(for: connection)
        let nextRevision = "\(nextScope)|\(connection.isConnected)|"
            + "\(connection.linkedRevision)|\(connection.mediaRevision)"
        beginLoad(connection: connection, scope: nextScope, revision: nextRevision)
        await loadTask?.value
    }

    private func beginLoad(connection: CloudConnection, scope: String, revision: String) {
        loadTask?.cancel()
        self.revision = revision
        self.scope = scope
        let id = UUID()
        loadID = id
        files = []
        lockedFolders = []
        error = nil
        loadingMore = false
        changeVersion += 1
        guard connection.isConnected else {
            loading = false
            error = "Подключите устройство к серверу в настройках."
            return
        }
        loading = true
        loadTask = Task { await load(connection: connection, id: id) }
    }

    private func load(connection: CloudConnection, id: UUID) async {
        defer {
            if loadID == id { loading = false; loadingMore = false }
        }
        do {
            var cursor: String?
            repeat {
                let page = try await connection.libraryPage(cursor: cursor)
                try Task.checkCancellation()
                guard loadID == id else { return }
                guard page.files.allSatisfy({ $0.kind == "photo" || $0.kind == "video" }) else {
                    throw ConnectionError.server("Сервер вернул неизвестный тип медиафайла")
                }
                let olderFiles = page.files.reversed().map {
                    CloudMedia(file: $0.file, isVideo: $0.kind == "video")
                }
                files.insert(contentsOf: olderFiles, at: 0)
                lockedFolders = page.lockedFolders
                cursor = page.nextCursor
                loading = false
                loadingMore = cursor != nil
                error = nil
                changeVersion += 1
                if cursor != nil { try await Task.sleep(nanoseconds: 100_000_000) }
            } while cursor != nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, loadID == id else { return }
            self.error = error.localizedDescription
        }
    }
}
