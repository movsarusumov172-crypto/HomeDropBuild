import Photos
import SwiftUI

enum ViewerItem: Identifiable {
    case nas(CloudMedia)
    case phone(PHAsset)

    var id: String {
        switch self {
        case .nas(let media): media.id
        case .phone(let asset): asset.localIdentifier
        }
    }

    var date: Date? {
        switch self {
        case .nas(let media):
            let seconds = media.file.modifiedAtMs / 1000
            guard seconds.isFinite, seconds > 0,
                  seconds < Date.distantFuture.timeIntervalSince1970 else { return nil }
            return Date(timeIntervalSince1970: seconds)
        case .phone(let asset): return asset.creationDate
        }
    }

    var isVideo: Bool {
        switch self {
        case .nas(let media): media.isVideo
        case .phone(let asset): asset.mediaType == .video
        }
    }

    var canFavorite: Bool {
        switch self {
        case .nas(let media): media.file.url.hasPrefix("/media/")
        case .phone(let asset): asset.canPerform(.properties)
        }
    }

    var canDelete: Bool {
        switch self {
        case .nas(let media): media.file.url.hasPrefix("/media/")
        case .phone(let asset): asset.canPerform(.delete)
        }
    }

    var albumItem: CloudAlbumItem? {
        guard case .nas(let media) = self else { return nil }
        return CloudAlbumItem(kind: media.isVideo ? "video" : "photo", name: media.file.name)
    }
}

enum ViewerCollection {
    case nas([CloudMedia])
    case phone([PHAsset])

    var count: Int {
        switch self {
        case .nas(let files): files.count
        case .phone(let assets): assets.count
        }
    }

    subscript(index: Int) -> ViewerItem {
        switch self {
        case .nas(let files): .nas(files[index])
        case .phone(let assets): .phone(assets[index])
        }
    }

    func index(of id: String) -> Int? {
        switch self {
        case .nas(let files): files.firstIndex { $0.id == id }
        case .phone(let assets): assets.firstIndex { $0.localIdentifier == id }
        }
    }
}

struct ViewerPreview: View {
    @Environment(CloudConnection.self) private var connection
    let item: ViewerItem
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?

    var body: some View {
        Color.white.opacity(0.08)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: item.id) {
                switch item {
                case .nas(let media):
                    do {
                        let preview = try await connection.thumbnail(
                            for: media.file, fallbackToOriginal: false
                        )
                        try Task.checkCancellation()
                        image = preview
                    } catch {
                        guard !Task.isCancelled else { return }
                        image = UIImage(systemName: "photo.badge.exclamationmark")
                    }
                case .phone(let asset):
                    request = PHImageManager.default().requestImage(
                        for: asset, targetSize: CGSize(width: 120, height: 120),
                        contentMode: .aspectFill, options: nil
                    ) { result, _ in
                        if let result { image = result }
                    }
                }
            }
            .onDisappear {
                if let request { PHImageManager.default().cancelImageRequest(request) }
                request = nil
            }
    }
}

struct ViewerVideo: View {
    let page: ViewerItem
    let playback: GalleryPlayback

    var body: some View {
        if page.id != playback.selectedID {
            ProgressView()
        } else if let error = playback.error {
            ContentUnavailableView(
                "Не удалось открыть видео", systemImage: "video.slash", description: Text(error)
            )
        } else {
            GalleryVideo(player: playback.player)
                .allowsHitTesting(false)
        }
    }
}

struct ViewerPhoto: View {
    let item: ViewerItem
    let current: Bool
    @Environment(CloudConnection.self) private var connection
    @State private var image: UIImage?
    @State private var failure: String?
    @State private var scale: CGFloat = 1
    @State private var loadedOriginal = false

    var body: some View {
        Group {
            switch item {
            case .phone(let asset):
                PhoneOriginalView(asset: asset, current: current)
            case .nas(let media):
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .scaleEffect(scale)
                            .overlay(alignment: .bottom) {
                                if let failure {
                                    Text(failure).font(.caption).padding(10).viewerGlass()
                                }
                            }
                            .gesture(MagnificationGesture().onChanged {
                                scale = min(6, max(1, $0))
                            })
                    } else if let failure {
                        ContentUnavailableView(failure, systemImage: "photo.badge.exclamationmark")
                    } else {
                        ProgressView()
                    }
                }
                .task(id: "\(current)|\(connection.serverAddress)") { await load(media) }
                .onChange(of: current) { _, _ in scale = 1 }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func load(_ media: CloudMedia) async {
        failure = nil
        do {
            if image == nil {
                let preview = try await connection.thumbnail(for: media.file)
                try Task.checkCancellation()
                image = preview
            }
        } catch {
            if Task.isCancelled { return }
            if !current { failure = "Предпросмотр недоступен" }
        }
        guard current, !loadedOriginal else { return }
        do {
            // Avoid starting large transfers for every frame during a fast scrub.
            try await Task.sleep(for: .milliseconds(100))
            let full = try await connection.thumbnail(for: media.file, maxPixels: 2400)
            try Task.checkCancellation()
            image = full
            loadedOriginal = true
        } catch {
            if !Task.isCancelled { failure = "Не удалось открыть оригинал" }
        }
    }
}
