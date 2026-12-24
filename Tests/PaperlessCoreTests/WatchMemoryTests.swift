import XCTest
@testable import PaperlessCore

private struct NotUploaded: Error {
    let file: String
}

final class WatchMemoryTests: XCTestCase {
    private let folder = "/Beispiel/Scans"
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func file(_ name: String, size: Int = 10, modified: Int = 1000, number: UInt64) -> WatchedFile {
        WatchedFile(name: name, size: size, modified: modified, number: number)
    }

    private func listing(_ files: [WatchedFile], away: [String] = []) -> FolderListing {
        FolderListing(names: files.map { $0.name } + away, file: { name in
            files.first { $0.name == name } ?? self.file(name, number: 99)
        }, place: { away.contains($0) ? .away : .here })
    }

    private func newNames(_ memory: WatchMemory, _ files: [WatchedFile]) -> [String] {
        memory.newFiles(in: listing(files), folder: folder).map { $0.name }
    }

    private func watching(_ files: [WatchedFile] = [], uploadsExisting: Bool = false, away: [String] = []) -> WatchMemory {
        var memory = WatchMemory()
        memory.switchOn(
            folder: folder, volume: nil, listing: listing(files, away: away), uploadsExisting: uploadsExisting, now: now
        )
        return memory
    }

    private func upload(_ file: WatchedFile, _ checksum: String, in memory: inout WatchMemory) throws -> Int {
        guard case .upload(let record) = memory.begin(file, folder: folder, checksum: checksum, now: now) else {
            throw NotUploaded(file: file.name)
        }
        return record.id
    }

    private func assertKnown(
        _ beginning: WatchMemory.Beginning, _ state: WatchRecord.State, isNews: Bool, line: UInt = #line
    ) {
        guard case .known(let record, let news) = beginning else { return XCTFail("\(beginning)", line: line) }
        XCTAssertEqual(record.state, state, line: line)
        XCTAssertEqual(news, isNews, line: line)
    }

    // MARK: - Switching On

    func testOffAtFirst() {
        let settings = WatchMemory().settings
        XCTAssertFalse(settings.isOn)
        XCTAssertEqual(settings.afterwards, .move)
        XCTAssertNil(settings.folder)
    }

    func testAnotherFolderNeedsAQuestion() {
        var memory = WatchMemory()
        memory.choose(folder: "/Beispiel/Eins", volume: "v")
        XCTAssertEqual(memory.settings.folder, "/Beispiel/Eins")
        XCTAssertFalse(memory.settings.isOn)
        memory = watching()
        memory.choose(folder: "/Beispiel/Zwei", volume: nil)
        XCTAssertEqual(memory.settings.folder, folder)
    }

    func testOnlyNewFiles() {
        let old = file("Alt.pdf", number: 1), new = file("Neu.pdf", number: 2)
        var memory = watching([old])
        XCTAssertTrue(memory.settings.isOn)
        XCTAssertEqual(newNames(memory, [old, new]), ["Neu.pdf"])
        XCTAssertEqual([old, new].map { memory.isNew($0, folder: folder) }, [false, true])
        XCTAssertEqual(memory.waitingFiles(in: listing([old, new]), folder: folder).count, 2, "asked again when switched on again")
        memory.update(with: listing([file("Älter.pdf", number: 1)]), folder: folder)
        XCTAssertEqual(newNames(memory, [file("Älter.pdf", number: 1)]), [], "it only has another name")
        XCTAssertEqual(newNames(memory, [file("Älter.pdf", size: 30, number: 5)]), [], "somebody goes on writing it")
    }

    func testIgnoredWhileItWasRead() {
        let old = file("Alt.pdf", number: 1)
        var memory = watching([old])
        assertKnown(memory.begin(old, folder: folder, checksum: "a", now: now), .ignored, isNews: false)
        XCTAssertEqual(newNames(memory, [old]), [])
        XCTAssertNil(memory.lastRecord)
    }

    func testOldNameForANewFile() {
        var memory = watching([file("Scan.pdf", number: 1)])
        XCTAssertTrue(memory.update(with: listing([]), folder: folder))
        XCTAssertEqual(newNames(memory, [file("Scan.pdf", number: 2)]), ["Scan.pdf"], "the old one was taken away before")
    }

