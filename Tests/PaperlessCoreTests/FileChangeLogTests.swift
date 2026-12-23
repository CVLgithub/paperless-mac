import XCTest
@testable import PaperlessCore

final class FileChangeLogTests: XCTestCase {
    func testOnlyChangesAfterTheMarkCount() {
        var log = FileChangeLog()
        log.changed(1)
        let mark = log.mark(of: [1, 2])
        XCTAssertFalse(log.hasNewerFile(1, since: mark))
        log.changed(2)
        XCTAssertFalse(log.hasNewerFile(1, since: mark))
        XCTAssertTrue(log.hasNewerFile(2, since: mark))
    }

    /// The server may be through with the split parts before it has read the new version.
    func testFileOnItsWayCountsUntilItsLastUploadEnds() {
        var log = FileChangeLog()
        log.began(1)
        log.began(1)
        let mark = log.mark(of: [1])
        log.ended(1)
        XCTAssertTrue(log.hasNewerFile(1, since: mark))
        log.ended(1)
        XCTAssertFalse(log.hasNewerFile(1, since: mark), "Beide Uploads sind gescheitert.")
        log.ended(1)
        log.began(1)
        XCTAssertTrue(log.hasNewerFile(1, since: mark))
    }

    func testProcessedVersionStaysNewer() {
        var log = FileChangeLog()
        log.began(1)
        let mark = log.mark(of: [1])
        log.changed(1)
        log.ended(1)
        XCTAssertTrue(log.hasNewerFile(1, since: mark))
        XCTAssertFalse(log.hasNewerFile(1, since: log.mark(of: [1])))
    }
}
