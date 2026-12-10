import Foundation
import Observation

struct TransferRecord: Codable, Identifiable {
    let id: UUID
    let name: String
    let direction: String
    let startedAt: Date
    var status: String
    var error: String?
    var progress: Double?
    var completedBytes: Int64?
    var totalBytes: Int64?
    var bytesPerSecond: Double?
    var retry: TransferRetry?
}

struct TransferRetry: Codable {
    let address: String
    let deviceName: String
    let file: CloudFile
    let mode: String
}

private struct TransferMeasurement {
    var sampleDate: Date
    var sampleBytes: Int64
    var lastUpdate: Date
}

@MainActor
@Observable
final class TransferHistory {
    private let defaults: UserDefaults
    private let key = "transferHistory"
    private let maximumEntries = 200
    @ObservationIgnored private var tasks: [UUID: URLSessionTask] = [:]
    @ObservationIgnored private var observations: [UUID: NSKeyValueObservation] = [:]
    @ObservationIgnored private var cancelledByUser = Set<UUID>()
    @ObservationIgnored private var measurements: [UUID: TransferMeasurement] = [:]
    private(set) var records: [TransferRecord] = []
    private(set) var storageError: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard let value = defaults.object(forKey: key) else { return }
        guard let data = value as? Data else {
            storageError = "История передач повреждена"
            return
        }
        do {
            records = try JSONDecoder().decode([TransferRecord].self, from: data)
            for index in records.indices
                where ["active", "paused"].contains(records[index].status) {
                records[index].status = "interrupted"
            }
            persist()
        } catch { storageError = "Не удалось прочитать историю передач" }
    }

    func start(name: String, direction: String, retry: TransferRetry? = nil) -> UUID {
        let entry = TransferRecord(
            id: UUID(), name: name, direction: direction, startedAt: Date(), status: "active",
            retry: retry
        )
        records.insert(entry, at: 0)
        if records.count > maximumEntries { records.removeLast(records.count - maximumEntries) }
        persist()
        return entry.id
    }

    func finish(_ id: UUID, error: Error? = nil) {
        observations[id]?.invalidate()
        observations.removeValue(forKey: id)
        tasks.removeValue(forKey: id)
        measurements.removeValue(forKey: id)
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let userCancelled = cancelledByUser.remove(id) != nil
        let networkError = error as NSError?
        let wasCancelled = networkError?.domain == NSURLErrorDomain
            && networkError?.code == NSURLErrorCancelled
        if wasCancelled {
            records[index].status = userCancelled ? "cancelled" : "interrupted"
            records[index].error = nil
        } else {
            records[index].status = error == nil ? "completed" : "failed"
            records[index].error = error?.localizedDescription
        }
        persist()
    }

    func bind(_ task: URLSessionTask, to id: UUID) {
        tasks[id] = task
        measurements[id] = TransferMeasurement(
            sampleDate: Date(),
            sampleBytes: task.progress.completedUnitCount,
            lastUpdate: .distantPast
        )
        if let index = records.firstIndex(where: { $0.id == id }) {
            records[index].progress = nil
        }
        observations[id] = task.progress.observe(\.completedUnitCount, options: [.new]) {
            [weak self] progress, _ in
            let completed = progress.completedUnitCount
            let total = progress.totalUnitCount
            Task { @MainActor [weak self] in
                self?.updateProgress(id, completed: completed, total: total)
            }
        }
    }

    func canControl(_ id: UUID) -> Bool {
        guard let task = tasks[id] else { return false }
        return task.state == .running || task.state == .suspended
    }

    func pause(_ id: UUID) {
        guard let task = tasks[id], task.state == .running,
              let index = records.firstIndex(where: { $0.id == id }) else { return }
        task.suspend()
        records[index].status = "paused"
        records[index].bytesPerSecond = nil
        persist()
    }

    func resume(_ id: UUID) {
        guard let task = tasks[id], task.state == .suspended,
              let index = records.firstIndex(where: { $0.id == id }) else { return }
        task.resume()
        records[index].status = "active"
        measurements[id] = TransferMeasurement(
            sampleDate: Date(),
            sampleBytes: task.progress.completedUnitCount,
            lastUpdate: .distantPast
        )
        persist()
    }

    func cancel(_ id: UUID, byUser: Bool) {
        guard let task = tasks[id],
              task.state == .running || task.state == .suspended else { return }
        if byUser { cancelledByUser.insert(id) }
        task.cancel()
    }

    private func updateProgress(_ id: UUID, completed: Int64, total: Int64) {
        guard let index = records.firstIndex(where: { $0.id == id }),
              var measurement = measurements[id] else { return }
        let now = Date()
        guard now.timeIntervalSince(measurement.lastUpdate) >= 0.25 || completed == total else {
            return
        }
        measurement.lastUpdate = now
        records[index].completedBytes = max(completed, 0)
        if total > 0 {
            records[index].totalBytes = total
            records[index].progress = min(max(Double(completed) / Double(total), 0), 1)
        }
        let elapsed = now.timeIntervalSince(measurement.sampleDate)
        if elapsed >= 1 && completed >= measurement.sampleBytes {
            records[index].bytesPerSecond = Double(completed - measurement.sampleBytes) / elapsed
            measurement.sampleDate = now
            measurement.sampleBytes = completed
        }
        measurements[id] = measurement
    }

    private func persist() {
        guard storageError == nil else { return }
        do { defaults.set(try JSONEncoder().encode(records), forKey: key) }
        catch { storageError = "Не удалось сохранить историю передач" }
    }
}
