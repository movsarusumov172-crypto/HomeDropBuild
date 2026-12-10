import SwiftUI

struct TransferHistoryView: View {
    @Environment(CloudConnection.self) private var connection
    private let maximumEstimatedSeconds: TimeInterval = 365 * 24 * 60 * 60
    @State private var retrying: UUID?
    @State private var retryError: String?

    var body: some View {
        List {
            Text("При долгой паузе сервер может прервать загрузку; её потребуется отправить снова.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let error = connection.transfers.storageError {
                Text(error).foregroundStyle(.red)
            }
            if let retryError { Text(retryError).foregroundStyle(.red) }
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
                    if transfer.status == "active" || transfer.status == "paused" {
                        Text(transferDetails(transfer)).font(.caption).foregroundStyle(.secondary)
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
                    if let retry = transfer.retry,
                       ["failed", "interrupted", "cancelled"].contains(transfer.status) {
                        Button("Повторить") {
                            Task { await retryTransfer(retry, id: transfer.id) }
                        }
                        .disabled(retrying != nil)
                    }
                    if let error = transfer.error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle("Передачи")
    }

    private func retryTransfer(_ retry: TransferRetry, id: UUID) async {
        retrying = id
        defer { retrying = nil }
        do { try await connection.retryDownload(retry); retryError = nil }
        catch { retryError = error.localizedDescription }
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

    private func transferDetails(_ transfer: TransferRecord) -> String {
        var details: [String] = []
        if let completed = transfer.completedBytes {
            let amount = ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)
            if let total = transfer.totalBytes {
                let totalAmount = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                details.append("\(amount) из \(totalAmount)")
            } else {
                details.append(amount)
            }
        }
        if let speed = transfer.bytesPerSecond,
           speed.isFinite, speed > 0, speed < Double(Int64.max) {
            let speedText = ByteCountFormatter.string(
                fromByteCount: Int64(speed), countStyle: .file
            )
            details.append(speedText + "/с")
            if let completed = transfer.completedBytes, let total = transfer.totalBytes,
               total > completed {
                let remaining = Double(total - completed) / speed
                if remaining.isFinite && remaining < maximumEstimatedSeconds {
                    let formatter = DateComponentsFormatter()
                    formatter.allowedUnits = [.hour, .minute, .second]
                    formatter.unitsStyle = .abbreviated
                    if let time = formatter.string(from: remaining) {
                        details.append("Осталось ≈ \(time)")
                    }
                }
            }
        }
        return details.joined(separator: " · ")
    }
}
