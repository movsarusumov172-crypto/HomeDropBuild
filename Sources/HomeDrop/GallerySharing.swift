import AVFoundation
import Photos
import SwiftUI
import UIKit

struct GalleryShare: Identifiable {
    let id = UUID()
    let files: [URL]
}

struct GalleryShareSheet: UIViewControllerRepresentable {
    let files: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

func galleryShareDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

func exportPhoneAsset(_ asset: PHAsset, directory: URL) async throws -> [URL] {
    let resources = PHAssetResource.assetResources(for: asset).filter {
        [.photo, .video, .pairedVideo, .alternatePhoto].contains($0.type)
    }
    guard !resources.isEmpty else {
        throw ConnectionError.server("Не удалось получить оригинал медиаматериала")
    }
    var files: [URL] = []
    for resource in resources {
        let name = (resource.originalFilename as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else {
            throw ConnectionError.server("Некорректное имя медиаматериала")
        }
        let folder = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(
            for: resource, toFile: file, options: options
        )
        files.append(file)
    }
    return files
}

struct PhoneContextPreview: View {
    let asset: PHAsset
    @State private var image: UIImage?

    init(asset: PHAsset) { self.asset = asset }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView()
            }
        }
        .frame(width: previewSize.width, height: previewSize.height)
        .onAppear {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .opportunistic
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 800, height: 800),
                contentMode: .aspectFit, options: options
            ) { result, _ in
                if let result { image = result }
            }
        }
    }

    private var previewSize: CGSize {
        let width = max(CGFloat(asset.pixelWidth), 1)
        let height = max(CGFloat(asset.pixelHeight), 1)
        let scale = min(280 / width, 360 / height)
        return CGSize(width: width * scale, height: height * scale)
    }
}

struct CloudContextPreview: View {
    @Environment(CloudConnection.self) private var connection
    let media: CloudMedia
    @State private var image: UIImage?
    @State private var error: String?

    init(media: CloudMedia) { self.media = media }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: previewSize(image).width, height: previewSize(image).height)
            } else if let error {
                Text(error).font(.caption).frame(width: 220, height: 160)
            } else {
                ProgressView().frame(width: 220, height: 160)
            }
        }
        .task(id: media.id) {
            do {
                if media.isVideo {
                    guard let url = connection.mediaURL(for: media.file) else {
                        throw ConnectionError.invalidAddress
                    }
                    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: 800, height: 800)
                    let frame = try await generator.image(at: .zero)
                    image = UIImage(cgImage: frame.image)
                } else {
                    image = try await connection.thumbnail(for: media.file)
                }
            } catch { self.error = "Не удалось загрузить предпросмотр" }
        }
    }

    private func previewSize(_ image: UIImage) -> CGSize {
        let width = max(image.size.width, 1)
        let height = max(image.size.height, 1)
        let scale = min(280 / width, 360 / height)
        return CGSize(width: width * scale, height: height * scale)
    }
}
