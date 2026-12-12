import Photos
import SwiftUI

struct AlbumsView: View {
    let space: StorageSpace
    @Environment(CloudConnection.self) private var connection
    @State private var phonePosition: String?
    @State private var cloudPosition: String?

    var body: some View {
        if space == .phone {
            PhoneAlbumsView(position: $phonePosition)
        } else {
            CloudAlbumsView(position: $cloudPosition)
                .id(CloudLibrary.scope(for: connection))
        }
    }
}

struct PhoneAlbum: Identifiable {
    let collection: PHAssetCollection
    let assets: [PHAsset]
    var id: String { collection.localIdentifier }
}

struct PhoneAlbumsView: View {
    @Binding var position: String?
    @State private var albums: [PhoneAlbum] = []
    @State private var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var creating = false
    @State private var renaming: PhoneAlbum?
    @State private var deleting: PhoneAlbum?
    @State private var name = ""
    @State private var error: String?
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 2)

    var body: some View {
        Group {
            if authorization == .authorized || authorization == .limited {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(filteredAlbums) { album in
                            NavigationLink {
                                PhoneAlbumDetailView(album: album)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    if let cover = album.assets.first {
                                        PhoneThumbnail(asset: cover, size: 400)
                                            .clipShape(RoundedRectangle(cornerRadius: 14))
                                    } else {
                                        RoundedRectangle(cornerRadius: 14)
                                            .fill(.quaternary)
                                            .aspectRatio(1, contentMode: .fit)
                                            .overlay { Image(systemName: "photo.stack") }
                                    }
                                    Text(album.collection.localizedTitle ?? "Альбом")
                                        .font(.headline)
                                    Text("\(album.assets.count) материалов")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if album.collection.canPerform(.rename) {
                                    Button("Переименовать") {
                                        name = album.collection.localizedTitle ?? ""
                                        renaming = album
                                    }
                                }
                                if album.collection.canPerform(.delete) {
                                    Button("Удалить альбом", role: .destructive) {
                                        deleting = album
                                    }
                                }
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding()
                }
                .scrollPosition(id: $position)
            } else {
                ContentUnavailableView("Нет доступа к фотографиям", systemImage: "photo")
            }
        }
        .searchable(text: $search, prompt: "Поиск альбомов")
        .modifier(SearchKeyboardDismissal(focus: $searchFocused))
        .toolbar {
            Button("Создать альбом", systemImage: "plus") { name = ""; creating = true }
                .disabled(authorization != .authorized && authorization != .limited)
        }
        .alert("Новый альбом", isPresented: $creating) {
            TextField("Название", text: $name)
            Button("Создать") { Task { await create() } }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Переименовать альбом", isPresented: Binding(
            get: { renaming != nil }, set: { if !$0 { renaming = nil } }
        )) {
            TextField("Название", text: $name)
            Button("Сохранить") {
                if let album = renaming { Task { await rename(album) } }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Удалить альбом?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        )) {
            Button("Удалить", role: .destructive) {
                if let album = deleting { Task { await delete(album) } }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Фотографии останутся в медиатеке телефона.") }
        .alert("Ошибка", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("Хорошо", role: .cancel) {}
        } message: { Text(error ?? "Неизвестная ошибка") }
        .task {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard authorization == .authorized || authorization == .limited else { return }
            reload()
        }
    }

    private func reload() {
        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .albumRegular, options: nil
        )
        var result: [PhoneAlbum] = []
        let smartTypes: [PHAssetCollectionSubtype] = [
            .smartAlbumFavorites, .smartAlbumVideos, .smartAlbumScreenshots, .smartAlbumLivePhotos
        ]
        for type in smartTypes {
            let smart = PHAssetCollection.fetchAssetCollections(
                with: .smartAlbum, subtype: type, options: nil
            )
            if let collection = smart.firstObject {
                result.append(makeAlbum(collection))
            }
        }
        collections.enumerateObjects { collection, _, _ in
            result.append(makeAlbum(collection))
        }
        albums = result
    }

    private var filteredAlbums: [PhoneAlbum] {
        albums.filter {
            let title = $0.collection.localizedTitle ?? ""
            return search.isEmpty || title.localizedCaseInsensitiveContains(search)
        }
    }

    private func makeAlbum(_ collection: PHAssetCollection) -> PhoneAlbum {
        let fetch = PHAsset.fetchAssets(in: collection, options: nil)
        var assets: [PHAsset] = []
        fetch.enumerateObjects { asset, _, _ in assets.append(asset) }
        return PhoneAlbum(collection: collection, assets: assets)
    }

    private func create() async {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { error = "Введите название альбома"; return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            }
            reload()
        } catch { self.error = error.localizedDescription }
    }

    private func rename(_ album: PhoneAlbum) async {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { error = "Введите название альбома"; return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: album.collection)?.title = title
            }
            reload()
        } catch { self.error = error.localizedDescription }
    }

    private func delete(_ album: PhoneAlbum) async {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest.deleteAssetCollections([album.collection] as NSArray)
            }
            reload()
        } catch { self.error = error.localizedDescription }
    }
}

struct PhoneAlbumDetailView: View {
    let album: PhoneAlbum
    @State private var assets: [PHAsset] = []
    @State private var library: [PHAsset] = []
    @State private var selecting = false
    @State private var error: String?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    NavigationLink {
                        GalleryViewer(collection: .phone(assets), initial: .phone(asset))
                    } label: {
                        PhoneThumbnail(asset: asset, size: 400)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if album.collection.canPerform(.removeContent) {
                            Button("Убрать из альбома", role: .destructive) {
                                Task { await update(asset, adding: false) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(album.collection.localizedTitle ?? "Альбом")
        .toolbar {
            if album.collection.canPerform(.addContent) {
                Button("Добавить", systemImage: "plus") { selecting = true }
            }
        }
        .sheet(isPresented: $selecting) {
            NavigationStack {
                List(library, id: \.localIdentifier) { asset in
                    Button {
                        Task { await update(asset, adding: true) }
                    } label: {
                        HStack {
                            PhoneThumbnail(asset: asset, size: 120)
                                .frame(width: 48, height: 48)
                            if let date = asset.creationDate {
                                Text(date, format: .dateTime.day().month().year())
                            } else {
                                Text("Без даты")
                            }
                            Spacer()
                            if assets.contains(where: {
                                $0.localIdentifier == asset.localIdentifier
                            }) {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                .navigationTitle("Добавить фотографии")
                .toolbar { Button("Готово") { selecting = false } }
            }
        }
        .alert("Ошибка", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("Хорошо", role: .cancel) {}
        } message: { Text(error ?? "Неизвестная ошибка") }
        .task {
            reload()
            let result = PHAsset.fetchAssets(with: nil)
            var loaded: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in loaded.append(asset) }
            library = loaded
        }
    }

    private func reload() {
        let result = PHAsset.fetchAssets(in: album.collection, options: nil)
        var loaded: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in loaded.append(asset) }
        assets = loaded
    }

    private func update(_ asset: PHAsset, adding: Bool) async {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                guard let request = PHAssetCollectionChangeRequest(for: album.collection) else {
                    return
                }
                if adding { request.addAssets([asset] as NSArray) }
                else { request.removeAssets([asset] as NSArray) }
            }
            reload()
            let exists = assets.contains { $0.localIdentifier == asset.localIdentifier }
            if exists != adding {
                throw ConnectionError.server("Не удалось изменить содержимое альбома")
            }
        } catch { self.error = error.localizedDescription }
    }
}
