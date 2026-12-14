import XCTest
import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Hardening regressions: capture bounds, URL handling, dedupe, store
/// locking/quarantine, and attachment filename validation. Pure Core
/// logic only (test target compiles Sources/Core).
final class SecurityHardeningTests: XCTestCase {

    // MARK: F-01 URL handling

    func testURLQueryDuplicateKeysFirstWinsNoCrash() {
        let items = [
            URLQueryItem(name: "title", value: "first"),
            URLQueryItem(name: "title", value: "second"),
            URLQueryItem(name: "text", value: "fallback"),
            URLQueryItem(name: "title", value: "third"),
            URLQueryItem(name: "novalue", value: nil),
        ]
        let dict = CapturePolicy.firstWinsQueryItems(items)
        XCTAssertEqual(dict["title"], "first")
        XCTAssertEqual(dict["text"], "fallback")
        XCTAssertNil(dict["novalue"])
    }

    func testIsAddURLRequiresAddHost() {
        XCTAssertTrue(CapturePolicy.isAddURL(URL(string: "nudge://add?title=Call+mom")!))
        XCTAssertFalse(CapturePolicy.isAddURL(URL(string: "nudge://today")!))
        XCTAssertFalse(CapturePolicy.isAddURL(URL(string: "nudge://today?title=Call+mom")!))
        XCTAssertFalse(CapturePolicy.isAddURL(URL(string: "nudge://add.evil?title=Call+mom")!))
        XCTAssertFalse(CapturePolicy.isAddURL(URL(string: "https://add?title=Call+mom")!))
        XCTAssertFalse(CapturePolicy.isAddURL(URL(string: "nudge://")!))
    }

    func testCaptureTitleAndTextCaps() {
        XCTAssertEqual(CapturePolicy.cappedTitle(String(repeating: "a", count: 900)).count, CapturePolicy.maxTitleLength)
        XCTAssertEqual(CapturePolicy.cappedText(String(repeating: "b", count: 20_000)).count, CapturePolicy.maxTextLength)
        XCTAssertEqual(CapturePolicy.cappedTitle("short"), "short")
        var parsed = ParsedReminder(title: String(repeating: "t", count: 900))
        parsed.notes = String(repeating: "n", count: 20_000)
        parsed.tags = (0..<80).map { "tag\($0)" }
        let capped = CapturePolicy.cappedParsed(parsed)
        XCTAssertEqual(capped.title.count, CapturePolicy.maxTitleLength)
        XCTAssertEqual(capped.notes.count, CapturePolicy.maxNotesLength)
        XCTAssertEqual(capped.tags.count, CapturePolicy.maxTags)
    }

    // MARK: F-06 capture caps

    func testParserTruncatesOversizedInput() {
        let cal = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let huge = String(repeating: "a", count: 20_000) + " tomorrow"
        let parsed = NLParser.parse(huge, now: now, calendar: cal)
        XCTAssertLessThanOrEqual(parsed.title.count, CapturePolicy.maxTextLength)
        // The trailing date phrase was beyond the cap, so no due date is invented.
        XCTAssertNil(parsed.dueDate)
        let normal = NLParser.parse("Call mom tomorrow 9am", now: now, calendar: cal)
        XCTAssertEqual(normal.title, "Call mom")
        XCTAssertNotNil(normal.dueDate)
    }

    func testInboxRetentionCapDropsOldestAndCapsTitle() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nudge-inboxcap-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<(CapturePolicy.maxInboxPending + 5) {
            XCTAssertTrue(InboxStore.append(ParsedReminder(title: "item-\(i)"), directory: dir))
        }
        let drained = InboxStore.drain(directory: dir)
        XCTAssertEqual(drained.count, CapturePolicy.maxInboxPending)
        XCTAssertEqual(drained.first?.title, "item-5")
        XCTAssertEqual(drained.last?.title, "item-\(CapturePolicy.maxInboxPending + 4)")

