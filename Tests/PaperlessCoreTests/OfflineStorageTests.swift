import Foundation
import XCTest
@testable import PaperlessCore

final class OfflineStorageTests: XCTestCase {
    private var root = URL(fileURLWithPath: NSTemporaryDirectory())
    private var utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("paperless-offline-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func makeDoc(
        id: Int,
        title: String = "Dokument",
        added: String? = nil,
        created: String? = nil,
        modified: String? = nil,
        checksum: String? = nil,
        versionChecksum: String? = nil
    ) -> PaperlessDocument {
        let versions = versionChecksum.map { [DocumentVersionInfo(id: id, checksum: $0)] }
        return PaperlessDocument(
            id: id,
            title: title,
            checksum: checksum,
            created: created,
            modified: modified,
            added: added,
            versions: versions
        )
    }

    // MARK: - Retention Windows & Preferences

    func testRetentionCutoffDatesAndQueryValues() {
        let now = date(2026, 12, 29, hour: 18)

        XCTAssertEqual(OfflineRetention.days7.addedFromQueryValue(from: now, calendar: utcCalendar), "2026-12-22")
        XCTAssertEqual(OfflineRetention.days30.addedFromQueryValue(from: now, calendar: utcCalendar), "2026-11-29")
        XCTAssertEqual(OfflineRetention.days90.addedFromQueryValue(from: now, calendar: utcCalendar), "2026-09-30")
        XCTAssertNil(OfflineRetention.forever.addedFromQueryValue(from: now, calendar: utcCalendar))
        XCTAssertNil(OfflineRetention.forever.cutoffDate(from: now, calendar: utcCalendar))
    }

    func testPreferencesPersistOfflineRetention() {
        let suiteName = "de.cvl.paperless-mac.offline-pref-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.offlineRetention, .days30)

        for mode in OfflineRetention.allCases {
            prefs.offlineRetention = mode
            XCTAssertEqual(prefs.offlineRetention, mode)
        }

        defaults.set("invalid-value", forKey: "paperless.offlineRetention")
        XCTAssertEqual(prefs.offlineRetention, .days30)
    }

    // MARK: - Retention Matching

    func testWithinRetentionUsesAddedAndFallsBackToCreated() {
        let now = date(2026, 12, 29)
        let recentAdded = makeDoc(id: 1, added: "2026-12-25T10:15:30.123456Z", created: "2024-01-01")
        let oldAdded = makeDoc(id: 2, added: "2026-11-01T08:00:00Z", created: "2026-11-01")
        let createdOnlyRecent = makeDoc(id: 3, added: nil, created: "2026-12-23")

        XCTAssertTrue(OfflinePolicy.isWithinRetention(recentAdded, retention: .days7, now: now, calendar: utcCalendar))
        XCTAssertFalse(OfflinePolicy.isWithinRetention(oldAdded, retention: .days30, now: now, calendar: utcCalendar))
        XCTAssertTrue(OfflinePolicy.isWithinRetention(oldAdded, retention: .days90, now: now, calendar: utcCalendar))
        XCTAssertTrue(OfflinePolicy.isWithinRetention(oldAdded, retention: .forever, now: now, calendar: utcCalendar))
        XCTAssertTrue(OfflinePolicy.isWithinRetention(createdOnlyRecent, retention: .days7, now: now, calendar: utcCalendar))
    }

    // MARK: - Sync Planning & Pruning

    func testPlanSyncPrioritizesPinnedAndNeverPrunesPinned() {
        let now = date(2026, 12, 29)
        let pinnedOld = makeDoc(id: 10, title: "Vertrag", added: "2024-05-01T10:00:00Z", checksum: "c10")
        let recentNew = makeDoc(id: 20, title: "Neu", added: "2026-12-28T10:00:00Z", checksum: "c20")
        let recentOlder = makeDoc(id: 21, title: "Vor 3 Tagen", added: "2026-12-26T10:00:00Z", checksum: "c21")
        let expiredUnpinned = makeDoc(id: 30, title: "Alt", added: "2026-10-01T10:00:00Z", checksum: "c30")

        let index = OfflineIndex(
            pinnedIDs: [10],
            entries: [
                30: OfflineEntry(
                    document: expiredUnpinned,
                    relativePath: "30/Alt.pdf",
                    contentKey: OfflinePolicy.contentKey(for: expiredUnpinned),
                    contentTag: "\"t30\"",
                    fileSize: 1024,
                    savedAt: now
                )
            ]
        )

        let plan = OfflinePolicy.planSync(
            index: index,
            remoteWindow: [recentOlder, recentNew],
            remotePinned: [pinnedOld],
            retention: .days7,
            fileExists: { _ in true },
            now: now,
            calendar: utcCalendar
        )

        XCTAssertEqual(plan.toSync.map { $0.id }, [10, 20, 21])
        XCTAssertEqual(plan.toPrune, [30])
    }