    func testDriveThatLooksEmptyForAMoment() throws {
        let old = file("Alt.pdf", number: 1), done = file("Fertig.pdf", number: 2)
        var memory = watching([old], away: ["Wolke.pdf"])
        let id = try upload(done, "b", in: &memory)
        memory.set(.done(document: 7), for: id, now: now)
        memory.moved(id, .failed)
        let before = memory
        memory.update(with: listing([]), folder: folder)
        XCTAssertNotEqual(memory, before)
        let after = listing([old, done], away: ["Wolke.pdf"])
        memory.update(with: after, folder: folder)
        XCTAssertEqual(memory, before)
        XCTAssertEqual(memory.newFiles(in: after, folder: folder), [])
    }

    func testFilesInTheCloudAreNotNewWhenLoaded() {
        let memory = watching(away: ["Wolke.pdf"])
        XCTAssertEqual(newNames(memory, [file("Wolke.pdf", number: 3)]), [])
    }

    func testExistingFilesAfterAsking() throws {
        let old = file("Alt.pdf", number: 1), done = file("Fertig.pdf", number: 2)
        var memory = watching([old])
        let id = try upload(done, "b", in: &memory)
        memory.set(.done(document: 7), for: id, now: now)
        XCTAssertEqual(memory.waitingFiles(in: listing([old, done]), folder: folder), [old])
        memory.switchOff()
        memory.switchOn(folder: folder, volume: nil, listing: listing([old, done]), uploadsExisting: true, now: now)
        XCTAssertEqual(newNames(memory, [old, done]), ["Alt.pdf"], "never a second time")
    }

    // MARK: - Only Once

    func testFileIsNotUploadedAgainAfterARestart() throws {
        let scan = file("Scan.pdf", number: 1)
        var memory = watching()
        let id = try upload(scan, "a", in: &memory)
        for state in [
            .processing(task: "t"), .done(document: 7), .rejected(reason: "Dublette"), .unconfirmed, WatchRecord.State.sending
        ] {
            memory.set(state, for: id, now: now)
            memory = try JSONDecoder().decode(WatchMemory.self, from: JSONEncoder().encode(memory))
            XCTAssertEqual(memory.record(id)?.state, state)
            XCTAssertEqual(newNames(memory, [scan]), [], "\(state)")
            XCTAssertEqual(newNames(memory, [file("Brief.pdf", number: 1)]), [], "only another name")
        }
        XCTAssertEqual(memory.openRecords.map { $0.id }, [id])
    }

    func testNewDateOnly() throws {
        var memory = watching()
        _ = try upload(file("a.txt", number: 1), "a", in: &memory)
        let touched = file("a.txt", modified: 2000, number: 1)
        XCTAssertEqual(newNames(memory, [touched]), ["a.txt"], "somebody has to look into it")
        assertKnown(memory.begin(touched, folder: folder, checksum: "a", now: now), .sending, isNews: false)
        XCTAssertEqual(newNames(memory, [touched]), [])
        XCTAssertEqual(memory.records.count, 1)
    }

    func testOtherContentsAreANewDocument() throws {
        var memory = watching()
        let first = try upload(file("Scan.pdf", number: 1), "a", in: &memory)
        let second = try upload(file("Scan.pdf", modified: 2000, number: 1), "b", in: &memory)
        XCTAssertNotEqual(first, second)
        memory.set(.done(document: 1), for: first, now: now)
        XCTAssertNil(memory.record(first)?.move, "what is there now is something else")
        memory.set(.done(document: 2), for: second, now: now)
        XCTAssertEqual(memory.record(second)?.move, .pending)
    }

    func testSameContentsStay() throws {
        var memory = watching()
        let id = try upload(file("a.pdf", number: 1), "a", in: &memory)
        memory.set(.done(document: 7), for: id, now: now)
        memory.moved(id, .moved)
        let copy = file("Kopie.pdf", number: 2)
        assertKnown(memory.begin(copy, folder: folder, checksum: "a", now: now), .duplicate, isNews: true)
        XCTAssertEqual(newNames(memory, [copy]), [], "said once")
        XCTAssertEqual(memory.recordsToMove, [])
        assertKnown(memory.begin(file("a.pdf", number: 3), folder: folder, checksum: "a", now: now), .duplicate, isNews: true)
        assertKnown(memory.begin(copy, folder: "/Beispiel/Anders", checksum: "a", now: now), .duplicate, isNews: true)
    }

