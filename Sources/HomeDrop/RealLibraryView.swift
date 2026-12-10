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
        GeometryReader { geometry in
            ZStack(alignment: .bottomTrailing) {
                Rectangle().fill(.quaternary)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                }
                if asset.mediaType == .video {
                    Image(systemName: "video.fill")
                        .padding(6)
                        .foregroundStyle(.white)
                        .shadow(radius: 3)
                }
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
    @Environment(MediaBackup.self) private var backup
    @State private var player: AVPlayer?
    @State private var transferMessage: String?
    @State private var transferring = false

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
                PhoneOriginalView(asset: asset)
            }
            Spacer()
            if let date = asset.creationDate {
                Text(date, format: .dateTime.day().month().year())
                    .foregroundStyle(.secondary)
            }
            Button("Отправить на NAS") {
                transferring = true
                Task {
                    do {
                        try await backup.upload(asset: asset)
                        transferMessage = "Материал отправлен на NAS."
                    } catch {
                        transferMessage = "Не удалось отправить: \(error.localizedDescription)"
                    }
                    transferring = false
                }
            }
            .disabled(transferring || backup.isRunning)
            .homeDropActionStyle()
            if let transferMessage { Text(transferMessage).font(.footnote) }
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

struct PhoneOriginalView: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(MagnificationGesture().onChanged { scale = max(1, $0) })
                    .clipped()
            } else {
                ProgressView("Загрузка фотографии")
            }
        }
        .onAppear {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 2400, height: 2400),
                contentMode: .aspectFit,
                options: options
            ) { result, _ in
                if let result { image = result }
            }
        }
    }
}

struct CloudLibraryView: View {
    @Environment(CloudConnection.self) private var connection
    @State private var files: [CloudMedia] = []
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
                        ForEach(files) { media in
                            NavigationLink {
                                CloudPhotoView(media: media)
                            } label: {
                                CloudThumbnail(media: media)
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
            async let photos = connection.files(kind: "photo")
            async let videos = connection.files(kind: "video")
            let (photoFiles, videoFiles) = try await (photos, videos)
            files = (photoFiles.map { CloudMedia(file: $0, isVideo: false) }
                + videoFiles.map { CloudMedia(file: $0, isVideo: true) })
                .sorted { $0.file.modifiedAtMs > $1.file.modifiedAtMs }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct CloudMedia: Identifiable {
    let file: CloudFile
    let isVideo: Bool
    var id: String { file.id }
}

struct CloudThumbnail: View {
    @Environment(CloudConnection.self) private var connection
    let media: CloudMedia

    var body: some View {
        GeometryReader { geometry in
            Group {
                if media.isVideo {
                    ZStack {
                        Rectangle().fill(.quaternary)
                        Image(systemName: "play.rectangle.fill").font(.largeTitle)
                    }
                } else {
                    AsyncImage(url: connection.mediaURL(for: media.file)) { image in
                        image.resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    } placeholder: {
                        Rectangle().fill(.quaternary)
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .accessibilityLabel(media.file.name)
    }
}

struct CloudPhotoView: View {
    let media: CloudMedia
    @Environment(CloudConnection.self) private var connection
    @State private var player: AVPlayer?
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        VStack {
            Spacer()
            if media.isVideo, let player {
                VideoPlayer(player: player).aspectRatio(1, contentMode: .fit)
            } else {
                AsyncImage(url: connection.mediaURL(for: media.file)) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    ProgressView("Загрузка")
                }
            }
            Spacer()
            Text(media.file.name).font(.footnote).foregroundStyle(.secondary)
            Button("Сохранить на телефон") {
                saving = true
                Task {
                    do {
                        try await connection.saveToPhotoLibrary(media.file, isVideo: media.isVideo)
                        message = "Сохранено в медиатеку."
                    } catch {
                        message = "Не удалось сохранить: \(error.localizedDescription)"
                    }
                    saving = false
                }
            }
            .disabled(saving)
            .homeDropActionStyle()
            if let message { Text(message).font(.footnote) }
        }
        .navigationTitle("NAS")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if media.isVideo, let url = connection.mediaURL(for: media.file) {
                player = AVPlayer(url: url)
            }
        }
        .onDisappear { player?.pause() }
    }
}
