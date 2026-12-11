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

private struct OpenPhoneAsset: Hashable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }

    static func == (left: OpenPhoneAsset, right: OpenPhoneAsset) -> Bool {
        left.id == right.id
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct OpenCloudMedia: Hashable {
    let media: CloudMedia

    static func == (left: OpenCloudMedia, right: OpenCloudMedia) -> Bool {
        left.media.id == right.media.id
    }

    func hash(into hasher: inout Hasher) { hasher.combine(media.id) }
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
    @State private var searchResults: [PHAsset] = []
    @State private var sections: [GallerySection<PHAsset>] = []
    @State private var sectionIDs: [String] = []
    @State private var share: GalleryShare?
    @State private var shareDirectory: URL?
    @State private var infoAsset: PHAsset?
    @State private var pendingDeletion: [PHAsset] = []
    @State private var actionError: String?
    @State private var albumAssets: [PHAsset] = []
    @State private var sharingProgress: String?
    @State private var openedAsset: OpenPhoneAsset?
    private var columns: [GridItem] { GalleryGrid.items(columnCount) }

    private var galleryContent: some View {
        Group {
            if authorization == .authorized || authorization == .limited {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.items, id: \.localIdentifier) { asset in
                                    phoneTile(asset)
                                        .gallerySelectionFrame(
                                            id: asset.localIdentifier, enabled: selecting
                                        )
                                }
                            } header: {
                                if grouping != .all { GallerySectionHeader(title: section.title) }
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $position)
                .defaultScrollAnchor(.bottom)
                .modifier(GalleryDragSelection(
                    enabled: selecting, items: sectionIDs,
                    selected: $selected
                ))
                .modifier(GridMagnification(columns: $columnCount, enabled: !selecting))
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
    }

    private var galleryWithControls: some View {
        galleryContent
        .searchable(text: $search, prompt: "Имя файла")
        .onChange(of: groupingName) { _, _ in rebuildSections() }
        .overlay {
            if let sharingProgress {
                ProgressView(sharingProgress).padding().background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .modifier(SearchKeyboardDismissal(focus: $searchFocused))
        .toolbar {
            GridScaleMenu(columns: $columnCount)
            GalleryGroupingMenu(grouping: $groupingName)
            Button(selecting ? "Готово" : "Выбрать") {
                selecting.toggle()
                if !selecting { selected.removeAll() }
            }
            .disabled(assets.isEmpty || transferring)
            if selecting {
                Button("Выбрать все") { selected.formUnion(filteredAssets.map(\.localIdentifier)) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                VStack {
                    if let message { Text(message).font(.footnote) }
                    Text("Выбрано: \(selected.count)").font(.footnote)
                    HStack {
                        Button("Поделиться", systemImage: "square.and.arrow.up") {
                            Task { await shareAssets(selectedAssets) }
                        }
                        Menu("Действия", systemImage: "ellipsis.circle") {
                            Button("Добавить в альбом", systemImage: "folder.badge.plus") {
                                albumAssets = selectedAssets
                            }
                            Button("В избранное", systemImage: "heart") {
                                Task { await setFavorite(selectedAssets, value: true) }
                            }
                            Button("Скрыть", systemImage: "eye.slash") {
                                Task { await setHidden(selectedAssets) }
                            }
                            Button("Дублировать", systemImage: "plus.square.on.square") {
                                Task { await duplicateAssets(selectedAssets) }
                            }
                            Button("Удалить с телефона", systemImage: "trash", role: .destructive) {
                                pendingDeletion = selectedAssets
                            }
                        }
                    }
                    .disabled(selected.isEmpty || transferring)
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
    }

    var body: some View {
        galleryWithControls
        .task {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard authorization == .authorized || authorization == .limited else { return }
            await reloadAssets()
        }
        .task(id: "\(search):\(assets.count)") { await searchAssets() }
        .navigationDestination(item: $openedAsset) { item in
            PhonePhotoView(asset: item.asset, assets: filteredAssets)
        }
        .sheet(item: $share, onDismiss: clearShare) { item in
            GalleryShareSheet(files: item.files)
        }
        .sheet(isPresented: Binding(
            get: { infoAsset != nil }, set: { if !$0 { infoAsset = nil } }
        )) {
            if let infoAsset { PhoneMediaInfoView(asset: infoAsset) }
        }
        .sheet(isPresented: Binding(
            get: { !albumAssets.isEmpty }, set: { if !$0 { albumAssets = [] } }
        )) { PhoneAlbumPicker(assets: albumAssets) }
        .alert("Удалить с телефона?", isPresented: Binding(
            get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } }
        ), presenting: pendingDeletion) { targets in
            Button("Удалить", role: .destructive) { Task { await deleteAssets(targets) } }
            Button("Отмена", role: .cancel) { pendingDeletion = [] }
        } message: { _ in Text("Копии на NAS не удалятся.") }
        .alert("Не удалось выполнить действие", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) {
            Button("ОК", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "") }
    }

    private var selectedAssets: [PHAsset] {
        assets.filter { selected.contains($0.localIdentifier) }
    }

    private var filteredAssets: [PHAsset] {
        searchMatches == nil ? assets : searchResults
    }

    private var grouping: GalleryGrouping { GalleryGrouping(rawValue: groupingName) ?? .all }

    private func rebuildSections() {
        sections = gallerySections(filteredAssets, grouping: grouping) { $0.creationDate }
        sectionIDs = sections.flatMap { $0.items.map(\.localIdentifier) }
    }

    private func phoneTile(_ asset: PHAsset) -> some View {
        Button {
            if selecting { toggle(asset.localIdentifier) }
            else { openedAsset = OpenPhoneAsset(asset: asset) }
        } label: {
            PhoneThumbnail(asset: asset, size: 400)
                .overlay(alignment: .bottomTrailing) {
                    if selecting {
                        SelectionMark(selected: selected.contains(asset.localIdentifier))
                    }
                }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !selecting {
                Button("Выбрать", systemImage: "checkmark.circle") {
                    selecting = true
                    selected = [asset.localIdentifier]
                }
                Button("Поделиться", systemImage: "square.and.arrow.up") {
                    Task { await shareAssets([asset]) }
                }
                Button("Добавить в альбом", systemImage: "folder.badge.plus") {
                    albumAssets = [asset]
                }
                Button(asset.isFavorite ? "Убрать из избранного" : "В избранное",
                       systemImage: "heart") {
                    Task { await setFavorite([asset], value: !asset.isFavorite) }
                }
                .disabled(!asset.canPerform(.properties))
                Button("Скрыть", systemImage: "eye.slash") {
                    Task { await setHidden([asset]) }
                }
                .disabled(!asset.canPerform(.properties))
                Button("Дублировать", systemImage: "plus.square.on.square") {
                    Task { await duplicateAssets([asset]) }
                }
                Button("Информация", systemImage: "info.circle") { infoAsset = asset }
                Button("Удалить с телефона", systemImage: "trash", role: .destructive) {
                    pendingDeletion = [asset]
                }
            }
        } preview: {
            PhoneContextPreview(asset: asset)
        }
    }

    private func searchAssets() async {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchMatches = nil
            searchResults = []
            rebuildSections()
            return
        }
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
        searchResults = assets.filter { matches.contains($0.localIdentifier) }
        rebuildSections()
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) }
        else { selected.insert(id) }
    }

    private func clearShare() {
        if let shareDirectory { removeTemporaryDirectory(shareDirectory) }
        shareDirectory = nil
    }

    private func reloadAssets() async {
        let loaded = await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            let result = PHAsset.fetchAssets(with: options)
            var assets: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in assets.append(asset) }
            return assets
        }.value
        guard !Task.isCancelled else { return }
        assets = loaded
        updateSearchResults()
    }

    private func duplicateAssets(_ targets: [PHAsset]) async {
        guard !targets.isEmpty else { return }
        transferring = true
        sharingProgress = "Подготовка копий…"
        defer { transferring = false; sharingProgress = nil }
        var completed = 0
        do {
            for asset in targets {
                let directory = try galleryShareDirectory()
                do {
                    let resources = PHAssetResource.assetResources(for: asset).filter {
                        [.photo, .video, .pairedVideo, .alternatePhoto].contains($0.type)
                    }
                    let files = try await exportPhoneAsset(asset, directory: directory)
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        request.creationDate = asset.creationDate
                        request.location = asset.location
                        for (resource, file) in zip(resources, files) {
                            request.addResource(with: resource.type, fileURL: file, options: nil)
                        }
                    }
                    removeTemporaryDirectory(directory)
                } catch {
                    removeTemporaryDirectory(directory)
                    throw error
                }
                completed += 1
                sharingProgress = "Создано копий: \(completed) из \(targets.count)"
            }
        } catch {
            actionError = "Создано копий \(completed) из \(targets.count): "
                + error.localizedDescription
        }
        await reloadAssets()
    }

    private func shareAssets(_ targets: [PHAsset]) async {
        guard !targets.isEmpty else { return }
        transferring = true
        sharingProgress = "Подготовка материалов…"
        defer { transferring = false; sharingProgress = nil }
        var directory: URL?
        do {
            let folder = try galleryShareDirectory()
            directory = folder
            var files: [URL] = []
            for asset in targets {
                files += try await exportPhoneAsset(asset, directory: folder)
                sharingProgress = "Подготовлено \(files.count) файлов"
            }
            shareDirectory = folder
            share = GalleryShare(files: files)
        } catch {
            if let directory { removeTemporaryDirectory(directory) }
            actionError = error.localizedDescription
        }
    }

    private func setFavorite(_ targets: [PHAsset], value: Bool) async {
        guard targets.allSatisfy({ $0.canPerform(.properties) }) else {
            actionError = "Некоторые материалы нельзя изменить."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for asset in targets { PHAssetChangeRequest(for: asset).isFavorite = value }
            }
            let updated = PHAsset.fetchAssets(
                withLocalIdentifiers: targets.map(\.localIdentifier), options: nil
            )
            var byID: [String: PHAsset] = [:]
            updated.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
            assets = assets.map { byID[$0.localIdentifier] ?? $0 }
            updateSearchResults()
        } catch { actionError = error.localizedDescription }
    }

    private func setHidden(_ targets: [PHAsset]) async {
        guard targets.allSatisfy({ $0.canPerform(.properties) }) else {
            actionError = "Некоторые материалы нельзя скрыть."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for asset in targets { PHAssetChangeRequest(for: asset).isHidden = true }
            }
            let ids = Set(targets.map(\.localIdentifier))
            assets.removeAll { ids.contains($0.localIdentifier) }
            updateSearchResults()
            selected.subtract(ids)
        } catch { actionError = error.localizedDescription }
    }

    private func deleteAssets(_ targets: [PHAsset]) async {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(targets as NSArray)
            }
            let ids = Set(targets.map(\.localIdentifier))
            assets.removeAll { ids.contains($0.localIdentifier) }
            updateSearchResults()
            selected.subtract(ids)
        } catch { actionError = error.localizedDescription }
        pendingDeletion = []
    }

    private func updateSearchResults() {
        if let searchMatches {
            searchResults = assets.filter { searchMatches.contains($0.localIdentifier) }
        }
        rebuildSections()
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
    @State private var requestID: PHImageRequestID?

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
            guard requestID == nil else { return }
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            requestID = PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: size, height: size),
                contentMode: .aspectFill,
                options: options
            ) { result, _ in
                if let result { image = result }
            }
        }
        .onDisappear {
            if let requestID { PHImageManager.default().cancelImageRequest(requestID) }
            requestID = nil
            image = nil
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
    @State private var currentIndex: Int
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
        _currentIndex = State(initialValue: assets.firstIndex {
            $0.localIdentifier == asset.localIdentifier
        } ?? 0)
    }

    var body: some View {
        VStack {
            TabView(selection: $selection) {
                ForEach(GalleryPager.visibleIndices(count: assets.count, current: currentIndex),
                        id: \.self) { index in
                    let item = assets[index]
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
            guard let index = assets.firstIndex(where: { $0.localIdentifier == selected }) else {
                transferMessage = "Не удалось открыть выбранный материал"
                return
            }
            currentIndex = index
            let next = assets[index]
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
    @State private var loadingMore = false
    @State private var libraryLoadID = UUID()
    @State private var search = ""
    @State private var searchResults: [CloudMedia] = []
    @State private var sections: [GallerySection<CloudMedia>] = []
    @State private var sectionIDs: [String] = []
    @FocusState private var searchFocused: Bool
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var transferring = false
    @State private var message: String?
    @State private var lockedFolders: [String] = []
    @State private var share: GalleryShare?
    @State private var shareDirectory: URL?
    @State private var infoMedia: CloudMedia?
    @State private var pendingDeletion: [CloudMedia] = []
    @State private var actionError: String?
    @State private var albumMedia: [CloudMedia] = []
    @State private var sharingProgress: String?
    @State private var openedMedia: OpenCloudMedia?
    private var columns: [GridItem] { GalleryGrid.items(columnCount) }

    private var galleryContent: some View {
        Group {
            if loading && files.isEmpty {
                ProgressView("Загрузка медиатеки")
            } else if let error, files.isEmpty {
                ContentUnavailableView {
                    Label("Не удалось загрузить медиатеку", systemImage: "wifi.slash")
                } description: {
                    Text(error)
                }
            } else if filteredFiles.isEmpty {
                ContentUnavailableView {
                    Label("Нет фотографий", systemImage: "photo")
                } description: {
                    if loadingMore {
                        Text("Загрузка остальных фотографий продолжается.")
                    } else if !lockedFolders.isEmpty {
                        Text("Откройте подключённые папки в настройках.")
                    }
                }
            } else {
                ScrollView {
                    if let error {
                        Text("Не удалось обновить медиатеку: \(error)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                    if !lockedFolders.isEmpty {
                        Text("Нужно открыть папки: \(lockedFolders.joined(separator: ", "))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.items) { media in
                                    cloudTile(media)
                                        .gallerySelectionFrame(id: media.id, enabled: selecting)
                                }
                            } header: {
                                if grouping != .all { GallerySectionHeader(title: section.title) }
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $position)
                .defaultScrollAnchor(.bottom)
                .modifier(GalleryDragSelection(
                    enabled: selecting, items: sectionIDs,
                    selected: $selected
                ))
                .modifier(GridMagnification(columns: $columnCount, enabled: !selecting))
                .refreshable { await load() }
            }
        }
    }

    private var galleryWithControls: some View {
        galleryContent
        .searchable(text: $search, prompt: "Поиск фото и видео")
        .onChange(of: search) { _, _ in updateSearchResults() }
        .onChange(of: groupingName) { _, _ in rebuildSections() }
        .overlay {
            if let sharingProgress {
                ProgressView(sharingProgress).padding().background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .modifier(SearchKeyboardDismissal(focus: $searchFocused))
        .toolbar {
            GridScaleMenu(columns: $columnCount)
            GalleryGroupingMenu(grouping: $groupingName)
            Button(selecting ? "Готово" : "Выбрать") {
                selecting.toggle()
                if !selecting { selected.removeAll() }
            }
            .disabled(files.isEmpty || transferring)
            if selecting {
                Button("Выбрать все") { selected.formUnion(filteredFiles.map(\.id)) }
                    .disabled(loadingMore)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                VStack {
                    if let message { Text(message).font(.footnote) }
                    Text("Выбрано: \(selected.count)").font(.footnote)
                    HStack {
                        Button("Поделиться", systemImage: "square.and.arrow.up") {
                            Task { await shareMedia(selectedMedia) }
                        }
                        Menu("Действия", systemImage: "ellipsis.circle") {
                            Button("Добавить в альбом", systemImage: "folder.badge.plus") {
                                albumMedia = selectedMedia
                            }
                            Button("В избранное", systemImage: "heart") {
                                Task { await addFavorites(selectedMedia) }
                            }
                            Button("Удалить с NAS", systemImage: "trash", role: .destructive) {
                                pendingDeletion = selectedMedia
                            }
                        }
                        .disabled(!selectedMedia.allSatisfy { $0.file.url.hasPrefix("/media/") })
                    }
                    .disabled(selected.isEmpty || transferring)
                    Button("Сохранить на телефон: \(selected.count)") {
                        Task { await downloadSelection() }
                    }
                    .homeDropActionStyle()
                    .disabled(selected.isEmpty || transferring)
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
            } else if loadingMore {
                ProgressView("Загружено: \(files.count). Загружаем более старые материалы…")
                    .font(.footnote)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }
    }

    var body: some View {
        galleryWithControls
        .task(id: libraryRevision) {
            await load()
        }
        .navigationDestination(item: $openedMedia) { item in
            CloudPhotoView(media: item.media, items: filteredFiles)
        }
        .sheet(item: $share, onDismiss: clearShare) { item in
            GalleryShareSheet(files: item.files)
        }
        .sheet(item: $infoMedia) { media in CloudMediaInfoView(media: media) }
        .sheet(isPresented: Binding(
            get: { !albumMedia.isEmpty }, set: { if !$0 { albumMedia = [] } }
        )) { CloudAlbumPicker(media: albumMedia) }
        .alert("Переместить в недавно удалённые?", isPresented: Binding(
            get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } }
        ), presenting: pendingDeletion) { targets in
            Button("Переместить", role: .destructive) { Task { await deleteMedia(targets) } }
            Button("Отмена", role: .cancel) { pendingDeletion = [] }
        } message: { _ in
            Text("Копии на телефоне не удалятся. Автобэкап может загрузить их снова.")
        }
        .alert("Не удалось выполнить действие", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) {
            Button("ОК", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "") }
    }

    private var selectedMedia: [CloudMedia] {
        files.filter { selected.contains($0.id) }
    }

    private var libraryRevision: String {
        "\(connection.isConnected):\(connection.linkedRevision):\(connection.mediaRevision)"
    }

    private var filteredFiles: [CloudMedia] {
        search.isEmpty ? files : searchResults
    }

    private func updateSearchResults() {
        searchResults = search.isEmpty ? [] : files.filter {
            $0.file.name.localizedCaseInsensitiveContains(search)
        }
        rebuildSections()
    }

    private var grouping: GalleryGrouping { GalleryGrouping(rawValue: groupingName) ?? .all }

    private func rebuildSections() {
        sections = gallerySections(filteredFiles, grouping: grouping) { media in
            let timestamp = media.file.modifiedAtMs / 1000
            guard timestamp.isFinite, timestamp > 0,
                  timestamp < Date.distantFuture.timeIntervalSince1970 else { return nil }
            return Date(timeIntervalSince1970: timestamp)
        }
        sectionIDs = sections.flatMap { $0.items.map(\.id) }
    }

    private func cloudTile(_ media: CloudMedia) -> some View {
        Button {
            if selecting {
                if selected.contains(media.id) { selected.remove(media.id) }
                else { selected.insert(media.id) }
            } else { openedMedia = OpenCloudMedia(media: media) }
        } label: {
            CloudThumbnail(media: media)
                .overlay(alignment: .bottomTrailing) {
                    if selecting {
                        SelectionMark(selected: selected.contains(media.id))
                    }
                }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !selecting {
                Button("Выбрать", systemImage: "checkmark.circle") {
                    selecting = true
                    selected = [media.id]
                }
                Button("Поделиться", systemImage: "square.and.arrow.up") {
                    Task { await shareMedia([media]) }
                }
                Button("Сохранить на телефон", systemImage: "square.and.arrow.down") {
                    Task { await saveMedia(media) }
                }
                if media.file.url.hasPrefix("/media/") {
                    Button("Добавить в альбом", systemImage: "folder.badge.plus") {
                        albumMedia = [media]
                    }
                    Button("Добавить в избранное", systemImage: "heart") {
                        Task { await addFavorites([media]) }
                    }
                    Button("Удалить с NAS", systemImage: "trash", role: .destructive) {
                        pendingDeletion = [media]
                    }
                }
                Button("Информация", systemImage: "info.circle") { infoMedia = media }
            }
        } preview: {
            CloudContextPreview(media: media)
        }
    }

    private func clearShare() {
        if let shareDirectory { removeTemporaryDirectory(shareDirectory) }
        shareDirectory = nil
    }

    private func shareMedia(_ targets: [CloudMedia]) async {
        guard !targets.isEmpty else { return }
        transferring = true
        sharingProgress = "Загрузка материалов…"
        defer { transferring = false; sharingProgress = nil }
        var directory: URL?
        do {
            let folder = try galleryShareDirectory()
            directory = folder
            var files: [URL] = []
            for media in targets {
                files.append(try await connection.downloadForSharing(media.file, directory: folder))
                sharingProgress = "Подготовлено \(files.count) из \(targets.count)"
            }
            shareDirectory = folder
            share = GalleryShare(files: files)
        } catch {
            if let directory { removeTemporaryDirectory(directory) }
            actionError = error.localizedDescription
        }
    }

    private func saveMedia(_ media: CloudMedia) async {
        do { try await connection.saveToPhotoLibrary(media.file, isVideo: media.isVideo) }
        catch { actionError = error.localizedDescription }
    }

    private func addFavorites(_ targets: [CloudMedia]) async {
        do {
            let current = Set(try await connection.favorites())
            for media in targets {
                let item = CloudAlbumItem(
                    kind: media.isVideo ? "video" : "photo", name: media.file.name
                )
                if !current.contains(item) {
                    _ = try await connection.toggleFavorite(media.file, isVideo: media.isVideo)
                }
            }
        } catch { actionError = error.localizedDescription }
    }

    private func deleteMedia(_ targets: [CloudMedia]) async {
        var completed = 0
        do {
            for media in targets {
                try await connection.moveToTrash(media.file, kind: media.isVideo ? "video" : "photo")
                selected.remove(media.id)
                completed += 1
            }
        } catch {
            actionError = "Перемещено \(completed) из \(targets.count): \(error.localizedDescription)"
        }
        pendingDeletion = []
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
        let currentLoadID = UUID()
        libraryLoadID = currentLoadID
        guard connection.isConnected else {
            files = []
            searchResults = []
            rebuildSections()
            error = "Подключите устройство к серверу в настройках."
            return
        }
        loading = true
        loadingMore = false
        selected.removeAll()
        files = []
        searchResults = []
        rebuildSections()
        defer {
            if libraryLoadID == currentLoadID { loading = false; loadingMore = false }
        }
        do {
            var cursor: String?
            repeat {
                let page = try await connection.libraryPage(cursor: cursor)
                try Task.checkCancellation()
                guard libraryLoadID == currentLoadID else { return }
                guard page.files.allSatisfy({ $0.kind == "photo" || $0.kind == "video" }) else {
                    throw ConnectionError.server("Сервер вернул неизвестный тип медиафайла")
                }
                let olderFiles = page.files.reversed().map {
                    CloudMedia(file: $0.file, isVideo: $0.kind == "video")
                }
                files.insert(contentsOf: olderFiles, at: 0)
                lockedFolders = page.lockedFolders
                cursor = page.nextCursor
                loading = false
                loadingMore = cursor != nil
                updateSearchResults()
                error = nil
                if cursor != nil { try await Task.sleep(nanoseconds: 100_000_000) }
            } while cursor != nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, libraryLoadID == currentLoadID else { return }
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
                    CloudVideoThumbnail(media: media, size: size)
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
        .onDisappear { image = nil }
    }
}

struct CloudVideoThumbnail: View {
    @Environment(CloudConnection.self) private var connection
    let media: CloudMedia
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
        .task(id: media.id) {
            guard let url = connection.mediaURL(for: media.file) else { return }
            do {
                image = try await connection.thumbnail(for: media.file, fallbackToOriginal: false)
                guard !Task.isCancelled else { return }
                if let seconds = try await connection.videoDuration(url: url) {
                    duration = formatMediaDuration(seconds)
                }
            } catch ThumbnailError.unavailable {
                do {
                    let result = try await connection.videoThumbnail(url: url)
                    guard !Task.isCancelled else { return }
                    image = result.0
                    if let seconds = result.1 { duration = formatMediaDuration(seconds) }
                } catch {
                    if !Task.isCancelled {
                        NSLog("Не удалось загрузить миниатюру видео: %@", error.localizedDescription)
                    }
                }
            } catch {
                if !Task.isCancelled {
                    NSLog("Не удалось загрузить миниатюру видео: %@", error.localizedDescription)
                }
            }
        }
        .onDisappear { image = nil; duration = nil }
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
    @State private var currentIndex: Int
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
        _currentIndex = State(initialValue: items.firstIndex { $0.id == media.id } ?? 0)
    }

    var body: some View {
        VStack {
            TabView(selection: $selection) {
                ForEach(GalleryPager.visibleIndices(count: items.count, current: currentIndex),
                        id: \.self) { index in
                    let item = items[index]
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
            guard let index = items.firstIndex(where: { $0.id == selected }) else {
                message = "Не удалось открыть выбранный материал"
                return
            }
            currentIndex = index
            let next = items[index]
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
    @State private var image: UIImage?
    @State private var imageError: String?

    var body: some View {
        Group {
            if media.isVideo {
                if let player { VideoPlayer(player: player) }
                else { ProgressView("Загрузка видео") }
            } else {
                if let image {
                    Image(uiImage: image).resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .gesture(MagnificationGesture().onChanged { scale = max(1, $0) })
                        .clipped()
                        .onTapGesture(perform: toggleControls)
                } else if let imageError {
                    ContentUnavailableView(imageError, systemImage: "photo.badge.exclamationmark")
                } else {
                    ProgressView("Загрузка")
                }
            }
        }
        .onAppear {
            if media.isVideo, let url = connection.mediaURL(for: media.file) {
                player = AVPlayer(url: url)
            }
        }
        .task(id: media.id) {
            guard !media.isVideo else { return }
            do {
                let result = try await connection.thumbnail(for: media.file, maxPixels: 2400)
                guard !Task.isCancelled else { return }
                image = result
            } catch {
                if !Task.isCancelled { imageError = "Не удалось загрузить фото" }
            }
        }
        .onDisappear { player?.pause() }
    }
}
