import SwiftUI

struct TransferHistoryView: View {
    @Environment(CloudConnection.self) private var connection

    var body: some View {
        List {
            Text("При долгой паузе сервер может прервать загрузку; её потребуется отправить снова.")
                .font(.footnote)
                .foregroundStyle(.secondary)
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
                    if let progress = transfer.progress,
                       transfer.status == "active" || transfer.status == "paused" {
                        ProgressView(value: progress)
                    }
                    if connection.transfers.canControl(transfer.id) {
                        HStack {
                            if transfer.status == "paused" {
                                Button("Продолжить") { connection.transfers.resume(transfer.id) }
                            } else {
                                Button("Пауза") { connection.transfers.pause(transfer.id) }
                            }
                            Button("Отменить", role: .destructive) {
                                connection.transfers.cancel(transfer.id, byUser: true)
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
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
        case "paused": "Пауза"
        case "cancelled": "Отменено"
        default: "Неизвестно"
        }
    }
}
