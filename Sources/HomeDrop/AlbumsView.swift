import SwiftUI

struct AlbumsView: View {
    let space: StorageSpace
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 2)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DemoNotice()
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(DemoLibrary.albums(in: space)) { album in
                        NavigationLink {
                            AlbumDetailView(album: album)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                if let cover = album.photos.first {
                                    PhotoTile(photo: cover)
                                        .clipShape(RoundedRectangle(cornerRadius: 14))
                                }
                                Text(album.name).font(.headline)
                                Text("\(album.photos.count) материалов")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
            .padding(.top)
        }
    }
}

struct AlbumDetailView: View {
    let album: DemoAlbum
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            PhotoGrid(photos: album.photos, columns: columns)
        }
        .navigationTitle(album.name)
    }
}
