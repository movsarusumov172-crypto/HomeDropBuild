import SwiftUI

struct FilesView: View {
    let space: StorageSpace

    var body: some View {
        ContentUnavailableView {
            Label("Файлы недоступны", systemImage: "folder")
        } description: {
            Text(space == .nas
                ? "Подключение к NAS пока не настроено."
                : "Доступ к файлам телефона пока не подключён.")
        }
    }
}
