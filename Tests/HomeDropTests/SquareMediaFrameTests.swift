import SwiftUI
import XCTest
@testable import HomeDrop

@MainActor
final class SquareMediaFrameTests: XCTestCase {
    func testPhonePreviewsRejectLateCallbacksAfterClearing() {
        let previews = PhonePreviews()
        let generation = previews.generation
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        previews.store(image, key: "photo", generation: generation)
        XCTAssertNotNil(previews.image(for: "photo"))
        previews.clear()
        previews.store(image, key: "photo", generation: generation)
        XCTAssertNil(previews.image(for: "photo"))
    }

    func testSameFilenameWithUpdatedMetadataGetsNewPreview() {
        let original = CloudFile(name: "a.jpg", size: 3, modifiedAtMs: 1, url: "/media/photo/a.jpg")
        let edited = CloudFile(name: "a.jpg", size: 3, modifiedAtMs: 2, url: original.url)
        let first = CloudMedia(file: original, isVideo: false)
        let second = CloudMedia(file: edited, isVideo: false)
        XCTAssertEqual(first.id, second.id)
        XCTAssertNotEqual(first.previewID, second.previewID)
    }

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
