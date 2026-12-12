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
        "\(connection.address)|\(connection.deviceName)|"
            + "\(connection.isConnected)|\(connection.linkedRevision)"
    }

    static func revision(for connection: CloudConnection) -> String {
        "\(scope(for: connection))|\(connection.galleryRevision)"
    }

    func startIfNeeded(connection: CloudConnection) {
        let nextScope = Self.scope(for: connection)
        let nextRevision = Self.revision(for: connection)
        guard nextRevision != revision else { return }
        beginLoad(connection: connection, scope: nextScope, revision: nextRevision)
    }

    func refresh(connection: CloudConnection) async {
        let nextScope = Self.scope(for: connection)
        let nextRevision = Self.revision(for: connection)
        beginLoad(connection: connection, scope: nextScope, revision: nextRevision)
        await loadTask?.value
    }

    func primaryMedia(connection: CloudConnection) async throws -> [CloudMedia] {
        startIfNeeded(connection: connection)
        let id = loadID
        await loadTask?.value
        try Task.checkCancellation()
        guard loadID == id, revision == Self.revision(for: connection) else {
            throw CancellationError()
        }
        if let error { throw ConnectionError.server(error) }
        return files.filter { $0.file.url.hasPrefix("/media/") }
    }

    private func beginLoad(connection: CloudConnection, scope: String, revision: String) {
        loadTask?.cancel()
        if self.scope != scope || !connection.isConnected {
            files = []
            lockedFolders = []
            changeVersion += 1
        }
        self.revision = revision
        self.scope = scope
        let id = UUID()
        loadID = id
        error = nil
        loadingMore = false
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
            var seenCursors = Set<String>()
            let replacing = !files.isEmpty
            var replacement: [CloudMedia] = []
            repeat {
                let page = try await connection.libraryPage(cursor: cursor)
                try Task.checkCancellation()
                guard loadID == id, revision == Self.revision(for: connection) else { return }
                if let next = page.nextCursor, !seenCursors.insert(next).inserted {
                    throw ConnectionError.server("Сервер повторил страницу медиатеки")
                }
                guard page.files.allSatisfy({ $0.kind == "photo" || $0.kind == "video" }) else {
                    throw ConnectionError.server("Сервер вернул неизвестный тип медиафайла")
                }
                let batch = page.files.map {
                    CloudMedia(file: $0.file, isVideo: $0.kind == "video")
                }
                cursor = page.nextCursor
                if replacing {
                    // Keep the current scroll target until its replacement is complete.
                    replacement.append(contentsOf: batch)
                    if cursor != nil { continue }
                    files = Array(replacement.reversed())
                } else {
                    files.insert(contentsOf: batch.reversed(), at: 0)
                }
                lockedFolders = page.lockedFolders
                loading = false
                loadingMore = cursor != nil
                error = nil
                changeVersion += 1
            } while cursor != nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, loadID == id else { return }
            if error is ConnectionError {
                files = []
                lockedFolders = []
                changeVersion += 1
            }
            self.error = error.localizedDescription
        }
    }
}
