import Foundation
import XCTest
@testable import HomeDrop

private final class FakeServer: URLProtocol {
    static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        let path = request.url?.path ?? ""
        let responseBody: String
        switch path {
        case "/api/me":
            responseBody = #"{"name":"Test iPhone","isLocked":false,"isUnlocked":true}"#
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
        default:
            responseBody = "{}"
        }
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: nil
              ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(responseBody.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class CloudConnectionAPITests: XCTestCase {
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
}
