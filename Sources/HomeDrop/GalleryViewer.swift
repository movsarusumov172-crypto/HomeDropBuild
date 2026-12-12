import Photos
import SwiftUI

struct GalleryViewer: View {
    // Сколько нужно тянуть вниз, чтобы закрыть просмотр, иначе контент пружинит назад.
    private static let dismissDragDistance: CGFloat = 100

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(CloudConnection.self) private var connection
    @Environment(MediaBackup.self) private var backup
    @State private var playback = GalleryPlayback()
    @State private var index: Int
    @State private var controlsVisible = true
    @State private var dragDismiss: CGFloat = 0
    @State private var showingInfo = false
    @State private var showingAlbum = false
    @State private var confirmingDelete = false
    @State private var adjusting = false
    @State private var brightness = 0.0
    @State private var contrast = 1.0
    @State private var busy = false
    @State private var message: String?
    @State private var phoneFavorites: [String: Bool] = [:]
    @State private var favorites = Set<CloudAlbumItem>()
    @State private var share: GalleryShare?
    @State private var shareDirectory: URL?
    @State private var collection: ViewerCollection

    init(collection: ViewerCollection, initial: ViewerItem) {
        if let position = collection.index(of: initial.id) {
            _collection = State(initialValue: collection)
            _index = State(initialValue: position)
        } else {
            // An album may change while its navigation link is opening.
            switch initial {
            case .nas(let file): _collection = State(initialValue: .nas([file]))
            case .phone(let asset): _collection = State(initialValue: .phone([asset]))
            }
            _index = State(initialValue: 0)
        }
    }

    private var item: ViewerItem { collection[index] }

    private var favorite: Bool {
        switch item {
        case .phone(let asset): return phoneFavorites[item.id] ?? asset.isFavorite
        case .nas: return item.albumItem.map { favorites.contains($0) } ?? false
        }
    }

