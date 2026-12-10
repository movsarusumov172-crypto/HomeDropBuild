import Foundation

func removeTemporaryDirectory(_ directory: URL) {
    do {
        try FileManager.default.removeItem(at: directory)
    } catch {
        NSLog("Не удалось удалить временную папку: %@", error.localizedDescription)
    }
}

func removeTemporaryFile(_ file: URL) {
    guard FileManager.default.fileExists(atPath: file.path) else { return }
    do { try FileManager.default.removeItem(at: file) }
    catch { NSLog("Не удалось удалить временный файл: %@", error.localizedDescription) }
}
