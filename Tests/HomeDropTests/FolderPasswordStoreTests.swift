import Foundation
import XCTest
@testable import HomeDrop

final class FolderPasswordStoreTests: XCTestCase {
    func testSaveReplaceAndRemovePassword() throws {
        let store = FolderPasswordStore()
        let address = "test-\(UUID().uuidString)"
        let device = "Test iPhone"
        try store.save("first", address: address, device: device)
        XCTAssertEqual(try store.load(address: address, device: device), "first")
        try store.save("second", address: address, device: device)
        XCTAssertEqual(try store.load(address: address, device: device), "second")
        try store.remove(address: address, device: device)
        XCTAssertNil(try store.load(address: address, device: device))
    }
}
