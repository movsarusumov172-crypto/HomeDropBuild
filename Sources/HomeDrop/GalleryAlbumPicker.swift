import Photos
import SwiftUI

struct PhoneAlbumPicker: View {
    @Environment(\.dismiss) private var dismiss
    let assets: [PHAsset]
    @State private var albums: [PHAssetCollection] = []
    @State private var error: String?
    @State private var working = false

    init(assets: [PHAsset]) { self.assets = assets }

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red) }
                if albums.isEmpty { Text("Нет доступных альбомов") }
                ForEach(albums, id: \.localIdentifier) { album in
                    Button(album.localizedTitle ?? "Альбом") {
                        Task { await add(to: album) }
                    }
                    .disabled(working)
                }
            }
            .navigationTitle("Добавить в альбом")
            .toolbar { Button("Отмена") { dismiss() } }
            .onAppear {
                let result = PHAssetCollection.fetchAssetCollections(
                    with: .album, subtype: .albumRegular, options: nil
                )
                var loaded: [PHAssetCollection] = []
                result.enumerateObjects { album, _, _ in
                    if album.canPerform(.addContent) { loaded.append(album) }
                }
                albums = loaded
            }
        }
    }

    private func add(to album: PHAssetCollection) async {
        working = true
        defer { working = false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: album)?.addAssets(assets as NSArray)
            }
            let result = PHAsset.fetchAssets(in: album, options: nil)
            var identifiers = Set<String>()
            result.enumerateObjects { asset, _, _ in identifiers.insert(asset.localIdentifier) }
            guard assets.allSatisfy({ identifiers.contains($0.localIdentifier) }) else {
                throw ConnectionError.server("Не удалось добавить все материалы в альбом")
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct CloudAlbumPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CloudConnection.self) private var connection
    let media: [CloudMedia]
    @State private var albums: [CloudAlbum] = []
    @State private var error: String?
    @State private var working = false

    init(media: [CloudMedia]) { self.media = media }

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red) }
                if albums.isEmpty && error == nil { Text("Нет доступных альбомов") }
                ForEach(albums) { album in
                    Button(album.name) { Task { await add(to: album) } }
                        .disabled(working)
                }
            }
            .navigationTitle("Добавить в альбом")
            .toolbar { Button("Отмена") { dismiss() } }
            .task {
                do {
                    albums = try await connection.albums().filter { $0.id != "homedrop-favorites" }
                }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    private func add(to album: CloudAlbum) async {
        working = true
        defer { working = false }
        var completed = 0
        do {
            let existing = Set(album.items)
            for item in media {
                let entry = CloudAlbumItem(
                    kind: item.isVideo ? "video" : "photo", name: item.file.name
                )
                if !existing.contains(entry) {
                    _ = try await connection.changeAlbum(action: "add", id: album.id, item: entry)
                }
                completed += 1
            }
            dismiss()
        } catch {
            self.error = "Добавлено \(completed) из \(media.count): \(error.localizedDescription)"
        }
    }
}
