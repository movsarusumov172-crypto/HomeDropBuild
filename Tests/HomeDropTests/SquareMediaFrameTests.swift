import SwiftUI
import XCTest
@testable import HomeDrop

@MainActor
final class SquareMediaFrameTests: XCTestCase {
    func testWideAndTallMediaHaveSquareGridCells() {
        for aspectRatio in [CGFloat(0.25), 1, 4] {
            let view = SquareMediaFrame { _ in
                Color.purple.aspectRatio(aspectRatio, contentMode: .fill)
            }
            let controller = UIHostingController(rootView: view)
            let size = controller.sizeThatFits(in: CGSize(width: 120, height: 1000))
            XCTAssertEqual(size.width, 120, accuracy: 1)
            XCTAssertEqual(size.height, 120, accuracy: 1)
        }
    }
}
