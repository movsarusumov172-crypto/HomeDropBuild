import CoreGraphics
import XCTest
@testable import HomeDrop

final class GalleryGridTests: XCTestCase {
    func testPinchChangesGridScaleWithinBounds() {
        XCTAssertEqual(GalleryGrid.adjustedColumns(3, magnification: 1.5), 2)
        XCTAssertEqual(GalleryGrid.adjustedColumns(2, magnification: 1.5), 2)
        XCTAssertEqual(GalleryGrid.adjustedColumns(3, magnification: 0.6), 4)
        XCTAssertEqual(GalleryGrid.adjustedColumns(6, magnification: 0.6), 6)
        XCTAssertEqual(GalleryGrid.adjustedColumns(3, magnification: 1), 3)
    }
}
