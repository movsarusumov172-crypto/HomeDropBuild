import AVFoundation
import Foundation
import ImageIO
import UIKit

enum ThumbnailError: Error {
    case unavailable
}

actor CloudThumbnails {
    // Keep compressed previews when iOS evicts the larger decoded bitmaps.
    private final class Preview {
        let created = ContinuousClock.now
        let data: Data
        var duration: TimeInterval?

        init(data: Data) { self.data = data }
    }

    private let previews = NSCache<NSString, Preview>()
    private var generation = 0
    private final class CachedImage {
        let created: ContinuousClock.Instant
        let image: UIImage
        let lastModified: String?
        let requiresRevalidation: Bool
        var duration: TimeInterval?

        init(
            image: UIImage, lastModified: String?, requiresRevalidation: Bool,
            created: ContinuousClock.Instant = .now
        ) {
            self.created = created
            self.image = image
            self.lastModified = lastModified
            self.requiresRevalidation = requiresRevalidation
        }
    }

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let maximumConcurrentLoads = 4
    private let cache = NSCache<NSString, CachedImage>()
    private var activeLoads = 0
    private var waiters: [Waiter] = []

    init() {
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 200
        previews.totalCostLimit = 64 * 1024 * 1024
        previews.countLimit = 4_000
    }

    func clear() {
        generation += 1
        previews.removeAllObjects()
        cache.removeAllObjects()
    }

    private func readyImage(_ key: NSString) -> UIImage? {
        // Recheck with the NAS before its ten-minute idle unlock expires.
        let cutoff = ContinuousClock.now - .seconds(540)
        if let entry = cache.object(forKey: key), !entry.requiresRevalidation,
           entry.created > cutoff {
            return entry.image
        }
        guard let preview = previews.object(forKey: key), preview.created > cutoff,
              let image = UIImage(data: preview.data)?.preparingForDisplay() else { return nil }
        remember(image, key: key, created: preview.created)
        return image
    }

    private func remember(_ image: UIImage, key: NSString, created: ContinuousClock.Instant) {
        guard let bitmap = image.cgImage else { return }
        let entry = CachedImage(
            image: image, lastModified: nil, requiresRevalidation: false, created: created
        )
        cache.setObject(entry, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
    }

    func photo(
        url: URL, file: CloudFile, session: URLSession, scope: String, maxPixels: Int,
        fallbackToOriginal: Bool, supportsThumbnails: Bool, allowPreview: Bool
    ) async throws -> UIImage {
        let key = "\(scope)|\(url.absoluteString)|\(file.size)|\(file.modifiedAtMs)|\(maxPixels)"
        let started = generation
        try Task.checkCancellation()
        if let image = readyImage(key as NSString) { return image }
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        guard generation == started else { throw CancellationError() }
        if let image = readyImage(key as NSString) { return image }
        let cached = cache.object(forKey: key as NSString)
        var target = url
        if maxPixels <= 400, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            var items = components.queryItems ?? []
            items.append(URLQueryItem(name: "thumbnail", value: "1"))
            components.queryItems = items
            guard let thumbnailURL = components.url else { throw ConnectionError.invalidAddress }
            target = thumbnailURL
        }
        var request = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData)
        if allowPreview && target != url {
            request.setValue("memory", forHTTPHeaderField: "X-HomeDrop-Preview")
        }
        if !supportsThumbnails && !fallbackToOriginal && target != url {
            var probe = request
            probe.httpMethod = "HEAD"
            let (_, response) = try await requestMetadata(session: session, request: probe)
            guard let http = response as? HTTPURLResponse else {
                throw ConnectionError.server("Сервер вернул неизвестный ответ")
            }
            if http.statusCode == 415 { throw ThumbnailError.unavailable }
            guard (200..<300).contains(http.statusCode) else {
                throw ConnectionError.server("Не удалось загрузить миниатюру: HTTP \(http.statusCode)")
            }
            if http.value(forHTTPHeaderField: "X-HomeDrop-Thumbnail") != "1" {
                throw ThumbnailError.unavailable
            }
        }
        if let modified = cached?.lastModified {
            request.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
        }
        var (download, response) = try await download(session: session, request: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 415, target != url {
            removeTemporaryFile(download)
            guard fallbackToOriginal && !supportsThumbnails else {
                throw ThumbnailError.unavailable
            }
            request.url = url
            (download, response) = try await self.download(session: session, request: request)
        }
        defer { removeTemporaryFile(download) }
        guard started == generation else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else {
            throw ConnectionError.server("Сервер вернул неизвестный ответ")
        }
        let policy = http.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
        if http.statusCode == 304, let cached, !policy.contains("no-store") {
            return cached.image
        }
        guard (200..<300).contains(http.statusCode) else {
            if [401, 403, 423].contains(http.statusCode) { clear() }
            cache.removeObject(forKey: key as NSString)
            throw ConnectionError.server("Не удалось загрузить изображение: HTTP \(http.statusCode)")
        }
        if policy.contains("no-store") { cache.removeObject(forKey: key as NSString) }
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithURL(download as CFURL, nil) else {
            if !fallbackToOriginal { throw ThumbnailError.unavailable }
            throw ConnectionError.server("Не удалось прочитать изображение")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw ConnectionError.server("Не удалось создать миниатюру изображения") }
        try Task.checkCancellation()
        let image = UIImage(cgImage: decoded)
        if allowPreview, target != url,
           http.value(forHTTPHeaderField: "X-HomeDrop-Thumbnail") == "1",
           http.value(forHTTPHeaderField: "X-HomeDrop-Preview") == "memory" {
            let bytes = try Data(contentsOf: download)
            let preview = Preview(data: bytes)
            remember(image, key: key as NSString, created: preview.created)
            previews.setObject(preview, forKey: key as NSString, cost: bytes.count)
            return image
        }
        let lastModified = http.value(forHTTPHeaderField: "Last-Modified")
        let needsValidation = policy.contains("no-cache")
        if !policy.contains("no-store") && (!needsValidation || lastModified != nil) {
            let entry = CachedImage(
                image: image, lastModified: lastModified, requiresRevalidation: needsValidation
            )
            cache.setObject(entry, forKey: key as NSString, cost: decoded.bytesPerRow * decoded.height)
        }
        return image
    }

    func video(url: URL) async throws -> (UIImage, TimeInterval?) {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 400)
        let result = try await withTaskCancellationHandler {
            try await generator.image(at: .zero)
        } onCancel: { generator.cancelAllCGImageGeneration() }
        try Task.checkCancellation()
        return (UIImage(cgImage: result.image), duration.isFinite && duration >= 0 ? duration : nil)
    }

    func videoDuration(url: URL, file: CloudFile, scope: String) async throws -> TimeInterval? {
        let key = "\(scope)|\(url.absoluteString)|\(file.size)|\(file.modifiedAtMs)|400"
        let entry = cache.object(forKey: key as NSString)
        let preview = previews.object(forKey: key as NSString)
        if let duration = entry?.duration ?? preview?.duration { return duration }
        try await acquire()
        defer { release() }
        if let duration = entry?.duration ?? preview?.duration { return duration }
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        guard duration.isFinite && duration >= 0 else { return nil }
        entry?.duration = duration
        preview?.duration = duration
        return duration
    }

    private func download(
        session: URLSession, request: URLRequest
    ) async throws -> (URL, URLResponse) {
        for attempt in 0..<4 {
            let result = try await session.download(for: request)
            guard let response = result.1 as? HTTPURLResponse,
                  response.statusCode == 503, attempt < 3 else { return result }
            removeTemporaryFile(result.0)
            try await Task.sleep(nanoseconds: UInt64(300_000_000 * (1 << attempt)))
        }
        throw ConnectionError.server("Не удалось загрузить миниатюру")
    }

    private func requestMetadata(
        session: URLSession, request: URLRequest
    ) async throws -> (Data, URLResponse) {
        for attempt in 0..<4 {
            let result = try await session.data(for: request)
            guard let response = result.1 as? HTTPURLResponse,
                  response.statusCode == 503, attempt < 3 else { return result }
            try await Task.sleep(nanoseconds: UInt64(300_000_000 * (1 << attempt)))
        }
        throw ConnectionError.server("Не удалось загрузить сведения о миниатюре")
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if activeLoads < maximumConcurrentLoads {
            activeLoads += 1
            return
        }
        let id = UUID()
        let acquired = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false) }
                else { waiters.append(Waiter(id: id, continuation: continuation)) }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
        if !acquired { throw CancellationError() }
        if Task.isCancelled { release(); throw CancellationError() }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: false)
    }

    private func release() {
        if waiters.isEmpty { activeLoads -= 1 }
        else { waiters.removeFirst().continuation.resume(returning: true) }
    }
}
