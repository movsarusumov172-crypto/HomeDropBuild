import Foundation
import Observation

struct CloudFile: Decodable, Identifiable {
    let name: String
    let size: Int64
    let modifiedAtMs: Double
    let url: String
    var id: String { url }
}

private struct CloudFiles: Decodable {
    let files: [CloudFile]
}

private struct ServerError: Decodable {
    let error: String
}

enum ConnectionError: LocalizedError {
    case invalidAddress
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            "Укажите полный адрес сервера, например http://192.168.0.57:8090"
        case .server(let message):
            message
        }
    }
}

@MainActor
@Observable
final class CloudConnection {
    var address = UserDefaults.standard.string(forKey: "serverAddress") ?? "http://192.168.0.57:8090"
    var deviceName = ""
    var errorMessage: String?
    var isConnected = false

    static func validatedServerURL(_ address: String) -> URL? {
        guard let components = URLComponents(string: address),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.path.isEmpty,
              components.query == nil,
              components.fragment == nil else {
            return nil
        }
        return components.url
    }

    private var baseURL: URL? { Self.validatedServerURL(address) }

    func connect() async {
        do {
            let device: CurrentDevice = try await request(path: "/api/me")
            guard !device.isLocked || device.isUnlocked else {
                throw ConnectionError.server("Папка защищена паролем. Разблокировка пока не поддерживается.")
            }
            isConnected = true
            errorMessage = nil
            UserDefaults.standard.set(address, forKey: "serverAddress")
        } catch {
            isConnected = false
            errorMessage = error.localizedDescription
        }
    }

    func register(name: String, claimExisting: Bool, password: String) async {
        do {
            let registration = Registration(name: name, claimExisting: claimExisting, password: password)
            let body = try JSONEncoder().encode(registration)
            let _: RegisteredDevice = try await request(path: "/api/devices", body: body)
            await connect()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func unlock(password: String) async {
        do {
            let body = try JSONEncoder().encode(["password": password])
            let _: UnlockResponse = try await request(path: "/api/unlock", body: body)
            await connect()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func files(kind: String) async throws -> [CloudFile] {
        let response: CloudFiles = try await request(path: "/api/files?kind=\(kind)")
        return response.files
    }

    func mediaURL(for file: CloudFile) -> URL? {
        guard file.url.hasPrefix("/media/"), let baseURL else { return nil }
        return URL(string: file.url, relativeTo: baseURL)?.absoluteURL
    }

    private func request<Response: Decodable>(path: String, body: Data? = nil) async throws -> Response {
        guard let baseURL, let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else {
            throw ConnectionError.invalidAddress
        }
        var request = URLRequest(url: url)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ConnectionError.server("Сервер вернул неизвестный ответ")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(ServerError.self, from: data).error)
                ?? "Ошибка сервера: \(http.statusCode)"
            throw ConnectionError.server(message)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}

private struct CurrentDevice: Decodable {
    let name: String
    let isLocked: Bool
    let isUnlocked: Bool
}

private struct RegisteredDevice: Decodable {
    let name: String
}

private struct Registration: Encodable {
    let name: String
    let claimExisting: Bool
    let password: String
}

private struct UnlockResponse: Decodable {
    let isUnlocked: Bool
}
