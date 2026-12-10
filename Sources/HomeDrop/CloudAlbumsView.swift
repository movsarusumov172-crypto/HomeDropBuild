import SwiftUI

struct CloudAlbumsView: View {
    @Binding var position: String?
    @Environment(CloudConnection.self) private var connection
    @State private var albums: [CloudAlbum] = []
    @State private var media: [CloudMedia] = []
    @State private var availableItems = Set<CloudAlbumItem>()
    @State private var error: String?
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var showingCreate = false
    @State private var name = ""
    @State private var renaming: CloudAlbum?
    @State private var deleting: CloudAlbum?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 2)

    var body: some View {
        ScrollView {
            NavigationLink {
                TrashView()
            } label: {
                Label("Недавно удалённые", systemImage: "trash")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            if let error {
                ContentUnavailableView {
                    Label("Не удалось загрузить альбомы", systemImage: "square.stack")
                } description: { Text(error) }
            } else if filteredAlbums.isEmpty {
                ContentUnavailableView("Нет альбомов", systemImage: "square.stack")
            } else {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(filteredAlbums) { album in
                        NavigationLink {
                            CloudAlbumDetailView(album: album)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                if let cover = cover(for: album) {
                                    CloudThumbnail(media: cover)
                                        .clipShape(RoundedRectangle(cornerRadius: 14))
                                } else {
                                    RoundedRectangle(cornerRadius: 14)
                                        .fill(.purple.opacity(0.14))
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            Image(systemName: "photo.stack").font(.largeTitle)
                                        }
                                }
                                Text(album.name).font(.headline)
                                Text("\(availableCount(for: album)) материалов")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if album.id != "homedrop-favorites" {
                                Button("Переименовать") { name = album.name; renaming = album }
                                Button("Удалить", role: .destructive) { deleting = album }
                            }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding()
            }
        }
        .searchable(text: $search, prompt: "Поиск альбомов")
        .searchFocused($searchFocused)
        .onSubmit(of: .search) { searchFocused = false }
        .scrollPosition(id: $position)
        .toolbar {
            Button("Создать альбом", systemImage: "plus") { name = ""; showingCreate = true }
                .disabled(!connection.isConnected)
        }
        .alert("Новый альбом", isPresented: $showingCreate) {
            TextField("Название", text: $name)
            Button("Создать") { Task { await change(action: "create", name: name) } }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Переименовать альбом", isPresented: Binding(
            get: { renaming != nil }, set: { if !$0 { renaming = nil } }
        )) {
            TextField("Название", text: $name)
            Button("Сохранить") {
                if let album = renaming {
                    Task { await change(action: "rename", id: album.id, name: name) }
                }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Удалить альбом?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        )) {
            Button("Удалить", role: .destructive) {
                if let album = deleting { Task { await change(action: "delete", id: album.id) } }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Фотографии и видео на NAS останутся.") }
        .task(id: "\(connection.isConnected):\(connection.mediaRevision)") { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard connection.isConnected else {
            error = "Подключитесь к HomeDrop в настройках."
            return
        }
        do {
            async let albumList = connection.albums()
            async let photos = connection.files(kind: "photo")
            async let videos = connection.files(kind: "video")
            let (loadedAlbums, photoFiles, videoFiles) = try await (albumList, photos, videos)
            albums = loadedAlbums
            media = photoFiles.map { CloudMedia(file: $0, isVideo: false) }
                + videoFiles.map { CloudMedia(file: $0, isVideo: true) }
            availableItems = Set(media.map {
                CloudAlbumItem(kind: $0.isVideo ? "video" : "photo", name: $0.file.name)
            })
            error = nil
        }
        catch { self.error = error.localizedDescription }
    }

    private var filteredAlbums: [CloudAlbum] {
        albums.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    private func cover(for album: CloudAlbum) -> CloudMedia? {
        for item in album.items {
            if let cover = media.first(where: {
                $0.file.name == item.name && ($0.isVideo ? "video" : "photo") == item.kind
            }) {
                return cover
            }
        }
        return nil
    }

    private func availableCount(for album: CloudAlbum) -> Int {
        album.items.filter { availableItems.contains($0) }.count
    }

    private func change(action: String, id: String? = nil, name: String? = nil) async {
        do {
            albums = try await connection.changeAlbum(action: action, id: id, name: name)
            error = nil
        }
        catch { self.error = error.localizedDescription }
    }
}

struct CloudAlbumDetailView: View {
    @Environment(CloudConnection.self) private var connection
    let album: CloudAlbum
    @State private var current: CloudAlbum?
    @State private var media: [CloudMedia] = []
    @State private var selecting = false
    @State private var error: String?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            if let error { Text(error).foregroundStyle(.red).padding() }
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(albumMedia) { item in
                    NavigationLink { CloudPhotoView(media: item, items: albumMedia) } label: {
                        CloudThumbnail(media: item)
                    }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Сделать обложкой") {
                                Task { await change("cover", media: item) }
                            }
                            Button("Убрать из альбома", role: .destructive) {
                                Task { await change("remove", media: item) }
                            }
                        }
                }
            }
        }
        .navigationTitle(current?.name ?? album.name)
        .toolbar { Button("Добавить", systemImage: "plus") { selecting = true } }
        .sheet(isPresented: $selecting) {
            NavigationStack {
                List(media) { item in
                    Button {
                        Task { await change("add", media: item) }
                    } label: {
                        Label(item.file.name, systemImage: item.isVideo ? "video" : "photo")
                    }
                }
                .navigationTitle("Добавить в альбом")
                .toolbar { Button("Готово") { selecting = false } }
            }
        }
        .task { await load() }
    }

    private var albumMedia: [CloudMedia] {
        let items = Set((current ?? album).items)
        return media.filter {
            items.contains(CloudAlbumItem(kind: $0.isVideo ? "video" : "photo", name: $0.file.name))
        }
    }

    private func load() async {
        do {
            async let photos = connection.files(kind: "photo")
            async let videos = connection.files(kind: "video")
            let (photoFiles, videoFiles) = try await (photos, videos)
            media = photoFiles.map { CloudMedia(file: $0, isVideo: false) }
                + videoFiles.map { CloudMedia(file: $0, isVideo: true) }
            current = try await connection.albums().first { $0.id == album.id }
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func change(_ action: String, media: CloudMedia) async {
        let item = CloudAlbumItem(kind: media.isVideo ? "video" : "photo", name: media.file.name)
        do {
            current = try await connection.changeAlbum(action: action, id: album.id, item: item)
                .first { $0.id == album.id }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
