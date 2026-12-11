import XCTest
import Photos
@testable import HomeDrop

@MainActor
final class MediaBackupTests: XCTestCase {
    func testPhotoReadRetriesAndReportsTheFailedOriginal() async throws {
        var attempts = 0
        var cleanups = 0
        try await MediaBackup.readPhotoResource(name: "image.jpg") {
            attempts += 1
            if attempts == 1 { throw NSError(domain: PHPhotosErrorDomain, code: -1) }
        } prepareRetry: { cleanups += 1 }
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(cleanups, 1)

        do {
            try await MediaBackup.readPhotoResource(name: "missing.jpg") {
                throw NSError(domain: PHPhotosErrorDomain, code: -1)
            } prepareRetry: {}
            XCTFail("Expected a photo read failure")
        } catch let error as BackupPhotoReadError {
            XCTAssertEqual(error.name, "missing.jpg")
            XCTAssertEqual(error.underlying.code, -1)
        }
    }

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
