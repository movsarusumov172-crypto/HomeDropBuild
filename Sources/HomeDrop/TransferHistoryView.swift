import SwiftUI

struct TransferHistoryView: View {
    @Environment(CloudConnection.self) private var connection

    var body: some View {
        List {
            if let error = connection.transfers.storageError {
                Text(error).foregroundStyle(.red)
            }
            if connection.transfers.records.isEmpty {
                ContentUnavailableView("Нет передач", systemImage: "arrow.up.arrow.down")
            }
            ForEach(connection.transfers.records) { transfer in
                VStack(alignment: .leading, spacing: 4) {
                    Text(transfer.name)
                    HStack {
                        Text(transfer.direction)
                        Text(status(transfer.status))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let error = transfer.error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("Передачи")
    }

    private func status(_ value: String) -> String {
        switch value {
        case "active": "Выполняется"
        case "completed": "Завершено"
        case "failed": "Ошибка"
        case "interrupted": "Прервано"
        default: "Неизвестно"
        }
    }
}