        XCTAssertTrue(InboxStore.append(ParsedReminder(title: String(repeating: "x", count: 900)), directory: dir))
        XCTAssertEqual(InboxStore.drain(directory: dir).first?.title.count, CapturePolicy.maxTitleLength)
    }

    // MARK: F-05 capture dedupe

    func testDedupeMatchesSameTitleAndDueWithinWindow() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let due: Date? = now.addingTimeInterval(3600)
        let listID = NudgeData.inboxListID
        let recent = Reminder(title: "Call  Mom", dueDate: due, listId: listID, createdAt: now.addingTimeInterval(-60))
        XCTAssertTrue(CapturePolicy.isDuplicate(title: "call mom", dueDate: due, in: [recent], now: now))
        XCTAssertTrue(CapturePolicy.isDuplicate(title: "  CALL   MOM ", dueDate: due, in: [recent], now: now))

        let stale = Reminder(title: "Call mom", dueDate: due, listId: listID, createdAt: now.addingTimeInterval(-3600))
        XCTAssertFalse(CapturePolicy.isDuplicate(title: "Call mom", dueDate: due, in: [stale], now: now))

        let otherDue = Reminder(title: "Call mom", dueDate: due.map { $0.addingTimeInterval(86400) }, listId: listID, createdAt: now)
        XCTAssertFalse(CapturePolicy.isDuplicate(title: "Call mom", dueDate: due, in: [otherDue], now: now))
        XCTAssertFalse(CapturePolicy.isDuplicate(title: "Water plants", dueDate: due, in: [recent], now: now))
        XCTAssertFalse(CapturePolicy.isDuplicate(title: "   ", dueDate: due, in: [recent], now: now))

        let noDue = Reminder(title: "Inbox thing", listId: listID, createdAt: now.addingTimeInterval(-10))
        XCTAssertTrue(CapturePolicy.isDuplicate(title: "inbox thing", dueDate: nil, in: [noDue], now: now))
    }

    func testInboxAppendSkipsBurstDuplicate() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nudge-inboxdup-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let due = Date(timeIntervalSince1970: 1_700_000_000)
        var first = ParsedReminder(title: "Pay rent"); first.dueDate = due
        var repeat_ = ParsedReminder(title: "pay  rent"); repeat_.dueDate = due
        var other = ParsedReminder(title: "Pay rent"); other.dueDate = due.addingTimeInterval(86400)
        XCTAssertTrue(InboxStore.append(first, directory: dir))
        XCTAssertTrue(InboxStore.append(repeat_, directory: dir)) // skipped, still accepted
        XCTAssertTrue(InboxStore.append(other, directory: dir))
        XCTAssertEqual(InboxStore.drain(directory: dir).count, 2)
    }

    // MARK: F-07 store lock + quarantine

    func testStoreLockExcludesSeparateDescriptorAndNests() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nudge-lock-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lockPath = dir.appendingPathComponent(".nudge-store.lock").path

        StoreFileLock.withLock(directory: dir) {
            // Nested acquisition in-process must not deadlock (depth counter).
            StoreFileLock.withLock(directory: dir) { }
            // A separate open file description cannot take the lock now.
            let fd = open(lockPath, O_RDWR)
            XCTAssertGreaterThanOrEqual(fd, 0)
            if fd >= 0 {
                XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), -1)
                close(fd)
            }
        }
        // After release, a separate descriptor can take it.
        let fd = open(lockPath, O_RDWR)
        XCTAssertGreaterThanOrEqual(fd, 0)
        if fd >= 0 {
            XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
            flock(fd, LOCK_UN)
            close(fd)
        }
    }

    func testQuarantineIsCreateOnlyWhenFilePreExists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nudge-quar-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NudgeFileStore(directory: dir)
        let corruptURL = dir.appendingPathComponent("nudge_data.json.corrupt")
        try Data("sentinel".utf8).write(to: corruptURL)
        try Data("garbage".utf8).write(to: store.fileURL)
        _ = store.load()
        guard case .decodeCorrupt(quarantined: false, quarantineAlreadyExisted: true) = store.lastLoadOutcome else {
            return XCTFail("expected already-existed outcome, got \(store.lastLoadOutcome)")
        }
        XCTAssertEqual(String(data: try Data(contentsOf: corruptURL), encoding: .utf8), "sentinel")
    }

    func testConcurrentInboxAppendsAreNotLost() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nudge-conc-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let count = 30
        DispatchQueue.concurrentPerform(iterations: count) { i in
            _ = InboxStore.append(ParsedReminder(title: "concurrent-\(i)"), directory: dir)
        }
        XCTAssertEqual(InboxStore.drain(directory: dir).count, count)
    }

    // MARK: F-08 attachment filename validation

    func testAttachmentFilenameValidation() {
        XCTAssertTrue(AttachmentRef.isValidFilename("3F2504E0-4F89-41D3-9A0C-0305E82C3301.jpg"))
        XCTAssertTrue(AttachmentRef.isValidFilename("plain-name_1"))
        XCTAssertFalse(AttachmentRef.isValidFilename(""))
        XCTAssertFalse(AttachmentRef.isValidFilename("."))
        XCTAssertFalse(AttachmentRef.isValidFilename(".."))
        XCTAssertFalse(AttachmentRef.isValidFilename("../evil.txt"))
        XCTAssertFalse(AttachmentRef.isValidFilename("sub/dir.txt"))
        XCTAssertFalse(AttachmentRef.isValidFilename("..\\evil.txt"))
        XCTAssertFalse(AttachmentRef.isValidFilename("a..b"))
    }

    func testStoreDecodeRejectsTraversalAttachmentFilename() throws {
        func encode(_ data: NudgeData) throws -> Data {
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(data)
        }
        func decode(_ data: Data) throws -> NudgeData {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(NudgeData.self, from: data)
        }
        var good = NudgeData()
        good.reminders.append(Reminder(title: "With file", listId: NudgeData.inboxListID,
                                       attachments: [AttachmentRef(filename: "ABC-123.pdf", isImage: false)]))
        XCTAssertEqual(try decode(encode(good)).reminders.first?.attachments.first?.filename, "ABC-123.pdf")

        var bad = NudgeData()
        bad.reminders.append(Reminder(title: "Tampered", listId: NudgeData.inboxListID,
                                      attachments: [AttachmentRef(filename: "../../nudge_data.json", isImage: false)]))
        XCTAssertThrowsError(try decode(encode(bad)))
    }
}
