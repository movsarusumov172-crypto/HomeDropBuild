import SwiftUI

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