    var body: some View {
        // GeometryReader даёт реальные inset'ы чёлки и полоски Home: панели
        // управления живут здесь, а не внутри страниц пейджера, которые
        // растянуты на весь экран.
        GeometryReader { screen in
            ZStack {
                Color.black.ignoresSafeArea()
                pages
                    .brightness(brightness)
                    .contrast(contrast)
                    .ignoresSafeArea()
                if controlsVisible {
                    controlsOverlay(topInset: screen.safeAreaInsets.top + 4,
                                    bottomInset: screen.safeAreaInsets.bottom + 4)
                }
                if busy {
                    ProgressView().padding(16).viewerGlass()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // При свайпе вниз уходят вместе с фото.
            .offset(y: max(0, dragDismiss))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!controlsVisible)
        .toolbar(.hidden, for: .navigationBar, .tabBar)
        .sheet(isPresented: $showingInfo) { information.presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showingAlbum) { albumPicker }
        .sheet(item: $share, onDismiss: clearShare) { GalleryShareSheet(files: $0.files) }
        .alert("Удалить материал?", isPresented: $confirmingDelete) {
            Button("Удалить", role: .destructive) { Task { await delete(item) } }
            Button("Отмена", role: .cancel) {}
        } message: {
            switch item {
            case .phone: Text("Копия на NAS останется.")
            case .nas: Text("Копия на телефоне останется. Автобэкап может загрузить её снова.")
            }
        }
        .alert("HomeDrop", isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) {
            Button("ОК") { message = nil }
        } message: { Text(message ?? "") }
        .task { await loadFavorites() }
        .task(id: index) {
            guard !Task.isCancelled else { return }
            if item.isVideo {
                // Skip intermediate videos while the user scrubs the filmstrip.
                playback.close()
                do { try await Task.sleep(for: .milliseconds(90)) }
                catch { return }
            }
            playback.open(item, connection: connection)
            if scenePhase != .active { playback.pause() }
        }
        .onChange(of: index) { _, _ in
            dragDismiss = 0
            adjusting = false
            brightness = 0
            contrast = 1
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { playback.pause() }
        }
        .onDisappear {
            playback.close()
            if share == nil { clearShare() }
        }
    }

    private var pages: some View {
        ViewerPager(count: collection.count, index: $index) { position in
            let page = collection[position]
            Group {
                if page.isVideo {
                    ViewerVideo(page: page, playback: playback)
                } else {
                    ViewerPhoto(item: page, current: index == position)
                }
            }
            // Фото растянуто на весь экран, включая зоны под чёлкой и полоской Home.
            .ignoresSafeArea()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .tint(.white)
            .environment(connection)
            .environment(\.colorScheme, .dark)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.18)) { controlsVisible.toggle() }
            }
            // Одновременный жест: горизонтальный свайп листает страницы,
            // вертикальный — тянет контент вниз и закрывает просмотр.
            .simultaneousGesture(dismissDrag)
        }
    }

    @ViewBuilder
    private func controlsOverlay(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            ViewerHeader(date: item.date) { menu }
            Spacer()
            if adjusting {
                ViewerAdjustments(brightness: $brightness, contrast: $contrast)
            }
            if item.isVideo {
                GalleryTransport(playback: playback)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
            }
            ViewerFilmstrip(collection: collection, index: $index)
            actions
        }
        .padding(.top, topInset)
        .padding(.bottom, bottomInset)
    }

    // Свайп вниз закрывает просмотр; короткий или прерванный жест возвращает фото назад.
    // Жест считается вертикальным только когда тянем сильнее по вертикали,
    // чем по горизонтали, — иначе диагональный свайп дёргает и страницу, и закрытие.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let vertical = abs(value.translation.height) > abs(value.translation.width)
                dragDismiss = vertical ? max(0, value.translation.height) : 0
            }
            .onEnded { value in
                let vertical = abs(value.translation.height) > abs(value.translation.width)
                let distance = max(value.translation.height, value.predictedEndTranslation.height)
                if vertical && distance > Self.dismissDragDistance {
                    dismiss()
                } else {
                    withAnimation(.interactiveSpring()) { dragDismiss = 0 }
                }
            }
    }

    @ViewBuilder
    private var menu: some View {
        switch item {
        case .nas(let media):
            Button("Сохранить на телефон", systemImage: "square.and.arrow.down") {
                Task { await save(media, offline: false) }
            }
            Button("Сохранить для офлайна", systemImage: "arrow.down.circle") {
                Task { await save(media, offline: true) }
            }
            if media.file.url.hasPrefix("/media/") { addToAlbum }
        case .phone(let asset):
            Button("Отправить на NAS", systemImage: "icloud.and.arrow.up") {
                Task { await upload(asset) }
            }
            .disabled(backup.isRunning)
            addToAlbum
        }
        if item.isVideo {
            Picker("Скорость", selection: $playback.speed) {
                ForEach([Float(0.5), 1, 1.5, 2], id: \.self) { speed in
                    Text("\(speed.formatted())×").tag(speed)
                }
            }
        }
    }

    private var addToAlbum: some View {
        Button("Добавить в альбом", systemImage: "folder.badge.plus") {
            playback.pause()
            showingAlbum = true
        }
    }

    @ViewBuilder
    private var information: some View {
        switch item {
        case .nas(let media): CloudMediaInfoView(media: media)
        case .phone(let asset): PhoneMediaInfoView(asset: asset)
        }
    }

    @ViewBuilder
    private var albumPicker: some View {
        switch item {
        case .nas(let media): CloudAlbumPicker(media: [media])
        case .phone(let asset): PhoneAlbumPicker(assets: [asset])
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                playback.pause()
                let target = item
                Task { await prepareShare(target) }
            } label: { icon("square.and.arrow.up") }
            .viewerGlass(interactive: true)
            .accessibilityLabel("Поделиться")
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Button { Task { await toggleFavorite(item) } } label: {
                    icon(favorite ? "heart.fill" : "heart")
                        .foregroundStyle(favorite ? Color.pink : Color.white)
                }
                .disabled(!item.canFavorite)
                .accessibilityLabel(favorite ? "Убрать из избранного" : "В избранное")
                Button {
                    playback.pause()
                    showingInfo = true
                } label: { icon("info.circle") }
                .accessibilityLabel("Информация")
                Button { adjusting.toggle() } label: {
                    icon("slider.horizontal.3")
                        .foregroundStyle(adjusting ? Color.yellow : Color.white)
                }
                .accessibilityLabel("Настроить отображение")
            }
            .padding(.horizontal, 4)
            .viewerGlass()
            Spacer(minLength: 0)
            Button {
                playback.pause()
                confirmingDelete = true
            } label: { icon("trash") }
            .viewerGlass(interactive: true)
            .disabled(!item.canDelete)
            .accessibilityLabel("Удалить")
        }
        .disabled(busy)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .viewerGroup()
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func loadFavorites() async {
        guard case .nas = item else { return }
        do {
            let result = try await connection.favorites()
            try Task.checkCancellation()
            favorites = Set(result)
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func toggleFavorite(_ target: ViewerItem) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            switch target {
            case .nas(let media):
                let result = try await connection.toggleFavorite(media.file, isVideo: media.isVideo)
                favorites = Set(result)
            case .phone(let asset):
                let wanted = !(phoneFavorites[target.id] ?? asset.isFavorite)
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest(for: asset).isFavorite = wanted
                }
                let result = PHAsset.fetchAssets(withLocalIdentifiers: [target.id], options: nil)
                guard result.firstObject?.isFavorite == wanted else {
                    throw ConnectionError.server("Не удалось изменить избранное")
                }
                phoneFavorites[target.id] = wanted
            }
        } catch { message = error.localizedDescription }
    }

    private func delete(_ target: ViewerItem) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            switch target {
            case .nas(let media):
                let kind = media.isVideo ? "video" : "photo"
                try await connection.moveToTrash(media.file, kind: kind)
            case .phone(let asset):
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets([asset] as NSArray)
                }
            }
            dismiss()
        } catch { message = error.localizedDescription }
    }

    private func save(_ media: CloudMedia, offline: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if offline {
                _ = try await connection.downloadFile(media.file)
                message = "Копия доступна в разделе «Файлы» → «Телефон»."
            } else {
                try await connection.saveToPhotoLibrary(media.file, isVideo: media.isVideo)
                message = "Сохранено в медиатеку."
            }
        } catch { message = error.localizedDescription }
    }

    private func upload(_ asset: PHAsset) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await backup.uploadSelected(asset: asset)
            message = "Материал отправлен на NAS."
        } catch { message = error.localizedDescription }
    }

    private func prepareShare(_ target: ViewerItem) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let directory = try galleryShareDirectory()
            shareDirectory = directory
            let files: [URL]
            switch target {
            case .phone(let asset):
                files = try await exportPhoneAsset(asset, directory: directory)
            case .nas(let media):
                files = [try await connection.downloadForSharing(media.file, directory: directory)]
            }
            share = GalleryShare(files: files)
        } catch {
            clearShare()
            message = error.localizedDescription
        }
    }

    private func clearShare() {
        if let shareDirectory { removeTemporaryDirectory(shareDirectory) }
        shareDirectory = nil
    }
}
