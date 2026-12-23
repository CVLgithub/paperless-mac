import XCTest
@testable import PaperlessCore

final class WebPDecoderTests: XCTestCase {
    /// Synthetic 500 × 707 page: left half red, right half white (lossy).
    private let lossy = Data(base64Encoded: "UklGRsIDAABXRUJQVlA4ILYDAABQWACdASr0AcMCPrVaqVAnJSOioQgA4BaJaW7hd1sh7FeN4AMmKe41Eq8nZTGGyGsPOae41EviKZr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GolXmtr6dOm+/pQZVfT3GoegAP7/m1f/8RIJkk3//5xL/JH9Au2tUwtLS0tLS0tLS0tLS0ixChw8za0f+5lRncs//7/gyHVOf9Yy6I2+OjXLWlpaWlpaWlpaWlpaLf9js2a4r4frUwITM2CqoxWBHvgojJB0jIIhRWLVqJxqDj7WrUTjUHH2tWonGoOPtatRONQcfa1aicag4+1q1E41Bx9rVqJxqDj7WrUTjUHH2tWonGoOPtatRONQcfa1aicag4+1q1E41Bx9rVqJxqDj7WrUTjUHH2tWonGoOPtatRONQcfa1aicag4+1q1E41Bx9rVqJxqDj7WrUAAAAA==")!
    /// Synthetic 40 × 20 image, half transparent blue (lossless).
    private let transparent = Data(base64Encoded: "UklGRhwAAABXRUJQVlA4TA8AAAAvJ8AEEAcQ0f8CBiKi/wEA")!

    private func pixel(_ bitmap: DecodedBitmap, x: Int, y: Int) -> [UInt8] {
        let start = (y * bitmap.width + x) * 4
        return [UInt8](bitmap.rgba[start..<start + 4])
    }

    func testDecodesAndShrinksLossyThumbnail() throws {
        let bitmap = try XCTUnwrap(WebPDecoder.decode(lossy, maxPixelSize: 360))
        XCTAssertEqual(bitmap.width, 255)
        XCTAssertEqual(bitmap.height, 360)
        XCTAssertEqual(bitmap.rgba.count, 255 * 360 * 4)

        let left = pixel(bitmap, x: 60, y: 180)
        XCTAssertGreaterThan(left[0], 200)
        XCTAssertLessThan(left[1], 60)
        XCTAssertEqual(left[3], 255)
        XCTAssertGreaterThan(pixel(bitmap, x: 200, y: 180)[1], 240)
        XCTAssertTrue(bitmap.isOpaque)
    }

    func testNeverEnlargesAndPremultipliesAlpha() throws {
        let bitmap = try XCTUnwrap(WebPDecoder.decode(transparent, maxPixelSize: 360))
        XCTAssertEqual(bitmap.width, 40)
        XCTAssertEqual(bitmap.height, 20)
        XCTAssertEqual(pixel(bitmap, x: 10, y: 10), [0, 0, 128, 128])
        XCTAssertFalse(bitmap.isOpaque)
    }

    func testRejectsTruncatedAndForeignData() {
        XCTAssertNil(WebPDecoder.decode(lossy.prefix(lossy.count / 2), maxPixelSize: 360))
        XCTAssertNil(WebPDecoder.decode(Data("<html>Login</html>".utf8), maxPixelSize: 360))
        XCTAssertNil(WebPDecoder.decode(Data(), maxPixelSize: 360))
    }
}