    func testPlanSyncDetectsMissingFilesAndChangedContentKeys() {
        let now = date(2026, 12, 29)
        let unchanged = makeDoc(id: 1, title: "Unverändert", added: "2026-12-28T10:00:00Z", checksum: "a1")
        let missingFile = makeDoc(id: 2, title: "Gelöschte Datei", added: "2026-12-27T10:00:00Z", checksum: "a2")
        let changed = makeDoc(id: 3, title: "Neue Version", added: "2026-12-26T10:00:00Z", checksum: "a3-new")
        let changedOld = makeDoc(id: 3, title: "Alte Version", added: "2026-12-26T10:00:00Z", checksum: "a3-old")

        let index = OfflineIndex(
            pinnedIDs: [],
            entries: [
                1: OfflineEntry(
                    document: unchanged,
                    relativePath: "1/Unveraendert.pdf",
                    contentKey: OfflinePolicy.contentKey(for: unchanged),
                    contentTag: "\"e1\"",
                    fileSize: 100,
                    savedAt: now
                ),
                2: OfflineEntry(
                    document: missingFile,
                    relativePath: "2/Fehlt.pdf",
                    contentKey: OfflinePolicy.contentKey(for: missingFile),
                    contentTag: "\"e2\"",
                    fileSize: 100,
                    savedAt: now
                ),
                3: OfflineEntry(
                    document: changedOld,
                    relativePath: "3/Alt.pdf",
                    contentKey: OfflinePolicy.contentKey(for: changedOld),
                    contentTag: "\"e3\"",
                    fileSize: 100,
                    savedAt: now
                )
            ]
        )

        let plan = OfflinePolicy.planSync(
            index: index,
            remoteWindow: [unchanged, missingFile, changed],
            retention: .days30,
            fileExists: { $0.document.id != 2 },
            now: now,
            calendar: utcCalendar
        )

        XCTAssertEqual(plan.toSync.map { $0.id }, [2, 3])
        XCTAssertTrue(plan.toPrune.isEmpty)
    }

    func testOfflinePruneRespectsPinnedWhenShorteningRetention() {
        let now = date(2026, 12, 29)
        let recent = makeDoc(id: 1, added: "2026-12-27T09:00:00Z")
        let oldPinned = makeDoc(id: 2, added: "2026-11-10T09:00:00Z")
        let oldUnpinned = makeDoc(id: 3, added: "2026-11-10T09:00:00Z")

        let index = OfflineIndex(
            pinnedIDs: [2],
            entries: [
                1: OfflineEntry(document: recent, relativePath: "1/a.pdf", contentKey: "k1", contentTag: nil, fileSize: 10, savedAt: now),
                2: OfflineEntry(document: oldPinned, relativePath: "2/b.pdf", contentKey: "k2", contentTag: nil, fileSize: 20, savedAt: now),
                3: OfflineEntry(document: oldUnpinned, relativePath: "3/c.pdf", contentKey: "k3", contentTag: nil, fileSize: 30, savedAt: now)
            ]
        )

        XCTAssertEqual(OfflinePolicy.idsToPruneOffline(index: index, retention: .days7, now: now, calendar: utcCalendar), [3])
        XCTAssertEqual(OfflinePolicy.idsToPruneOffline(index: index, retention: .forever, now: now, calendar: utcCalendar), [])
    }

    // MARK: - Persistent Store on Disk

    func testStoreSavesFilesIndexAndRenamesOnMetadataUpdate() throws {
        let store = OfflineStore(directory: root)
        let account = "acct-1"
        let temp = root.appendingPathComponent("download.pdf")
        try Data("PDF-BYTES-12345".utf8).write(to: temp)

        let doc = makeDoc(id: 42, title: "Steuerbescheid", added: "2026-12-28T10:00:00Z", created: "2026-12-28", checksum: "abc")
        let entry = try store.storeFile(from: temp, for: doc, contentTag: "\"etag-1\"", in: account)

        XCTAssertTrue(store.fileExists(for: entry, in: account))
        XCTAssertEqual(entry.fileSize, 15)
        XCTAssertEqual(entry.contentTag, "\"etag-1\"")

        var index = OfflineIndex(pinnedIDs: [42], entries: [42: entry])
        try store.saveIndex(index, for: account)
        let reloaded = store.loadIndex(for: account)
        XCTAssertEqual(reloaded.pinnedIDs, [42])
        XCTAssertEqual(reloaded.entries[42]?.fileSize, 15)

        // Rename title and update metadata: file moves cleanly and keeps its contentTag.
        let renamedDoc = makeDoc(id: 42, title: "Steuerbescheid 2026", added: "2026-12-28T10:00:00Z", created: "2026-12-28", checksum: "abc")
        let updated = store.updateMetadata(for: renamedDoc, existing: entry, in: account)
        XCTAssertTrue(store.fileExists(for: updated, in: account))
        XCTAssertEqual(updated.contentTag, "\"etag-1\"")
        XCTAssertNotEqual(updated.relativePath, entry.relativePath)
        XCTAssertFalse(store.fileExists(for: entry, in: account))

        index.entries[42] = updated
        try store.saveIndex(index, for: account)
        XCTAssertGreaterThan(store.diskUsage(for: account), 15)

        store.removeFile(documentID: 42, in: account)
        XCTAssertFalse(store.fileExists(for: updated, in: account))

        store.removeAccount(account)
        XCTAssertEqual(store.loadIndex(for: account), OfflineIndex())
    }

    // MARK: - Pin Icon Outline Validation

    func testPinIconOutlineIsValid() {
        let outline = IconOutline("M5 2.5 H11 M6 2.5 L5.25 7.5 L3.25 9.5 H12.75 L10.75 7.5 L10 2.5 M8 9.5 V14.5")
        XCTAssertNotNil(outline)
    }
}
