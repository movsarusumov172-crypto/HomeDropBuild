import AVKit
import Photos
import SwiftUI

struct LibraryView: View {
    let space: StorageSpace
    @State private var phonePosition: String?
    @State private var cloudPosition: String?

    var body: some View {
        if space == .phone {
            PhoneLibraryView(position: $phonePosition)
        } else {
            CloudLibraryView(position: $cloudPosition)
        }
    }
}

struct PhoneLibraryView: View {
    @Binding var position: String?
    @AppStorage("mediaGridColumns") private var columnCount = GalleryGrid.defaultColumns
    @AppStorage("mediaGrouping") private var groupingName = GalleryGrouping.all.rawValue
    @Environment(MediaBackup.self) private var backup
    @State private var assets: [PHAsset] = []
    @State private var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var transferring = false
    @State private var message: String?
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var searchMatches: Set<String>?
    private var columns: [GridItem] { GalleryGrid.items(columnCount) }

    var body: some View {
        Group {
            if authorization == .authorized || authorization == .limited {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.items, id: \.localIdentifier) { asset in
                                    phoneTile(asset)
                                }
                            } header: {
                                if grouping != .all { GallerySectionHeader(title: section.title) }
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $position)
                .modifier(GridMagnification(columns: $columnCount))
                .overlay {
                    if assets.isEmpty {
                        ContentUnavailableView("Медиатека пуста", systemImage: "photo")
                    } else if filteredAssets.isEmpty && !search.isEmpty {
                        ContentUnavailableView.search(text: search)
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
        .searchable(text: $search, prompt: "Имя файла")
        .searchFocused($searchFocused)
        .onSubmit(of: .search) { searchFocused = false }
        .toolbar {
            GridScaleMenu(columns: $columnCount)
            GalleryGroupingMenu(grouping: $groupingName)
            Button(selecting ? "Готово" : "Выбрать") {
                selecting.toggle()
                if !selecting { selected.removeAll() }
            }
            .disabled(assets.isEmpty || transferring)
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                VStack {
                    if let message { Text(message).font(.footnote) }
                    Button("Отправить на NAS: \(selected.count)") {
                        Task { await uploadSelection() }
                    }
                    .homeDropActionStyle()
                    .disabled(selected.isEmpty || transferring || backup.isRunning)
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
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
        .task(id: "\(search):\(assets.count)") { await searchAssets() }
    }

    private var filteredAssets: [PHAsset] {
        guard let searchMatches else { return assets }
        return assets.filter { searchMatches.contains($0.localIdentifier) }
    }

    private var grouping: GalleryGrouping { GalleryGrouping(rawValue: groupingName) ?? .all }

    private var sections: [GallerySection<PHAsset>] {
        gallerySections(filteredAssets, grouping: grouping) { $0.creationDate }
    }

    @ViewBuilder
    private func phoneTile(_ asset: PHAsset) -> some View {
        if selecting {
            Button { toggle(asset.localIdentifier) } label: {
                PhoneThumbnail(asset: asset, size: 400)
                    .overlay(alignment: .bottomTrailing) {
                        SelectionMark(selected: selected.contains(asset.localIdentifier))
                    }
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                PhonePhotoView(asset: asset, assets: filteredAssets)
            } label: {
                PhoneThumbnail(asset: asset, size: 400)
            }
            .buttonStyle(.plain)
        }
    }

    private func searchAssets() async {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { searchMatches = nil; return }
        var matches = Set<String>()
        for (index, asset) in assets.enumerated() {
            guard !Task.isCancelled else { return }
            let resources = PHAssetResource.assetResources(for: asset)
            if resources.contains(where: {
                $0.originalFilename.localizedCaseInsensitiveContains(query)
            }) {
                matches.insert(asset.localIdentifier)
            }
            if index.isMultiple(of: 100) { await Task.yield() }
        }
        guard !Task.isCancelled else { return }
        searchMatches = matches
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) }
        else { selected.insert(id) }
    }

    private func uploadSelection() async {
        transferring = true
        defer { transferring = false }
        var completed = 0
        let total = selected.count
        do {
            for asset in assets where selected.contains(asset.localIdentifier) {
                try await backup.uploadSelected(asset: asset)
                completed += 1
                selected.remove(asset.localIdentifier)
                message = "Отправлено: \(completed) из \(total)"
            }
            selected.removeAll()
            message = "Отправлено материалов: \(completed)"
        } catch {
            message = "Отправлено \(completed). Ошибка: \(error.localizedDescription)"
        }
    }
}

struct SelectionMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(selected ? .purple : .white)
            .shadow(radius: 2)
            .padding(6)
            .accessibilityLabel(selected ? "Выбрано" : "Не выбрано")
    }
}

