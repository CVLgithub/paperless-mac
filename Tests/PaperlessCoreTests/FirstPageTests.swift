import CoreGraphics
import XCTest
@testable import PaperlessCore

final class FirstPageTests: XCTestCase {
    private func frame(_ picture: CGSize, isOnly: Bool = false, in area: CGRect) -> CGRect {
        FirstPage.frame(picture: picture, isOnly: isOnly, in: area, margins: (side: 28, top: 20))
    }

    func testPageIsAsWideAsFitsWithItsMargins() {
        // 595 + 2 × 28 points in twice as many.
        let page = frame(CGSize(width: 255, height: 360), in: CGRect(x: 82, y: 10, width: 1302, height: 700))
        XCTAssertEqual(page.minX, 82 + 56, accuracy: 0.01)
        XCTAssertEqual(page.minY, 10 + 40, accuracy: 0.01)
        XCTAssertEqual(page.width, 1190, accuracy: 0.01)
        XCTAssertEqual(page.width / page.height, 255.0 / 360, accuracy: 0.001)
    }

    func testOnlyPageStandsInTheMiddleIfThereIsRoom() {
        let area = CGRect(x: 0, y: 0, width: 898, height: 1000)
        let wide = CGSize(width: 360, height: 255)
        XCTAssertEqual(frame(wide, isOnly: true, in: area).midY, 500, accuracy: 0.01)
        XCTAssertEqual(frame(wide, isOnly: false, in: area).minY, 20, accuracy: 0.01)
        // A page that is higher than the view begins at the top.
        XCTAssertEqual(frame(CGSize(width: 255, height: 360), isOnly: true, in: area).minY, 20 * 898 / 651, accuracy: 0.01)
    }

    func testNothingToShowHasNoPlace() {
        XCTAssertEqual(frame(.zero, in: CGRect(x: 0, y: 0, width: 100, height: 100)), .zero)
        XCTAssertEqual(frame(CGSize(width: 1, height: 1), in: .zero), .zero)
    }

    func testOnlyPagesGetAPlaceholder() {
        XCTAssertTrue(PaperlessDocument(id: 1, mimeType: "application/pdf").isShownAsPages)
        XCTAssertTrue(PaperlessDocument(id: 1, mimeType: "image/png").isShownAsPages)
        XCTAssertTrue(PaperlessDocument(id: 1, mimeType: "text/plain", archivedFileName: "Notiz.pdf").isShownAsPages)
        XCTAssertFalse(PaperlessDocument(id: 1, mimeType: "text/plain").isShownAsPages)
        XCTAssertFalse(PaperlessDocument(id: 1, mimeType: nil).isShownAsPages)
    }
}
