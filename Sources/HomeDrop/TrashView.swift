import SwiftUI

struct TrashView: View {
    @Environment(CloudConnection.self) private var connection
    @State private var files: [TrashedFile] = []
    @State private var error: String?
    @State private var working: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if files.isEmpty {
                ContentUnavailableView("Нет удалённых файлов", systemImage: "trash")
            }
            ForEach(files) { file in
                HStack {
                    VStack(alignment: .leading) {
                        Text(file.name)
                        Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Восстановить") { Task { await restore(file) } }
                        .disabled(working != nil)
                }
            }
        }
        .navigationTitle("Недавно удалённые")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do { files = try await connection.trash(); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func restore(_ file: TrashedFile) async {
        working = file.id
        defer { working = nil }
        do {
            try await connection.restoreTrash(file)
            await load()
        } catch { self.error = error.localizedDescription }
    }
}
