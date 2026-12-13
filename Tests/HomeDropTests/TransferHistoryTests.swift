import Foundation
import XCTest
@testable import HomeDrop

private final class PendingTransferProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

@MainActor
final class TransferHistoryTests: XCTestCase {
    func testPersistsCompletedAndMarksUnfinishedTransferInterrupted() throws {
        let suite = "HomeDropTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = TransferHistory(defaults: defaults)
        let completed = history.start(name: "one.jpg", direction: "Телефон → NAS")
        history.finish(completed)
        _ = history.start(name: "two.jpg", direction: "NAS → Телефон")

        let restored = TransferHistory(defaults: defaults)
        XCTAssertEqual(restored.records.map(\.status), ["interrupted", "completed"])
    }

    func testPauseResumeAndCancelControlAnActiveTask() throws {
        let suite = "HomeDropTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PendingTransferProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let history = TransferHistory(defaults: defaults)
        let id = history.start(name: "one.jpg", direction: "Телефон → NAS")
        let url = try XCTUnwrap(URL(string: "http://example.test/"))
        let task = session.dataTask(with: url)
        history.bind(task, to: id)
        task.resume()
        history.pause(id)
        XCTAssertEqual(history.records.first?.status, "paused")
        // Переход задачи в suspended происходит не мгновенно; без ожидания
        // resume молча пропускает и статус остаётся paused.
        let deadline = Date().addingTimeInterval(5)
        while task.state != .suspended && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(task.state, .suspended)
        history.resume(id)
        XCTAssertEqual(history.records.first?.status, "active")
        history.cancel(id, byUser: true)
        history.finish(id, error: URLError(.cancelled))
        XCTAssertEqual(history.records.first?.status, "cancelled")
    }
}
