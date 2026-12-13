import Foundation
import UIKit
import XCTest
@testable import HomeDrop

private final class FakeServer: URLProtocol {
    static var requests: [URLRequest] = []
    static var imageData = Data()
    static var cacheControl: String?
    static var lastModified: String?
    static var thumbnailFailures = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        let path = request.url?.path ?? ""
        if request.url?.host == "unreachable.test" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let responseBody: String
        switch path {
        case "/api/device-folders":
            responseBody = #"{"folders":[{"name":"Телефон","isLocked":true}]}"#
        case "/api/me":
            responseBody = #"{"name":"Test iPhone","isLocked":false,"isUnlocked":true}"#
        case "/api/devices":
            responseBody = #"{"name":"Test iPhone"}"#
        case "/api/password":
            responseBody = #"{"isLocked":true}"#
        case "/api/library":
            let query = request.url.flatMap {
                URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems
            }
            if query?.contains(where: { $0.name == "cursor" }) == true {
                responseBody = #"{"files":[{"name":"old.jpg","size":3,"modifiedAtMs":1,"#
                    + #""url":"/media/photo/old.jpg","kind":"photo"}],"#
                    + #""nextCursor":null,"lockedFolders":[]}"#
            } else {
                responseBody = #"{"files":[{"name":"new.jpg","size":3,"modifiedAtMs":2,"#
                    + #""url":"/media/photo/new.jpg","kind":"photo"}],"#
                    + #""nextCursor":"next-page","lockedFolders":[],"supportsThumbnails":true}"#
            }
        case "/api/upload/check":
            responseBody = #"{"exists":false}"#
        case "/api/upload":
            responseBody = #"{"kind":"photo","name":"test.jpg"}"#
        case "/api/albums":
            responseBody = #"{"albums":[{"id":"album-1","name":"Поездка","items":[]}]}"#
        case "/api/linked-folders":
            responseBody = #"{"folders":[{"name":"Семья","isUnlocked":true}]}"#
        case "/api/linked-files":
            responseBody = #"{"files":[{"name":"photo.jpg","size":3,"modifiedAtMs":1,"#
                + #""url":"/linked/family/media/photo/photo.jpg"}]}"#
        case "/api/trash":
            if request.httpMethod == "GET" {
                responseBody = #"{"files":[{"id":"entry","kind":"photo","name":"a.jpg","#
                    + #""deletedAt":"2026-01-01T00:00:00Z","size":3}]}"#
            } else {
                responseBody = #"{"ok":true}"#
            }
        case "/api/favorites":
            if request.httpMethod == "GET" {
                responseBody = #"{"items":[]}"#
            } else {
                responseBody = #"{"items":[{"kind":"photo","name":"a.jpg"}]}"#
            }
        case "/api/folders":
            if request.httpMethod == "GET" { responseBody = #"{"folders":["Документы"]}"# }
            else { responseBody = #"{"ok":true}"# }
        case "/api/files/copy":
            responseBody = #"{"ok":true}"#
        case "/api/files/move":
            responseBody = #"{"ok":true}"#
        case "/api/storage":
            responseBody = #"{"total":1000,"free":400,"available":300}"#
        default:
            responseBody = "{}"
        }
        var headers: [String: String] = [:]
        if request.value(forHTTPHeaderField: "X-HomeDrop-Preview") == "memory",
           request.url?.query == "thumbnail=1" {
            headers["X-HomeDrop-Thumbnail"] = "1"
            headers["X-HomeDrop-Preview"] = "memory"
        }
        if let cacheControl = Self.cacheControl { headers["Cache-Control"] = cacheControl }
        if let lastModified = Self.lastModified { headers["Last-Modified"] = lastModified }
        let notModified = Self.cacheControl == "private, no-cache"
            && request.value(forHTTPHeaderField: "If-Modified-Since") == Self.lastModified
            && Self.lastModified != nil
        var status = notModified ? 304 : 200
        if path == "/api/me", request.url?.host == "signed-out.test" {
            status = 401
        }
        if path == "/media/photo/sample.png" && Self.thumbnailFailures > 0 {
            Self.thumbnailFailures -= 1
            status = 503
        }
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: nil,
                headerFields: headers
              ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let data: Data
        if notModified { data = Data() }
        else if path == "/media/photo/sample.png" { data = Self.imageData }
        else { data = Data(responseBody.utf8) }
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class CloudConnectionAPITests: XCTestCase {
    func testSwitchingToCellularAndBackPreservesHomeAddressAndLibraryScope() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let connection = CloudConnection(session: session, uploadSession: session)
        let home = "http://192.168.0.57:8090"
        connection.address = home
        connection.fallbackAddress = "http://10.8.1.3:8090"
        FakeServer.requests = []
        await connection.networkChanged(cellularOnly: false)
        let scope = CloudLibrary.scope(for: connection)
        await connection.networkChanged(cellularOnly: true)
        XCTAssertEqual(connection.activeServer?.host, "10.8.1.3")
        XCTAssertEqual(CloudLibrary.scope(for: connection), scope)
        XCTAssertEqual(connection.address, home)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "serverAddress"), home)
        await connection.networkChanged(cellularOnly: false)
        XCTAssertEqual(connection.serverAddress, home)
        XCTAssertEqual(FakeServer.requests.compactMap { $0.url?.host },
                       ["192.168.0.57", "10.8.1.3", "192.168.0.57"])
    }

