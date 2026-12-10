import Foundation
import XCTest
@testable import HomeDrop

private struct SuccessfulAuthentication: DeviceAuthenticating {
    func authenticate() async throws {}
}

private struct FailedAuthentication: DeviceAuthenticating {
    func authenticate() async throws { throw ConnectionError.server("Отказ") }
}

@MainActor
final class AppLockTests: XCTestCase {
    func testFailedAuthenticationDoesNotEnableOrUnlock() async throws {
        let suite = "HomeDropTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let lock = AppLock(defaults: defaults, authenticator: FailedAuthentication())
        await lock.enable()
        XCTAssertFalse(lock.isEnabled)
        XCTAssertFalse(defaults.bool(forKey: "appLockEnabled"))

        defaults.set(true, forKey: "appLockEnabled")
        let locked = AppLock(defaults: defaults, authenticator: FailedAuthentication())
        await locked.unlock()
        XCTAssertTrue(locked.isLocked)
    }

    func testSuccessfulAuthenticationLocksAndUnlocks() async throws {
        let suite = "HomeDropTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let lock = AppLock(defaults: defaults, authenticator: SuccessfulAuthentication())
        await lock.enable()
        XCTAssertTrue(lock.isEnabled)
        lock.lock()
        XCTAssertTrue(lock.isLocked)
        await lock.unlock()
        XCTAssertFalse(lock.isLocked)
    }
}
