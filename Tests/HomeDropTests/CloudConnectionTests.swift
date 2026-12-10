import XCTest
@testable import HomeDrop

@MainActor
final class CloudConnectionTests: XCTestCase {
    func testAcceptsLocalServerAddress() {
        XCTAssertNotNil(CloudConnection.validatedServerURL("http://192.168.0.57:8090"))
        XCTAssertEqual(
            CloudConnection.validatedServerURL("http://192.168.0.57:8090/")?.absoluteString,
            "http://192.168.0.57:8090"
        )
    }

    func testRejectsAddressesWithCredentialsOrPaths() {
        XCTAssertNil(CloudConnection.validatedServerURL("http://user:password@example.com"))
        XCTAssertNil(CloudConnection.validatedServerURL("http://example.com/api"))
        XCTAssertNil(CloudConnection.validatedServerURL("file:///private"))
    }
}
