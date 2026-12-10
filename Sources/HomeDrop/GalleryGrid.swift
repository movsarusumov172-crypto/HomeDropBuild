import SwiftUI

enum GalleryGrouping: String, CaseIterable {
    case all, days, months, years

    var title: String {
        switch self {
        case .all: "Все"
        case .days: "Дни"
        case .months: "Месяцы"
        case .years: "Годы"
        }
    }
}

struct GallerySection<Item>: Identifiable {
    let id: String
    let title: String
    var items: [Item]
}

func gallerySections<Item>(
    _ items: [Item], grouping: GalleryGrouping, calendar: Calendar = .current,
    date: (Item) -> Date?
) -> [GallerySection<Item>] {
    guard grouping != .all else {
        return [GallerySection(id: "all", title: "Все материалы", items: items)]
    }
    var sections: [GallerySection<Item>] = []
    var indexes: [String: Int] = [:]
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    switch grouping {
    case .days: formatter.setLocalizedDateFormatFromTemplate("d MMMM yyyy")
    case .months: formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
    case .years: formatter.setLocalizedDateFormatFromTemplate("yyyy")
    case .all: break
    }
    for item in items {
        let value = date(item)
        let components = value.map { calendar.dateComponents([.year, .month, .day], from: $0) }
        let year = components?.year ?? 0
        let month = grouping == .years ? 0 : components?.month ?? 0
        let day = grouping == .days ? components?.day ?? 0 : 0
        let key = value == nil ? "undated" : "\(year)-\(month)-\(day)"
        if let index = indexes[key] {
            sections[index].items.append(item)
        } else {
            indexes[key] = sections.count
            sections.append(GallerySection(
                id: key,
                title: value.map { formatter.string(from: $0) } ?? "Без даты",
                items: [item]
            ))
        }
    }
    return sections
}

enum GalleryGrid {
    static let minimumColumns = 2
    static let maximumColumns = 6
    static let defaultColumns = 3
    private static let zoomInThreshold: CGFloat = 1.2
    private static let zoomOutThreshold: CGFloat = 0.8

    static func adjustedColumns(_ count: Int, magnification: CGFloat) -> Int {
        let current = min(max(count, minimumColumns), maximumColumns)
        guard magnification.isFinite else { return current }
        if magnification > zoomInThreshold { return max(minimumColumns, current - 1) }
        if magnification < zoomOutThreshold { return min(maximumColumns, current + 1) }
        return current
    }

    static func items(_ count: Int) -> [GridItem] {
        let validCount = min(max(count, minimumColumns), maximumColumns)
        return Array(repeating: GridItem(.flexible(), spacing: 2), count: validCount)
    }
}

struct GridMagnification: ViewModifier {
    @Binding var columns: Int

    func body(content: Content) -> some View {
        content.simultaneousGesture(MagnificationGesture().onEnded { value in
            columns = GalleryGrid.adjustedColumns(columns, magnification: value)
        })
    }
}

struct GridScaleMenu: View {
    @Binding var columns: Int

    var body: some View {
        Menu("Масштаб сетки", systemImage: "square.grid.3x3") {
            Button("Крупнее", systemImage: "plus.magnifyingglass") {
                columns = GalleryGrid.adjustedColumns(columns, magnification: 2)
            }
            Button("Мельче", systemImage: "minus.magnifyingglass") {
                columns = GalleryGrid.adjustedColumns(columns, magnification: 0.5)
            }
        }
    }
}

struct GalleryGroupingMenu: View {
    @Binding var grouping: String

    var body: some View {
        Menu("Группировка", systemImage: "calendar") {
            Picker("Группировка", selection: $grouping) {
                ForEach(GalleryGrouping.allCases, id: \.rawValue) { item in
                    Text(item.title).tag(item.rawValue)
                }
            }
        }
    }
}

struct GallerySectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 6)
            .background(Color(uiColor: .systemBackground))
    }
}