    func testTimeoutUsesVPNForFolderPickerAndLoginDoesNotFallThrough() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://unreachable.test"
        connection.fallbackAddress = "http://signed-out.test"
        FakeServer.requests = []
        await connection.connect()
        XCTAssertFalse(connection.isConnected)
        XCTAssertEqual(connection.activeServer?.host, "signed-out.test")
        _ = try await connection.deviceFolders()
        XCTAssertEqual(FakeServer.requests.compactMap { $0.url?.host },
                       ["unreachable.test", "signed-out.test", "signed-out.test"])
        connection.address = "http://signed-out.test"
        connection.fallbackAddress = "http://example.test"
        FakeServer.requests = []
        await connection.connect()
        XCTAssertFalse(connection.isConnected)
        XCTAssertEqual(FakeServer.requests.count, 1)
    }

    func testRestoresDefaultHomeOnlyWhenVPNOverwroteIt() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("http://10.8.1.3:8090", forKey: "serverAddress")
        defaults.set("http://10.8.1.3:8090", forKey: "serverFallbackAddress")
        // Пара старого VPN-адреса сразу мигрирует на домашний сервер.
        XCTAssertEqual(CloudConnection.savedPrimary(in: defaults), "http://192.168.0.57:8090")
        defaults.set(CloudConnection.internetServer, forKey: "serverAddress")
        defaults.set(CloudConnection.internetServer, forKey: "serverFallbackAddress")
        XCTAssertEqual(CloudConnection.savedPrimary(in: defaults), "http://192.168.0.57:8090")
        defaults.set("http://example.test", forKey: "serverAddress")
        XCTAssertEqual(CloudConnection.savedPrimary(in: defaults), "http://example.test")
    }

    func testLoadsLibraryPageAndPassesCursor() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.requests = []
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"

        let page = try await connection.libraryPage(cursor: "next-page")
        XCTAssertEqual(page.files.first?.file.name, "old.jpg")
        XCTAssertEqual(page.files.first?.kind, "photo")
        XCTAssertNil(page.nextCursor)
        let query = FakeServer.requests.last?.url.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems
        }
        XCTAssertEqual(query?.first { $0.name == "cursor" }?.value, "next-page")
        XCTAssertEqual(query?.first { $0.name == "limit" }?.value, "960")
    }

    func testLibraryKeepsLoadedPagesUntilSpaceChanges() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.requests = []
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        connection.deviceName = "First"
        connection.isConnected = true
        let library = CloudLibrary()

        await library.refresh(connection: connection)
        XCTAssertEqual(library.files.map(\.file.name), ["old.jpg", "new.jpg"])
        XCTAssertEqual(FakeServer.requests.count, 2)
        library.startIfNeeded(connection: connection)
        XCTAssertEqual(FakeServer.requests.count, 2)
        XCTAssertEqual(library.files.count, 2)

        let photo = try XCTUnwrap(library.files.first)
        _ = try await connection.toggleFavorite(photo.file, isVideo: false)
        let albumItems = try await library.primaryMedia(connection: connection)
        XCTAssertEqual(albumItems.map(\.file.name), ["old.jpg", "new.jpg"])
        XCTAssertEqual(FakeServer.requests.map(\.url?.path), [
            "/api/library", "/api/library", "/api/favorites"
        ])

        connection.galleryDidChange()
        library.startIfNeeded(connection: connection)
        XCTAssertEqual(library.files.count, 2)
        _ = try await library.primaryMedia(connection: connection)
        XCTAssertEqual(FakeServer.requests.count, 5)

        connection.deviceName = "Second"
        library.startIfNeeded(connection: connection)
        XCTAssertTrue(library.files.isEmpty)
        _ = try await library.primaryMedia(connection: connection)
        XCTAssertEqual(FakeServer.requests.count, 7)
        XCTAssertEqual(library.scope, CloudLibrary.scope(for: connection))
        connection.isConnected = false
        library.startIfNeeded(connection: connection)
        XCTAssertTrue(library.files.isEmpty)
    }

    func testSwitchingSpaceRefreshesMediaAndLinkedFolders() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        await connection.connect()

        let registered = await connection.register(
            name: "Test iPhone", claimExisting: true, password: ""
        )
        XCTAssertTrue(registered)
        XCTAssertEqual(connection.mediaRevision, 1)
        XCTAssertEqual(connection.linkedRevision, 1)
    }

    func testSetsSpacePasswordUsingPut() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.requests = []
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"

        try await connection.setFolderPassword("1234", currentPassword: "")
        let request = try XCTUnwrap(FakeServer.requests.first { $0.url?.path == "/api/password" })
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertTrue(connection.isConnected)
    }

    func testLoadsSpacesForNewDevice() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let spaces = try await connection.deviceFolders()
        XCTAssertEqual(spaces.map(\.name), ["Телефон"])
        XCTAssertEqual(spaces.first?.isLocked, true)
    }
    func testConnectAndUploadUseHomeDropAPI() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.requests = []
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"

        await connection.connect()
        XCTAssertTrue(connection.isConnected)
        XCTAssertEqual(connection.deviceName, "Test iPhone")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("test image".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let uploaded = try await connection.uploadFile(at: file)
        XCTAssertTrue(uploaded)
        XCTAssertEqual(FakeServer.requests.map { $0.url?.path }, [
            "/api/me", "/api/upload/check", "/api/upload"
        ])
    }

    func testLoadsAndCreatesAlbumsThroughAPI() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.requests = []
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"

        let albums = try await connection.albums()
        let created = try await connection.changeAlbum(action: "create", name: "Поездка")
        XCTAssertEqual(albums.first?.name, "Поездка")
        XCTAssertEqual(created.first?.id, "album-1")
        XCTAssertEqual(FakeServer.requests.map(\.httpMethod), ["GET", "POST"])
    }

    func testLoadsMediaFromLinkedFolder() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.requests = []
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"

        let folders = try await connection.linkedFolders()
        let files = try await connection.linkedFiles(folder: "Семья", kind: "photo")
        XCTAssertEqual(folders.first?.name, "Семья")
        XCTAssertEqual(files.first?.name, "photo.jpg")
        let query = FakeServer.requests.last?.url.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems
        }
        XCTAssertEqual(query?.first { $0.name == "folder" }?.value, "Семья")
    }

    func testTrashAndRestoreUseAPI() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.requests = []
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let file = CloudFile(name: "a.jpg", size: 3, modifiedAtMs: 1, url: "/media/photo/a.jpg")
        try await connection.moveToTrash(file, kind: "photo")
        let trash = try await connection.trash()
        XCTAssertEqual(trash.first?.name, "a.jpg")
        if let item = trash.first { try await connection.restoreTrash(item) }
        XCTAssertEqual(connection.mediaRevision, 2)
        XCTAssertEqual(connection.galleryRevision, 2)
        XCTAssertEqual(FakeServer.requests.map(\.httpMethod), ["POST", "GET", "POST"])
    }

    func testFavoriteToggleUsesAPI() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let file = CloudFile(name: "a.jpg", size: 3, modifiedAtMs: 1, url: "/media/photo/a.jpg")
        let before = try await connection.favorites()
        let after = try await connection.toggleFavorite(file, isVideo: false)
        XCTAssertTrue(before.isEmpty)
        XCTAssertEqual(after.first?.name, "a.jpg")
    }

    func testFolderCreationAndCopyUseAPI() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let folders = try await connection.folders()
        try await connection.createFolder(path: "Документы")
        try await connection.copyFile(source: "a.txt", destination: "Документы/b.txt")
        try await connection.moveFile(source: "a.txt", destination: "Документы/c.txt")
        XCTAssertEqual(folders, ["Документы"])
        XCTAssertEqual(connection.mediaRevision, 3)
    }

    func testReadsStorageCapacityFromServer() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let storage = try await connection.storageInfo()
        XCTAssertEqual(storage.total - storage.free, 600)
        XCTAssertEqual(storage.available, 300)
    }

    func testThumbnailDecodesLargeImageAtLimitedSize() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.imageData = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 600))
            .pngData { context in
                UIColor.purple.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
            }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let file = CloudFile(
            name: "sample.png", size: Int64(FakeServer.imageData.count),
            modifiedAtMs: 1, url: "/media/photo/sample.png"
        )
        _ = try await connection.libraryPage()
        FakeServer.requests = []
        let thumbnail = try await connection.thumbnail(for: file, fallbackToOriginal: false)
        XCTAssertEqual(FakeServer.requests.map(\.httpMethod), ["GET"])
        XCTAssertEqual(FakeServer.requests.first?.url?.query, "thumbnail=1")
        XCTAssertLessThanOrEqual(thumbnail.size.width, 400)
        XCTAssertLessThanOrEqual(thumbnail.size.height, 400)
    }

    func testThumbnailCacheRespectsFileChangesAndNoStore() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer {
            session.invalidateAndCancel()
            FakeServer.cacheControl = nil
            FakeServer.lastModified = nil
        }
        FakeServer.requests = []
        FakeServer.cacheControl = nil
        FakeServer.imageData = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20))
            .pngData { context in
                UIColor.purple.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let file = CloudFile(
            name: "sample.png", size: Int64(FakeServer.imageData.count),
            modifiedAtMs: 1, url: "/media/photo/sample.png"
        )
        _ = try await connection.thumbnail(for: file)
        _ = try await connection.thumbnail(for: file)
        XCTAssertEqual(FakeServer.requests.count, 1)
        let changed = CloudFile(
            name: file.name, size: file.size, modifiedAtMs: 2, url: file.url
        )
        _ = try await connection.thumbnail(for: changed)
        XCTAssertEqual(FakeServer.requests.count, 2)
        FakeServer.cacheControl = "no-store"
        let protected = CloudFile(
            name: file.name, size: file.size, modifiedAtMs: 3, url: file.url
        )
        _ = try await connection.thumbnail(for: protected)
        _ = try await connection.thumbnail(for: protected)
        XCTAssertEqual(FakeServer.requests.count, 4)

        FakeServer.cacheControl = "private, no-cache"
        FakeServer.lastModified = "Wed, 01 Jan 2025 00:00:00 GMT"
        let revalidated = CloudFile(
            name: file.name, size: file.size, modifiedAtMs: 4, url: file.url
        )
        _ = try await connection.thumbnail(for: revalidated)
        _ = try await connection.thumbnail(for: revalidated)
        XCTAssertEqual(FakeServer.requests.count, 6)
        XCTAssertEqual(
            FakeServer.requests.last?.value(forHTTPHeaderField: "If-Modified-Since"),
            FakeServer.lastModified
        )
    }

    func testGalleryReusesProtectedPreviewWithinAnOpenSpaceOnly() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer {
            session.invalidateAndCancel()
            FakeServer.cacheControl = nil
        }
        FakeServer.requests = []
        FakeServer.cacheControl = "no-store"
        FakeServer.imageData = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20))
            .pngData { context in context.fill(CGRect(x: 0, y: 0, width: 20, height: 20)) }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        connection.deviceName = "First"
        connection.isConnected = true
        let file = CloudFile(
            name: "sample.png", size: 20, modifiedAtMs: 1, url: "/media/photo/sample.png"
        )
        _ = try await connection.thumbnail(for: file)
        _ = try await connection.thumbnail(for: file)
        XCTAssertEqual(FakeServer.requests.count, 1)
        connection.clearThumbnails()
        _ = try await connection.thumbnail(for: file)
        XCTAssertEqual(FakeServer.requests.count, 2)
        connection.deviceName = "Second"
        _ = try await connection.thumbnail(for: file)
        XCTAssertEqual(FakeServer.requests.count, 3)
        _ = try await connection.thumbnail(for: file, maxPixels: 2400)
        _ = try await connection.thumbnail(for: file, maxPixels: 2400)
        XCTAssertEqual(FakeServer.requests.count, 5)
        XCTAssertNil(FakeServer.requests.last?.value(forHTTPHeaderField: "X-HomeDrop-Preview"))
    }

    func testThumbnailRetriesWhenServerIsBusy() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); FakeServer.thumbnailFailures = 0 }
        FakeServer.requests = []
        FakeServer.thumbnailFailures = 2
        FakeServer.imageData = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20))
            .pngData { context in
                UIColor.purple.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            }
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let file = CloudFile(
            name: "sample.png", size: Int64(FakeServer.imageData.count),
            modifiedAtMs: 1, url: "/media/photo/sample.png"
        )
        let image = try await connection.thumbnail(for: file)
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertLessThanOrEqual(image.size.width, 400)
        XCTAssertEqual(FakeServer.requests.count, 3)
    }

    func testDownloadsOfflineFileAndRecordsCompletion() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        FakeServer.imageData = Data("sample content".utf8)
        let connection = CloudConnection(session: session, uploadSession: session)
        connection.address = "http://example.test:8090"
        let file = CloudFile(
            name: "\(UUID().uuidString).png", size: Int64(FakeServer.imageData.count),
            modifiedAtMs: 1, url: "/media/photo/sample.png"
        )
        let downloaded = try await connection.downloadFile(file)
        defer { removeTemporaryDirectory(downloaded.deletingLastPathComponent()) }
        XCTAssertEqual(try Data(contentsOf: downloaded), FakeServer.imageData)
        let edited = Data("edited locally".utf8)
        try edited.write(to: downloaded)
        let second = try await connection.downloadFile(file)
        XCTAssertNotEqual(downloaded, second)
        XCTAssertEqual(try Data(contentsOf: downloaded), edited)
        XCTAssertEqual(try Data(contentsOf: second), FakeServer.imageData)
        XCTAssertEqual(connection.transfers.records.first?.status, "completed")
    }

    func testRetryRejectsDifferentServerOrDevice() async throws {
        let connection = CloudConnection()
        connection.address = "http://example.test:8090"
        connection.deviceName = "one"
        connection.isConnected = true
        let file = CloudFile(name: "a.jpg", size: 3, modifiedAtMs: 1, url: "/media/photo/a.jpg")
        let retry = TransferRetry(
            address: "http://example.test:8090", deviceName: "another", file: file, mode: "offline"
        )
        do {
            try await connection.retryDownload(retry)
            XCTFail("Повтор должен требовать исходное устройство")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("исходной папке"))
        }
    }
}