struct PhoneThumbnail: View {
    let asset: PHAsset
    let size: CGFloat
    @State private var image: UIImage?

    var body: some View {
        SquareMediaFrame { size in
            ZStack(alignment: .bottomTrailing) {
                Rectangle().fill(.quaternary)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                }
                if asset.mediaType == .video {
                    Label(formatMediaDuration(asset.duration), systemImage: "video.fill")
                        .font(.caption2.weight(.semibold))
                        .padding(6)
                        .foregroundStyle(.white)
                        .shadow(radius: 3)
                }
            }
        }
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

struct SquareMediaFrame<Content: View>: View {
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        GeometryReader { geometry in
            content(geometry.size)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
    }
}

struct PhonePhotoView: View {
    let assets: [PHAsset]
    @State private var asset: PHAsset
    @State private var selection: String
    @Environment(\.dismiss) private var dismiss
    @Environment(MediaBackup.self) private var backup
    @State private var transferMessage: String?
    @State private var transferring = false
    @State private var confirmingDelete = false
    @State private var favorite = false
    @State private var favoriteChanging = false
    @State private var favoriteOverrides: [String: Bool] = [:]
    @State private var showingInfo = false
    @State private var controlsVisible = true

    init(asset: PHAsset, assets: [PHAsset]) {
        self.assets = assets
        _asset = State(initialValue: asset)
        _selection = State(initialValue: asset.localIdentifier)
    }

