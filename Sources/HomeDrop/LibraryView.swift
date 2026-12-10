import Photos
import SwiftUI

struct DemoNotice: View {
    var body: some View {
        Label("Демонстрационные данные", systemImage: "sparkles")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
    }
}

struct PhotoTile: View {
    let photo: DemoPhoto
    private let colors: [Color] = [.indigo, .orange, .teal, .purple, .blue, .brown]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [colors[photo.colorIndex].opacity(0.55), colors[photo.colorIndex]],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: photo.symbol)
                .font(.largeTitle)
                .foregroundStyle(.white.opacity(0.75))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel(photo.title)
    }
}

struct DemoLibraryView: View {
    let space: StorageSpace
    @State private var search = ""
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    private var photos: [DemoPhoto] {
        DemoLibrary.photos(in: space).filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
                || $0.album.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DemoNotice()
                Text("Все материалы")
                    .font(.title2.bold())
                    .padding(.horizontal)
                PhotoGrid(photos: photos, columns: columns)
            }
            .padding(.top)
        }
        .searchable(text: $search, prompt: "Поиск в медиатеке")
        .overlay {
            if photos.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
    }
}

struct PhotoGrid: View {
    let photos: [DemoPhoto]
    let columns: [GridItem]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(photos) { photo in
                NavigationLink {
                    PhotoDetailView(photo: photo)
                } label: {
                    PhotoTile(photo: photo)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct PhotoDetailView: View {
    let photo: DemoPhoto

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            PhotoTile(photo: photo)
            Spacer()
            Text("Иллюстрация для демонстрации интерфейса")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .navigationTitle(photo.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
