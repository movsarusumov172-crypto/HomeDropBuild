import XCTest
@testable import HomeDrop

@MainActor
final class MediaBackupTests: XCTestCase {
    func testNewAndChangedAssetsNeedBackup() {
        let file = UploadedFile(kind: "photo", name: "image.jpg", size: 12)
        let changedFile = UploadedFile(kind: "photo", name: "image.jpg", size: 13)
        let record = BackupRecord(version: "1", files: [file])
        XCTAssertTrue(MediaBackup.needsBackup(record: nil, version: "1", stored: []))
        XCTAssertTrue(MediaBackup.needsBackup(record: record, version: "2", stored: [file]))
        XCTAssertTrue(MediaBackup.needsBackup(record: record, version: "1", stored: []))
        XCTAssertTrue(MediaBackup.needsBackup(record: record, version: "1", stored: [changedFile]))
        XCTAssertFalse(MediaBackup.needsBackup(record: record, version: "1", stored: [file]))
    }
}
