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

enum GalleryPager {
    static func visibleIndices(count: Int, current: Int) -> [Int] {
        guard count > 0, current >= 0, current < count else { return [] }
        return Array(max(0, current - 1)...min(count - 1, current + 1))
    }
}

enum GallerySelection {
    static func applyingRange(
        items: [String], start: String, end: String, original: Set<String>, selecting: Bool
    ) -> Set<String> {
        guard let first = items.firstIndex(of: start), let last = items.firstIndex(of: end) else {
            return original
        }
        let range = Set(items[min(first, last)...max(first, last)])
        return selecting ? original.union(range) : original.subtracting(range)
    }
}

struct GalleryTileFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

struct GalleryDragSelection: ViewModifier {
    let enabled: Bool
    let items: [String]
    @Binding var selected: Set<String>
    @State private var frames: [String: CGRect] = [:]
    @State private var start: String?
    @State private var original: Set<String> = []
    @State private var adding = true
    @State private var point: CGPoint?
    @State private var ignoringDrag = false

    init(enabled: Bool, items: [String], selected: Binding<Set<String>>) {
        self.enabled = enabled
        self.items = items
        self._selected = selected
    }

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(GalleryTileFrames.self) { values in
                frames = values
                updateSelection()
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { value in
                        guard enabled, !ignoringDrag else { return }
                        if start == nil {
                            guard abs(value.translation.width) > abs(value.translation.height),
                                  let id = item(at: value.startLocation) else {
                                ignoringDrag = true
                                return
                            }
                            start = id
                            original = selected
                            adding = !selected.contains(id)
                        }
                        point = value.location
                        updateSelection()
                    }
                    .onEnded { _ in
                        start = nil
                        point = nil
                        ignoringDrag = false
                    }
            )
    }

    private func item(at point: CGPoint) -> String? {
        frames.first { $0.value.contains(point) }?.key
    }

    private func updateSelection() {
        guard enabled, let start, let point, let end = item(at: point) else { return }
        selected = GallerySelection.applyingRange(
            items: items, start: start, end: end, original: original, selecting: adding
        )
    }
}

extension View {
    func gallerySelectionFrame(id: String, enabled: Bool) -> some View {
        background {
            if enabled {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: GalleryTileFrames.self, value: [id: geometry.frame(in: .global)]
                    )
                }
            }
        }
    }
}

struct GridMagnification: ViewModifier {
    @Binding var columns: Int
    var enabled = true

    func body(content: Content) -> some View {
        content.simultaneousGesture(MagnificationGesture().onEnded { value in
            guard enabled else { return }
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
