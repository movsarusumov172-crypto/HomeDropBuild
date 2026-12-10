import Foundation
import LocalAuthentication
import Observation

protocol DeviceAuthenticating {
    func authenticate() async throws
}

struct DeviceAuthentication: DeviceAuthenticating {
    func authenticate() async throws {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw error ?? ConnectionError.server("На устройстве не настроена блокировка")
        }
        let authenticated = try await context.evaluatePolicy(
            .deviceOwnerAuthentication, localizedReason: "Откройте HomeDrop"
        )
        guard authenticated else { throw ConnectionError.server("Не удалось подтвердить личность") }
    }
}

@MainActor
@Observable
final class AppLock {
    private let defaults: UserDefaults
    private let authenticator: any DeviceAuthenticating
    private(set) var isEnabled: Bool
    private(set) var isLocked: Bool
    var error: String?
    var isAuthenticating = false

    init(
        defaults: UserDefaults = .standard,
        authenticator: any DeviceAuthenticating = DeviceAuthentication()
    ) {
        self.defaults = defaults
        self.authenticator = authenticator
        let enabled = defaults.bool(forKey: "appLockEnabled")
        isEnabled = enabled
        isLocked = enabled
    }

    func enable() async {
        guard await authenticate() else { return }
        isEnabled = true
        isLocked = false
        defaults.set(true, forKey: "appLockEnabled")
    }

    func disable() {
        isEnabled = false
        isLocked = false
        defaults.set(false, forKey: "appLockEnabled")
    }

    func lock() {
        if isEnabled { isLocked = true }
    }

    func unlock() async {
        if await authenticate() { isLocked = false }
    }

    private func authenticate() async -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            try await authenticator.authenticate()
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
