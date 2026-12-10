import AVKit
import Photos
import SwiftUI

struct LibraryView: View {
    let space: StorageSpace

    var body: some View {
        if space == .phone {
            PhoneLibraryView()
        } else {
            CloudLibraryView()
        }
    }
}

struct PhoneLibraryView: View {
    @State private var assets: [PHAsset] = []
    @State private var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        Group {
            if authorization == .authorized || authorization == .limited {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(assets, id: \.localIdentifier) { asset in
                            NavigationLink {
                                PhonePhotoView(asset: asset)
                            } label: {
                                PhoneThumbnail(asset: asset, size: 400)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .overlay {
                    if assets.isEmpty {
                        ContentUnavailableView("Медиатека пуста", systemImage: "photo")
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("Нет доступа к фотографиям", systemImage: "photo")
                } description: {
                    Text("Разрешите доступ к медиатеке в настройках iPhone.")
                }
            }
        }
        .task {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard authorization == .authorized || authorization == .limited else { return }
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result = PHAsset.fetchAssets(with: options)
            var loaded: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in loaded.append(asset) }
            assets = loaded
        }
    }
}

struct PhoneThumbnail: View {
    let asset: PHAsset
    let size: CGFloat
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            if asset.mediaType == .video {
                Image(systemName: "video.fill")
                    .padding(6)
                    .foregroundStyle(.white)
                    .shadow(radius: 3)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .onAppear {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: size, height: size),
                contentMode: .aspectFill,
                options: options
            ) { result, _ in
                if let result { image = result }
            }
        }
    }
}

struct PhonePhotoView: View {
    let asset: PHAsset
    @State private var player: AVPlayer?

    var body: some View {
        VStack {
            Spacer()
            if asset.mediaType == .video {
                if let player {
                    VideoPlayer(player: player)
                        .aspectRatio(1, contentMode: .fit)
                } else {
                    ProgressView("Загрузка видео")
                }
            } else {
                PhoneThumbnail(asset: asset, size: 1600)
            }
            Spacer()
            if let date = asset.creationDate {
                Text(date, format: .dateTime.day().month().year())
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("На телефоне")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard asset.mediaType == .video else { return }
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestPlayerItem(
                forVideo: asset, options: options
            ) { item, _ in
                if let item { player = AVPlayer(playerItem: item) }
            }
        }
        .onDisappear { player?.pause() }
    }
}

struct CloudLibraryView: View {
    @Environment(CloudConnection.self) private var connection
    @State private var files: [CloudFile] = []
    @State private var error: String?
    @State private var loading = false
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        Group {
            if loading {
                ProgressView("Загрузка медиатеки")
            } else if let error {
                ContentUnavailableView {
                    Label("Не удалось загрузить медиатеку", systemImage: "wifi.slash")
                } description: {
                    Text(error)
                }
            } else if files.isEmpty {
                ContentUnavailableView("Нет фотографий", systemImage: "photo")
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(files) { file in
                            NavigationLink {
                                CloudPhotoView(file: file)
                            } label: {
                                CloudThumbnail(file: file)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .refreshable { await load() }
            }
        }
        .task(id: connection.isConnected) { await load() }
    }

    private func load() async {
        guard connection.isConnected else {
            files = []
            error = "Подключите устройство к серверу в настройках."
            return
        }
        loading = true
        defer { loading = false }
        do {
            files = try await connection.files(kind: "photo")
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct CloudThumbnail: View {
    @Environment(CloudConnection.self) private var connection
    let file: CloudFile

    var body: some View {
        AsyncImage(url: connection.mediaURL(for: file)) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Rectangle().fill(.quaternary)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .accessibilityLabel(file.name)
    }
}

struct CloudPhotoView: View {
    let file: CloudFile

    var body: some View {
        VStack {
            Spacer()
            CloudThumbnail(file: file)
            Spacer()
            Text(file.name).font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("NAS")
        .navigationBarTitleDisplayMode(.inline)
    }
}
