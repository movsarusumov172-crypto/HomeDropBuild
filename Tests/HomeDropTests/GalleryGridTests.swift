import CoreGraphics
import XCTest
@testable import HomeDrop

final class GalleryGridTests: XCTestCase {
    func testPagerOnlyKeepsCurrentAndAdjacentItems() {
        XCTAssertEqual(GalleryPager.visibleIndices(count: 17_000, current: 0), [0, 1])
        XCTAssertEqual(GalleryPager.visibleIndices(count: 17_000, current: 8_000),
                       [7_999, 8_000, 8_001])
        XCTAssertEqual(GalleryPager.visibleIndices(count: 17_000, current: 16_999),
                       [16_998, 16_999])
        XCTAssertEqual(GalleryPager.visibleIndices(count: 0, current: 0), [])
    }
    func testRangeSelectionKeepsPreviousSelectionAndCanBeReversed() {
        let items = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(
            GallerySelection.applyingRange(
                items: items, start: "d", end: "b", original: ["e"], selecting: true
            ), ["b", "c", "d", "e"]
        )
        XCTAssertEqual(
            GallerySelection.applyingRange(
                items: items, start: "b", end: "c", original: ["a", "b", "c"], selecting: false
            ), ["a"]
        )
        XCTAssertEqual(
            GallerySelection.applyingRange(
                items: items, start: "missing", end: "c", original: ["a"], selecting: true
            ), ["a"]
        )
    }
    func testPinchChangesGridScaleWithinBounds() {
        XCTAssertEqual(GalleryGrid.adjustedColumns(3, magnification: 1.5), 2)
        XCTAssertEqual(GalleryGrid.adjustedColumns(2, magnification: 1.5), 2)
        XCTAssertEqual(GalleryGrid.adjustedColumns(3, magnification: 0.6), 4)
        XCTAssertEqual(GalleryGrid.adjustedColumns(6, magnification: 0.6), 6)
        XCTAssertEqual(GalleryGrid.adjustedColumns(3, magnification: 1), 3)
    }

    func testGroupsDatesWithoutLosingUndatedItems() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let january = try XCTUnwrap(calendar.date(
            from: DateComponents(year: 2026, month: 1, day: 4)
        ))
        let february = try XCTUnwrap(calendar.date(
            from: DateComponents(year: 2026, month: 2, day: 4)
        ))
        let dates: [Date?] = [january, february, nil]
        let months = gallerySections(dates, grouping: .months, calendar: calendar) { $0 }
        let years = gallerySections(dates, grouping: .years, calendar: calendar) { $0 }
        XCTAssertEqual(months.count, 3)
        XCTAssertEqual(years.count, 2)
        XCTAssertEqual(years.map(\.items.count), [2, 1])
    }
}