    var body: some View {
        VStack {
            TabView(selection: $selection) {
                ForEach(assets, id: \.localIdentifier) { item in
                    PhoneMediaPage(asset: item) {
                        withAnimation { controlsVisible.toggle() }
                    }
                    .tag(item.localIdentifier)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            if controlsVisible {
                if let date = asset.creationDate {
                    Text(date, format: .dateTime.day().month().year())
                        .foregroundStyle(.secondary)
                }
                Button("Отправить на NAS") {
                    let target = asset
                    transferring = true
                    Task {
                        do {
                            try await backup.uploadSelected(asset: target)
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
        }
        .navigationTitle("На телефоне")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(controlsVisible ? .visible : .hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            Button("Информация", systemImage: "info.circle") { showingInfo = true }
            Button(favorite ? "Убрать из избранного" : "В избранное",
                   systemImage: favorite ? "heart.fill" : "heart") {
                Task { await toggleFavorite() }
            }
            .disabled(!asset.canPerform(.properties) || favoriteChanging)
            Button("Удалить с телефона", systemImage: "trash", role: .destructive) {
                confirmingDelete = true
            }
        }
        .sheet(isPresented: $showingInfo) {
            PhoneMediaInfoView(asset: asset)
                .presentationDetents([.medium, .large])
        }
        .alert("Удалить материал с телефона?", isPresented: $confirmingDelete) {
            Button("Удалить", role: .destructive) {
                Task {
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
                        }
                        dismiss()
                    } catch { transferMessage = error.localizedDescription }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Копия на NAS не удалится.") }
        .onAppear {
            favorite = asset.isFavorite
        }
        .onChange(of: selection) { _, selected in
            guard let next = assets.first(where: { $0.localIdentifier == selected }) else {
                transferMessage = "Не удалось открыть выбранный материал"
                return
            }
            asset = next
            favorite = favoriteOverrides[next.localIdentifier] ?? next.isFavorite
            transferMessage = nil
        }
    }

    private func toggleFavorite() async {
        guard !favoriteChanging else { return }
        favoriteChanging = true
        defer { favoriteChanging = false }
        let target = asset
        let wanted = !favorite
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest(for: target).isFavorite = wanted
            }
            let result = PHAsset.fetchAssets(
                withLocalIdentifiers: [target.localIdentifier], options: nil
            )
            guard let updated = result.firstObject, updated.isFavorite == wanted else {
                throw ConnectionError.server("Не удалось изменить избранное")
            }
            favoriteOverrides[target.localIdentifier] = updated.isFavorite
            if selection == target.localIdentifier { favorite = updated.isFavorite }
        } catch { transferMessage = error.localizedDescription }
    }
}

struct PhoneMediaPage: View {
    let asset: PHAsset
    let toggleControls: () -> Void
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if asset.mediaType == .video {
                if let player { VideoPlayer(player: player) }
                else { ProgressView("Загрузка видео") }
            } else {
                PhoneOriginalView(asset: asset).onTapGesture(perform: toggleControls)
            }
        }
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
    @Binding var position: String?
    @AppStorage("mediaGridColumns") private var columnCount = GalleryGrid.defaultColumns
    @AppStorage("mediaGrouping") private var groupingName = GalleryGrouping.all.rawValue
    @Environment(CloudConnection.self) private var connection
    @State private var files: [CloudMedia] = []
    @State private var error: String?
    @State private var loading = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var transferring = false
    @State private var message: String?
    @State private var lockedFolders: [String] = []
    private var columns: [GridItem] { GalleryGrid.items(columnCount) }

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
            } else if filteredFiles.isEmpty {
                ContentUnavailableView {
                    Label("Нет фотографий", systemImage: "photo")
                } description: {
                    if !lockedFolders.isEmpty {
                        Text("Откройте подключённые папки в настройках.")
                    }
                }
            } else {
                ScrollView {
                    if !lockedFolders.isEmpty {
                        Text("Нужно открыть папки: \(lockedFolders.joined(separator: ", "))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.items) { media in cloudTile(media) }
                            } header: {
                                if grouping != .all { GallerySectionHeader(title: section.title) }
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $position)
                .modifier(GridMagnification(columns: $columnCount))
                .refreshable { await load() }
            }
        }
        .searchable(text: $search, prompt: "Поиск фото и видео")
        .searchFocused($searchFocused)
        .onSubmit(of: .search) { searchFocused = false }
        .toolbar {
            GridScaleMenu(columns: $columnCount)
            GalleryGroupingMenu(grouping: $groupingName)
            Button(selecting ? "Готово" : "Выбрать") {
                selecting.toggle()
                if !selecting { selected.removeAll() }
            }
            .disabled(files.isEmpty || transferring)
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                VStack {
                    if let message { Text(message).font(.footnote) }
                    Button("Сохранить на телефон: \(selected.count)") {
                        Task { await downloadSelection() }
                    }
                    .homeDropActionStyle()
                    .disabled(selected.isEmpty || transferring)
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
            }
        }
        .task(id: libraryRevision) {
            await load()
        }
    }

    private var libraryRevision: String {
        "\(connection.isConnected):\(connection.linkedRevision):\(connection.mediaRevision)"
    }

    private var filteredFiles: [CloudMedia] {
        files.filter { search.isEmpty || $0.file.name.localizedCaseInsensitiveContains(search) }
    }

    private var grouping: GalleryGrouping { GalleryGrouping(rawValue: groupingName) ?? .all }

    private var sections: [GallerySection<CloudMedia>] {
        gallerySections(filteredFiles, grouping: grouping) { media in
            let timestamp = media.file.modifiedAtMs / 1000
            guard timestamp.isFinite, timestamp > 0,
                  timestamp < Date.distantFuture.timeIntervalSince1970 else { return nil }
            return Date(timeIntervalSince1970: timestamp)
        }
    }

    @ViewBuilder
    private func cloudTile(_ media: CloudMedia) -> some View {
        if selecting {
            Button {
                if selected.contains(media.id) { selected.remove(media.id) }
                else { selected.insert(media.id) }
            } label: {
                CloudThumbnail(media: media)
                    .overlay(alignment: .bottomTrailing) {
                        SelectionMark(selected: selected.contains(media.id))
                    }
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                CloudPhotoView(media: media, items: filteredFiles)
            } label: {
                CloudThumbnail(media: media)
            }
            .buttonStyle(.plain)
        }
    }

    private func downloadSelection() async {
        transferring = true
        defer { transferring = false }
        var completed = 0
        let total = selected.count
        do {
            for media in files where selected.contains(media.id) {
                try await connection.saveToPhotoLibrary(media.file, isVideo: media.isVideo)
                completed += 1
                selected.remove(media.id)
                message = "Сохранено: \(completed) из \(total)"
            }
            selected.removeAll()
            message = "Сохранено материалов: \(completed)"
        } catch {
            message = "Сохранено \(completed). Ошибка: \(error.localizedDescription)"
        }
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
            async let links = connection.linkedFolders()
            let (photoFiles, videoFiles, folders) = try await (photos, videos, links)
            var all = (photoFiles.map { CloudMedia(file: $0, isVideo: false) }
                + videoFiles.map { CloudMedia(file: $0, isVideo: true) })
            lockedFolders = folders.filter { !$0.isUnlocked }.map(\.name)
            for folder in folders where folder.isUnlocked {
                async let linkedPhotos = connection.linkedFiles(folder: folder.name, kind: "photo")
                async let linkedVideos = connection.linkedFiles(folder: folder.name, kind: "video")
                let (folderPhotos, folderVideos) = try await (linkedPhotos, linkedVideos)
                all += folderPhotos.map { CloudMedia(file: $0, isVideo: false) }
                all += folderVideos.map { CloudMedia(file: $0, isVideo: true) }
            }
            files = all.sorted { $0.file.modifiedAtMs > $1.file.modifiedAtMs }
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
        SquareMediaFrame { size in
            Group {
                if media.isVideo {
                    CloudVideoThumbnail(url: connection.mediaURL(for: media.file), size: size)
                } else {
                    CloudImageThumbnail(media: media, size: size)
                }
            }
        }
        .accessibilityLabel(media.file.name)
    }
}

struct CloudImageThumbnail: View {
    @Environment(CloudConnection.self) private var connection
    let media: CloudMedia
    let size: CGSize
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else if failed {
                Image(systemName: "photo.badge.exclamationmark")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: media.id) {
            image = nil
            failed = false
            do {
                let result = try await connection.thumbnail(for: media.file)
                guard !Task.isCancelled else { return }
                image = result
            } catch {
                if !Task.isCancelled {
                    failed = true
                    NSLog("Не удалось загрузить миниатюру: %@", error.localizedDescription)
                }
            }
        }
    }
}

struct CloudVideoThumbnail: View {
    let url: URL?
    let size: CGSize
    @State private var image: UIImage?
    @State private var duration: String?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
            }
            Label(duration ?? "Видео", systemImage: "video.fill")
                .font(.caption2.weight(.semibold))
                .padding(6)
                .foregroundStyle(.white)
                .shadow(radius: 3)
        }
        .task(id: url) {
            guard let url else { return }
            do {
                let asset = AVURLAsset(url: url)
                let durationValue = try await asset.load(.duration)
                if durationValue.seconds.isFinite && durationValue.seconds >= 0 {
                    duration = formatMediaDuration(durationValue.seconds)
                }
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 400, height: 400)
                let result = try await withTaskCancellationHandler {
                    try await generator.image(at: .zero)
                } onCancel: {
                    generator.cancelAllCGImageGeneration()
                }
                guard !Task.isCancelled else { return }
                image = UIImage(cgImage: result.image)
            } catch {
                if !Task.isCancelled {
                    NSLog("Не удалось загрузить миниатюру видео: %@", error.localizedDescription)
                }
            }
        }
    }
}

