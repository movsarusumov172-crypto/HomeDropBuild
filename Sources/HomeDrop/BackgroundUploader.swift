import Foundation
import UIKit

final class BackgroundUploader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = BackgroundUploader()
    static let identifier = "com.homedrop.personal.background-upload"

    private struct Pending {
        var data = Data()
        let continuation: CheckedContinuation<(Data, URLResponse), Error>
    }

    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    private var eventsCompletion: (() -> Void)?
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.isDiscretionary = false
        configuration.allowsCellularAccess = false
        configuration.allowsExpensiveNetworkAccess = false
        configuration.allowsConstrainedNetworkAccess = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func restore() { _ = session }

    func handleEvents(completion: @escaping () -> Void) {
        lock.lock()
        eventsCompletion = completion
        lock.unlock()
        restore()
    }

    @MainActor
    func upload(
        request: URLRequest, file: URL, bind: (URLSessionTask) -> Void
    ) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            var request = request
            if let url = request.url, let cookies = HTTPCookieStorage.shared.cookies(for: url) {
                for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) {
                    request.setValue(value, forHTTPHeaderField: name)
                }
            }
            let task = session.uploadTask(with: request, fromFile: file)
            lock.lock()
            pending[task.taskIdentifier] = Pending(continuation: continuation)
            lock.unlock()
            bind(task)
            if Task.isCancelled { task.cancel() } else { task.resume() }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        pending[dataTask.taskIdentifier]?.data.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let result = pending.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let result else {
            NSLog("Фоновая передача завершилась после перезапуска приложения; журнал будет сверен.")
            return
        }
        if let error { result.continuation.resume(throwing: error); return }
        guard let response = task.response else {
            result.continuation.resume(throwing: ConnectionError.server("Нет ответа сервера"))
            return
        }
        result.continuation.resume(returning: (result.data, response))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let completion = eventsCompletion
        eventsCompletion = nil
        lock.unlock()
        if let completion { DispatchQueue.main.async { completion() } }
    }
}

final class HomeDropAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == BackgroundUploader.identifier else {
            completionHandler()
            return
        }
        BackgroundUploader.shared.handleEvents(completion: completionHandler)
    }
}
