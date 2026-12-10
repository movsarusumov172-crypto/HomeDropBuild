import XCTest
@testable import HomeDrop

final class DemoLibraryTests: XCTestCase {
    func testAlbumsContainEveryPhotoExactlyOnce() {
        for space in StorageSpace.allCases {
            let photos = DemoLibrary.photos(in: space)
            let albumPhotos = DemoLibrary.albums(in: space).flatMap(\.photos)
            XCTAssertEqual(Set(photos), Set(albumPhotos))
            XCTAssertEqual(photos.count, albumPhotos.count)
        }
    }

    func testSpacesHaveDifferentAlbumCollections() {
        let nas = Set(DemoLibrary.albums(in: .nas).map(\.name))
        let phone = Set(DemoLibrary.albums(in: .phone).map(\.name))
        XCTAssertNotEqual(nas, phone)
    }
}
