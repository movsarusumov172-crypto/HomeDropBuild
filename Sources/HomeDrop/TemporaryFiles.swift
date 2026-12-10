import Foundation

func removeTemporaryDirectory(_ directory: URL) {
    do {
        try FileManager.default.removeItem(at: directory)
    } catch {
        NSLog("Не удалось удалить временную папку: %@", error.localizedDescription)
    }
}