private func formatMediaDuration(_ duration: TimeInterval) -> String {
    guard duration.isFinite, duration >= 0, duration < Double(Int.max) else { return "—" }
    let seconds = Int(duration)
    let hours = seconds / 3600
    let minutes = (seconds % 3600) / 60
    let remainder = seconds % 60
    if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, remainder) }
    return String(format: "%d:%02d", minutes, remainder)
}

struct CloudPhotoView: View {
    let items: [CloudMedia]
    @State private var media: CloudMedia
    @State private var selection: String
    @Environment(\.dismiss) private var dismiss
    @Environment(CloudConnection.self) private var connection
    @State private var saving = false
    @State private var message: String?
    @State private var savingOffline = false
    @State private var confirmingDelete = false
    @State private var favorite = false
    @State private var favoriteChanging = false
    @State private var showingInfo = false
    @State private var controlsVisible = true

    init(media: CloudMedia, items: [CloudMedia]) {
        self.items = items
        _media = State(initialValue: media)
        _selection = State(initialValue: media.id)
    }

    var body: some View {
        VStack {
            TabView(selection: $selection) {
                ForEach(items) { item in
                    CloudMediaPage(media: item) {
                        withAnimation { controlsVisible.toggle() }
                    }
                    .tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            if controlsVisible {
                Text(media.file.name).font(.footnote).foregroundStyle(.secondary)
                Button("Сохранить на телефон") {
                    let target = media
                    saving = true
                    Task {
                        do {
                            try await connection.saveToPhotoLibrary(
                                target.file, isVideo: target.isVideo
                            )
                            message = "Сохранено в медиатеку."
                        } catch {
                            message = "Не удалось сохранить: \(error.localizedDescription)"
                        }
                        saving = false
                    }
                }
                .disabled(saving)
                .homeDropActionStyle()
                Button("Сохранить для офлайна") {
                    let target = media
                    savingOffline = true
                    Task {
                        do {
                            _ = try await connection.downloadFile(target.file)
                            message = "Копия доступна в разделе «Файлы» → «Телефон»."
                        } catch {
                            message = "Не удалось сохранить копию: \(error.localizedDescription)"
                        }
                        savingOffline = false
                    }
                }
                .disabled(savingOffline)
                if let message { Text(message).font(.footnote) }
            }
        }
        .navigationTitle("NAS")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(controlsVisible ? .visible : .hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            Button("Информация", systemImage: "info.circle") { showingInfo = true }
            if media.file.url.hasPrefix("/media/") {
                Button(favorite ? "Убрать из избранного" : "В избранное",
                       systemImage: favorite ? "heart.fill" : "heart") {
                    Task { await toggleFavorite() }
                }
                .disabled(favoriteChanging)
                Button("Удалить с NAS", systemImage: "trash", role: .destructive) {
                    confirmingDelete = true
                }
            }
        }
        .sheet(isPresented: $showingInfo) {
            CloudMediaInfoView(media: media)
                .presentationDetents([.medium, .large])
        }
        .alert("Переместить в недавно удалённые?", isPresented: $confirmingDelete) {
            Button("Переместить", role: .destructive) {
                Task {
                    do {
                        let kind = media.isVideo ? "video" : "photo"
                        try await connection.moveToTrash(media.file, kind: kind)
                        dismiss()
                    } catch { message = error.localizedDescription }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Копия на телефоне не удалится. Автобэкап может загрузить её снова.")
        }
        .onChange(of: selection) { _, selected in
            guard let next = items.first(where: { $0.id == selected }) else {
                message = "Не удалось открыть выбранный материал"
                return
            }
            media = next
            favorite = false
            message = nil
        }
        .task(id: media.id) {
            guard media.file.url.hasPrefix("/media/") else { return }
            do {
                let items = try await connection.favorites()
                guard !Task.isCancelled else { return }
                favorite = items.contains(favoriteItem)
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private var favoriteItem: CloudAlbumItem {
        CloudAlbumItem(kind: media.isVideo ? "video" : "photo", name: media.file.name)
    }

    private func toggleFavorite() async {
        guard !favoriteChanging else { return }
        favoriteChanging = true
        defer { favoriteChanging = false }
        let target = media
        do {
            let result = try await connection.toggleFavorite(target.file, isVideo: target.isVideo)
            let item = CloudAlbumItem(
                kind: target.isVideo ? "video" : "photo", name: target.file.name
            )
            if selection == target.id { favorite = result.contains(item) }
        } catch { message = error.localizedDescription }
    }
}

struct CloudMediaPage: View {
    let media: CloudMedia
    let toggleControls: () -> Void
    @Environment(CloudConnection.self) private var connection
    @State private var player: AVPlayer?
    @State private var scale: CGFloat = 1

    var body: some View {
        Group {
            if media.isVideo {
                if let player { VideoPlayer(player: player) }
                else { ProgressView("Загрузка видео") }
            } else {
                AsyncImage(url: connection.mediaURL(for: media.file)) { image in
                    image.resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .gesture(MagnificationGesture().onChanged { scale = max(1, $0) })
                        .clipped()
                } placeholder: { ProgressView("Загрузка") }
                .onTapGesture(perform: toggleControls)
            }
        }
        .onAppear {
            if media.isVideo, let url = connection.mediaURL(for: media.file) {
                player = AVPlayer(url: url)
            }
        }
        .onDisappear { player?.pause() }
    }
}
