import XCTest
@testable import HomeDrop

@MainActor
final class MediaBackupTests: XCTestCase {
    func testNewAndChangedAssetsNeedBackup() {
        XCTAssertTrue(MediaBackup.needsBackup(storedVersion: nil, version: "1"))
        XCTAssertTrue(MediaBackup.needsBackup(storedVersion: "1", version: "2"))
        XCTAssertFalse(MediaBackup.needsBackup(storedVersion: "1", version: "1"))
    }
}