    func testRejectedContentsAreNotTriedAgain() throws {
        var memory = watching()
        let id = try upload(file("a.pdf", number: 1), "a", in: &memory)
        memory.set(.rejected(reason: "Dublette"), for: id, now: now)
        XCTAssertEqual(memory.recordsToMove, [], "it stays where it is")
        let copy = memory.begin(file("b.pdf", number: 2), folder: folder, checksum: "a", now: now)
        assertKnown(copy, .rejected(reason: "Dublette"), isNews: true)
    }

    func testWhatHasNotArrivedIsNewAgain() throws {
        var memory = watching()
        let first = file("a.pdf", number: 1), copy = file("b.pdf", number: 2)
        let id = try upload(first, "a", in: &memory)
        _ = memory.begin(copy, folder: folder, checksum: "a", now: now)
        XCTAssertEqual(newNames(memory, [first, copy]), [])
        memory.forget(id)
        XCTAssertEqual(newNames(memory, [first, copy]), ["a.pdf", "b.pdf"])
        XCTAssertNil(memory.set(.done(document: 1), for: id, now: now))
    }

    // MARK: - In Paperless Already

    func testServerIsOnlyAskedForUnknownContents() throws {
        let old = file("Alt.pdf", number: 1), scan = file("Scan.pdf", number: 2)
        var memory = watching([old])
        let before = memory
        XCTAssertTrue(memory.isUnknown(scan, folder: folder, checksum: "a"))
        XCTAssertFalse(memory.isUnknown(old, folder: folder, checksum: "b"), "ignored since it was read")
        XCTAssertEqual(memory, before, "nothing is noted before the server has answered")
        _ = try upload(scan, "a", in: &memory)
        XCTAssertFalse(memory.isUnknown(file("Kopie.pdf", number: 3), folder: folder, checksum: "a"))
        XCTAssertTrue(memory.isUnknown(file("Scan.pdf", modified: 2000, number: 2), folder: folder, checksum: "c"))
    }

