import Foundation
import XCTest
@testable import PaperlessCore

final class ThumbnailFilesTests: XCTestCase {
    private let files = ThumbnailFiles(name: CacheKey.thumbnail(server: "a1", documentId: 12, version: "abc"))
    private var pictureName: String { CacheKey.thumbnail(server: "a1", documentId: 12, version: "abc") }

    func testCardsHaveTwiceThePixelsOnARetinaScreen() {
        XCTAssertEqual(ThumbnailSize.card(scale: 1).pixels, 360)
        XCTAssertEqual(ThumbnailSize.card(scale: 1).filePixels, 360)
        XCTAssertEqual(ThumbnailSize.card(scale: 2).pixels, 720)
        XCTAssertEqual(ThumbnailSize.card(scale: 2).filePixels, 720)
        // Whatever comes next: the server has no larger pictures.
        XCTAssertEqual(ThumbnailSize.card(scale: 3), .card(scale: 2))
    }

    func testRowsUseTheFilesOfTheCards() {
        for scale in [1, 2] as [CGFloat] {
            let row = ThumbnailSize.row(scale: scale), card = ThumbnailSize.card(scale: scale)
            XCTAssertEqual(row.pixels, 96)
            XCTAssertEqual(files.jpeg(for: row), files.jpeg(for: card))
            XCTAssertTrue(files.candidates(for: row).contains(files.jpeg(for: card)))
        }
    }

    func testOnlySharpEnoughFilesAreShown() {
        XCTAssertEqual(files.candidates(for: .card(scale: 1)), ["\(pictureName).360.jpg", "\(pictureName).720.jpg", "\(pictureName).bin"])
        XCTAssertEqual(files.candidates(for: .card(scale: 2)), ["\(pictureName).720.jpg", "\(pictureName).bin"])
        XCTAssertEqual(files.smaller(than: .card(scale: 2)), ["\(pictureName).360.jpg"])
        XCTAssertEqual(files.smaller(than: .card(scale: 1)), [])
    }

    func testOneFilePerPictureStays() {
        XCTAssertEqual(files.replaced(by: files.jpeg(for: .card(scale: 1))), ["\(pictureName).720.jpg", files.original])
        XCTAssertEqual(files.replaced(by: files.jpeg(for: .card(scale: 2))), ["\(pictureName).360.jpg", files.original])
        XCTAssertEqual(files.replaced(by: files.original), ["\(pictureName).360.jpg", "\(pictureName).720.jpg"])
    }

    /// Otherwise a picture that is out of date would come back.
    func testEveryFileIsFoundByItsDocument() {
        for file in files.candidates(for: .row(scale: 1)) {
            XCTAssertEqual(CacheKey.documentID(ofThumbnail: file, server: "a1"), 12)
            XCTAssertNil(CacheKey.documentID(ofThumbnail: file, server: "b2"))
        }
    }
}
