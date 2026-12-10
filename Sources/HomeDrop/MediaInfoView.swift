import Photos
import SwiftUI

struct PhoneMediaInfoView: View {
    let asset: PHAsset

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("Пространство", value: "Телефон")
                if let resource = PHAssetResource.assetResources(for: asset).first {
                    LabeledContent("Имя файла", value: resource.originalFilename)
                    LabeledContent("Формат", value: resource.uniformTypeIdentifier)
                }
                if let date = asset.creationDate {
                    LabeledContent("Дата съёмки") {
                        Text(date, format: .dateTime.day().month().year().hour().minute())
                    }
                }
                LabeledContent("Разрешение", value: "\(asset.pixelWidth) × \(asset.pixelHeight)")
                if asset.mediaType == .video {
                    LabeledContent("Длительность", value: asset.duration.formatted(.number) + " с")
                }
            }
            .navigationTitle("Информация")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct CloudMediaInfoView: View {
    let media: CloudMedia

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("Пространство", value: "NAS")
                LabeledContent("Имя файла", value: media.file.name)
                LabeledContent("Размер", value: ByteCountFormatter.string(
                    fromByteCount: media.file.size, countStyle: .file
                ))
                if media.file.modifiedAtMs.isFinite && media.file.modifiedAtMs > 0
                    && media.file.modifiedAtMs / 1000 < Date.distantFuture.timeIntervalSince1970 {
                    LabeledContent("Дата файла") {
                        Text(Date(timeIntervalSince1970: media.file.modifiedAtMs / 1000),
                             format: .dateTime.day().month().year().hour().minute())
                    }
                }
            }
            .navigationTitle("Информация")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
