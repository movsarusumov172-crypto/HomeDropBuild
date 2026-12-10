import Foundation
import Observation

struct TransferRecord: Codable, Identifiable {
    let id: UUID
    let name: String
    let direction: String
    let startedAt: Date
    var status: String
    var error: String?
}

@MainActor
@Observable
final class TransferHistory {
    private let defaults: UserDefaults
    private let key = "transferHistory"
    private let maximumEntries = 200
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
            for index in records.indices where records[index].status == "active" {
                records[index].status = "interrupted"
            }
            persist()
        } catch { storageError = "Не удалось прочитать историю передач" }
    }

    func start(name: String, direction: String) -> UUID {
        let entry = TransferRecord(
            id: UUID(), name: name, direction: direction, startedAt: Date(), status: "active"
        )
        records.insert(entry, at: 0)
        if records.count > maximumEntries { records.removeLast(records.count - maximumEntries) }
        persist()
        return entry.id
    }

    func finish(_ id: UUID, error: Error? = nil) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].status = error == nil ? "completed" : "failed"
        records[index].error = error?.localizedDescription
        persist()
    }

    private func persist() {
        guard storageError == nil else { return }
        do { defaults.set(try JSONEncoder().encode(records), forKey: key) }
        catch { storageError = "Не удалось сохранить историю передач" }
    }
}
