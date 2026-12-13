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

    func testRejectsAddressesWithCredentialsOrNonHTTPScheme() {
        XCTAssertNil(CloudConnection.validatedServerURL("http://user:password@example.com"))
        XCTAssertNil(CloudConnection.validatedServerURL("file:///private"))
        // Путь теперь разрешён: у доменного адреса это секретный префикс.
        XCTAssertEqual(
            CloudConnection.validatedServerURL("http://example.com/api")?.absoluteString,
            "http://example.com/api"
        )
    }
}