    func testContentsTheServerHasAreFinishedWithoutSending() throws {
        let scan = file("Scan.pdf", number: 1)
        var memory = watching()
        let beginning = memory.begin(scan, folder: folder, checksum: "a", document: 7, now: now)
        assertKnown(beginning, .done(document: 7), isNews: false)
        XCTAssertEqual(memory.openRecords, [], "nothing is on its way")
        XCTAssertEqual(memory.recordsToMove.map { $0.file }, [scan])
        XCTAssertEqual(memory.lastRecord?.wasThere, true)
        XCTAssertEqual(newNames(memory, [scan]), [])
        memory = try JSONDecoder().decode(WatchMemory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(memory.lastRecord?.wasThere, true)
        let id = try XCTUnwrap(memory.lastRecord?.id)
        memory.moved(id, .moved)
        XCTAssertEqual(memory.recordsToMove, [])
    }

    func testContentsTheServerHasMayStay() {
        let scan = file("Scan.pdf", number: 1)
        var memory = watching()
        memory.setAfterwards(.keep)
        _ = memory.begin(scan, folder: folder, checksum: "a", document: 7, now: now)
        XCTAssertEqual(memory.recordsToMove, [])
        XCTAssertEqual(newNames(memory, [scan]), [])
    }

    func testIgnoredWhileTheServerWasAsked() {
        let old = file("Alt.pdf", number: 1)
        var memory = watching([old])
        assertKnown(memory.begin(old, folder: folder, checksum: "a", document: 7, now: now), .ignored, isNews: false)
        XCTAssertEqual(memory.recordsToMove, [], "the user wanted it to stay")
    }

    func testNotedBeforeItIsSent() throws {
        var memory = watching()
        let id = try upload(file("Scan.pdf", number: 1), "a", in: &memory)
        let record = try XCTUnwrap(memory.record(id))
        XCTAssertEqual(record.state, .sending)
        XCTAssertFalse(record.wasThere)
        memory.set(.done(document: 7), for: id, now: now)
        XCTAssertEqual(memory.record(id)?.wasThere, false, "it came from here")
    }

    // MARK: - Putting Aside

    func testMovedOnlyWhenDone() throws {
        var memory = watching()
        let id = try upload(file("a.pdf", number: 1), "a", in: &memory)
        XCTAssertEqual(memory.recordsToMove, [])
        memory.set(.processing(task: "t"), for: id, now: now)
        XCTAssertEqual(memory.recordsToMove, [], "accepted is not processed yet")
        memory.set(.done(document: 7), for: id, now: now)
        XCTAssertEqual(memory.recordsToMove.map { $0.id }, [id])
        memory.moved(id, .failed)
        XCTAssertEqual(memory.recordsToMove.first?.move, .failed, "tried again later")
        memory.moved(id, .moved)
        XCTAssertEqual(memory.recordsToMove, [])
        XCTAssertEqual(memory.record(id)?.isGone, true)
    }

    func testFilesMayStay() throws {
        var memory = watching()
        let first = try upload(file("a.pdf", number: 1), "a", in: &memory)
        memory.set(.done(document: 7), for: first, now: now)
        memory.setAfterwards(.keep)
        XCTAssertEqual(memory.recordsToMove, [])
        let second = try upload(file("b.pdf", number: 2), "b", in: &memory)
        memory.set(.done(document: 8), for: second, now: now)
        XCTAssertEqual(memory.recordsToMove, [])
        XCTAssertEqual(newNames(memory, [file("a.pdf", number: 1), file("b.pdf", number: 2)]), [])
    }

    // MARK: - Memory

    func testOldRecordsLeave() throws {
        let ignored = file("Alt.pdf", number: 500)
        var memory = watching([ignored])
        for number in 1...15 {
            let id = try upload(file("\(number).pdf", number: UInt64(number)), "\(number)", in: &memory)
            if number > 1 { memory.set(.done(document: number), for: id, now: now) }
            memory.moved(id, .moved)
        }
        let last = file("letzte.pdf", number: 9999)
        _ = try upload(last, "letzte", in: &memory)
        memory.update(with: listing([last]), folder: folder, maximum: 10)
        XCTAssertEqual(memory.records.count, 13)
        XCTAssertEqual(newNames(memory, [ignored]), ["Alt.pdf"])
        memory.update(with: listing([last, ignored]), folder: folder, maximum: 10)
        XCTAssertEqual(newNames(memory, [ignored]), [], "the answer of the user holds as long as the folder does")
        XCTAssertEqual(memory.openRecords.map { $0.file.name }, ["1.pdf", "letzte.pdf"], "what is unclear stays")
    }

    func testLastFile() throws {
        var memory = watching([file("Alt.pdf", number: 1)])
        XCTAssertNil(memory.lastRecord, "nothing has happened yet")
        let first = try upload(file("a.pdf", number: 2), "a", in: &memory)
        _ = try upload(file("b.pdf", number: 3), "b", in: &memory)
        XCTAssertEqual(memory.lastRecord?.file.name, "b.pdf")
        memory.set(.done(document: 1), for: first, now: now.addingTimeInterval(5))
        XCTAssertEqual(memory.lastRecord?.file.name, "a.pdf")
    }

    func testStoreKeepsAccountsApart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("memory-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WatchMemoryStore(directory: directory)
        XCTAssertNil(store.load(account: "a"))
        var memory = watching([file("Alt.pdf", number: 1)])
        memory.setTags([3])
        try store.save(memory, account: "a")
        try store.save(memory, account: "a")
        XCTAssertEqual(store.load(account: "a"), memory)
        XCTAssertNil(store.load(account: "b"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["a.json"])
        let rights = try FileManager.default.attributesOfItem(atPath: directory.path + "/a.json")[.posixPermissions]
        XCTAssertEqual((rights as? NSNumber)?.intValue, 0o600)
        try Data("{".utf8).write(to: directory.appendingPathComponent("a.json"))
        XCTAssertNil(store.load(account: "a"), "damaged: off instead of everything once more")
        let blocked = WatchMemoryStore(directory: directory.appendingPathComponent("a.json/darin"))
        XCTAssertThrowsError(try blocked.save(memory, account: "a"))
    }
}
