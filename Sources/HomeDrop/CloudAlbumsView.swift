import SwiftUI

struct CloudAlbumsView: View {
    @Binding var position: String?
    @Environment(CloudConnection.self) private var connection
    @Environment(CloudLibrary.self) private var library
    @State private var albums: [CloudAlbum] = []
    @State private var availableItems: [CloudAlbumItem: CloudMedia] = [:]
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
        .modifier(SearchKeyboardDismissal(focus: $searchFocused))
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
        .task(id: "\(CloudLibrary.scope(for: connection))|\(connection.mediaRevision)") {
            await load()
        }
        .refreshable {
            await library.refresh(connection: connection)
            await load()
        }
    }

    private func load() async {
        guard connection.isConnected else {
            albums = []
            availableItems = [:]
            error = "Подключитесь к HomeDrop в настройках."
            return
        }
        do {
            async let albumList = connection.albums()
            let media = try await library.primaryMedia(connection: connection)
            let loadedAlbums = try await albumList
            try Task.checkCancellation()
            albums = loadedAlbums
            availableItems = media.reduce(into: [:]) { index, item in
                let kind = item.isVideo ? "video" : "photo"
                index[CloudAlbumItem(kind: kind, name: item.file.name)] = item
            }
            error = nil
        } catch is CancellationError {
            return
        } catch { self.error = error.localizedDescription }
    }

    private var filteredAlbums: [CloudAlbum] {
        albums.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    private func cover(for album: CloudAlbum) -> CloudMedia? {
        for item in album.items {
            if let cover = availableItems[item] { return cover }
        }
        return nil
    }

    private func availableCount(for album: CloudAlbum) -> Int {
        album.items.filter { availableItems[$0] != nil }.count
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
    @Environment(CloudLibrary.self) private var library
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
                let items = albumMedia
                ForEach(items) { item in
                    NavigationLink {
                        GalleryViewer(collection: .nas(items), initial: .nas(item))
                    } label: {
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
        .task(id: CloudLibrary.revision(for: connection)) { await load() }
    }

    private var albumMedia: [CloudMedia] {
        let items = Set((current ?? album).items)
        return media.filter {
            items.contains(CloudAlbumItem(kind: $0.isVideo ? "video" : "photo", name: $0.file.name))
        }
    }

    private func load() async {
        do {
            media = try await library.primaryMedia(connection: connection)
            current = try await connection.albums().first { $0.id == album.id }
            error = nil
        } catch is CancellationError {
            return
        } catch {
            media = []
            self.error = error.localizedDescription
        }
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
