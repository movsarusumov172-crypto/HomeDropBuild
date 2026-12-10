import Foundation

enum StorageSpace: String, CaseIterable, Identifiable {
    case nas = "NAS"
    case phone = "Телефон"

    var id: String { rawValue }
}

struct DemoPhoto: Identifiable, Hashable {
    let id: Int
    let title: String
    let album: String
    let symbol: String
    let colorIndex: Int
}

struct DemoAlbum: Identifiable {
    let name: String
    let photos: [DemoPhoto]
    var id: String { name }
}

enum DemoLibrary {
    static func photos(in space: StorageSpace) -> [DemoPhoto] {
        let names = space == .nas
            ? ["Поездки", "Семья", "Природа"]
            : ["Прогулки", "Семья", "Моменты"]
        let symbols = ["mountain.2.fill", "sun.horizon.fill", "leaf.fill", "water.waves"]
        return (0..<18).map { index in
            DemoPhoto(
                id: index,
                title: "Пример \(index + 1)",
                album: names[index % names.count],
                symbol: symbols[index % symbols.count],
                colorIndex: (index + (space == .nas ? 0 : 2)) % 6
            )
        }
    }

    static func albums(in space: StorageSpace) -> [DemoAlbum] {
        let items = photos(in: space)
        let names = Array(Set(items.map(\.album))).sorted()
        return names.map { name in
            DemoAlbum(name: name, photos: items.filter { $0.album == name })
        }
    }
}
