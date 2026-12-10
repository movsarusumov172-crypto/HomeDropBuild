import Foundation
import XCTest
@testable import HomeDrop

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
}
