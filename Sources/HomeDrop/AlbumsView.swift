import Photos
import SwiftUI

struct AlbumsView: View {
    let space: StorageSpace

    var body: some View {
        if space == .phone {
            PhoneAlbumsView()
        } else {
            ContentUnavailableView {
                Label("Альбомы NAS пока недоступны", systemImage: "square.stack")
            } description: {
                Text("Текущий сервер HomeDrop не предоставляет альбомы.")
            }
        }
    }
}

struct PhoneAlbum: Identifiable {
    let collection: PHAssetCollection
    let assets: [PHAsset]
    var id: String { collection.localIdentifier }
}

struct PhoneAlbumsView: View {
    @State private var albums: [PhoneAlbum] = []
    @State private var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 2)

    var body: some View {
        Group {
            if authorization == .authorized || authorization == .limited {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(albums) { album in
                            NavigationLink {
                                PhoneAlbumDetailView(album: album)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    if let cover = album.assets.first {
                                        PhoneThumbnail(asset: cover, size: 400)
                                            .clipShape(RoundedRectangle(cornerRadius: 14))
                                    }
                                    Text(album.collection.localizedTitle ?? "Альбом")
                                        .font(.headline)
                                    Text("\(album.assets.count) материалов")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
            } else {
                ContentUnavailableView("Нет доступа к фотографиям", systemImage: "photo")
            }
        }
        .task {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard authorization == .authorized || authorization == .limited else { return }
            let collections = PHAssetCollection.fetchAssetCollections(
                with: .album, subtype: .albumRegular, options: nil
            )
            var result: [PhoneAlbum] = []
            collections.enumerateObjects { collection, _, _ in
                let fetch = PHAsset.fetchAssets(in: collection, options: nil)
                var assets: [PHAsset] = []
                fetch.enumerateObjects { asset, _, _ in assets.append(asset) }
                result.append(PhoneAlbum(collection: collection, assets: assets))
            }
            albums = result
        }
    }
}

struct PhoneAlbumDetailView: View {
    let album: PhoneAlbum
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(album.assets, id: \.localIdentifier) { asset in
                    NavigationLink {
                        PhonePhotoView(asset: asset)
                    } label: {
                        PhoneThumbnail(asset: asset, size: 400)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(album.collection.localizedTitle ?? "Альбом")
    }
}
