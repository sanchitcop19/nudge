import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Cross-process advisory lock serializing load-modify-save critical
/// sections across the app, widget, share extension, and Siri intent
/// (separate processes sharing one App Group container). Backed by
/// `flock(2)` on a lock file beside the store; an in-process recursive
/// lock + per-directory depth counter makes nested acquisition safe.
/// If the lock file cannot be opened, callers run unlocked rather than
/// failing store access outright.
public enum StoreFileLock {
    private static let recursiveLock = NSRecursiveLock()
    private static var entries: [String: (fd: Int32, depth: Int)] = [:]

    public static func withLock<T>(directory: URL, _ body: () throws -> T) rethrows -> T {
        // The recursive lock is held for the whole body: it serializes
        // threads within this process (same-thread re-entry is recursive),
        // while flock on the outermost level serializes across processes.
        recursiveLock.lock()
        let key = directory.path
        var entry = entries[key]
        if entry == nil, let fd = openLockFile(in: directory) {
            entry = (fd: fd, depth: 0)
            entries[key] = entry
        }
        if var current = entry {
            if current.depth == 0 { flock(current.fd, LOCK_EX) }
            current.depth += 1
            entries[key] = current
        }
        defer {
            if var current = entries[key] {
                current.depth -= 1
                if current.depth == 0 { flock(current.fd, LOCK_UN) }
                entries[key] = current
            }
            recursiveLock.unlock()
        }
        return try body()
    }

    private static func openLockFile(in directory: URL) -> Int32? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent(".nudge-store.lock").path
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        return fd >= 0 ? fd : nil
    }
}

/// Local JSON persistence for `NudgeData`, following the same conventions as
/// Contacts' `GiftLedgerStore`: sorted keys, atomic writes, and corrupt
/// bytes quarantined (first quarantine wins, never overwritten) with the
/// load outcome recorded — a corrupt file returns empty data and never
/// crashes launch. Local-only: there is no server, account, or CloudKit
/// copy in v1 (see README follow-ups); this file is the only copy.
///
/// Location: the shared App Group container (`group.dev.sanchit.nudge`)
/// when available, so the widget, share extension, and both apps read the
/// same file; otherwise Application Support/Nudge inside the own container.
public final class NudgeFileStore {
    public enum LoadOutcome: Equatable {
        case missing
        case readError
        case loaded
        case decodeCorrupt(quarantined: Bool, quarantineAlreadyExisted: Bool)
    }

    public static let appGroupID = "group.dev.sanchit.nudge"

    public let directory: URL
    public let fileURL: URL
    private let corruptFileURL: URL
    public private(set) var lastLoadOutcome: LoadOutcome = .missing
    public private(set) var directoryCreationError: Error?

    public init(directory: URL? = nil) {
        let dir = directory ?? Self.defaultDirectory()
        self.directory = dir
        self.fileURL = dir.appendingPathComponent("nudge_data.json")
        self.corruptFileURL = dir.appendingPathComponent("nudge_data.json.corrupt")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            directoryCreationError = error
        }
    }

    public static func defaultDirectory() -> URL {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return group
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Nudge", isDirectory: true)
    }

    /// Runs `body` inside the cross-process store lock for this directory.
    /// Compound callers (load-modify-save in widget/Siri) wrap their whole
    /// transaction in this so interleaved writers cannot clobber each other.
    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        try StoreFileLock.withLock(directory: directory, body)
    }

    public func load() -> NudgeData {
        withLock { loadUnlocked() }
    }

    private func loadUnlocked() -> NudgeData {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            lastLoadOutcome = .missing
            return NudgeData()
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            lastLoadOutcome = .readError
            return NudgeData()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let decoded = try decoder.decode(NudgeData.self, from: data)
            lastLoadOutcome = .loaded
            var result = decoded
            result.ensureInbox()
            return result
        } catch {
            switch quarantineCorruptData(data) {
            case .written:
                lastLoadOutcome = .decodeCorrupt(quarantined: true, quarantineAlreadyExisted: false)
            case .alreadyExisted:
                lastLoadOutcome = .decodeCorrupt(quarantined: false, quarantineAlreadyExisted: true)
            case .writeFailed:
                lastLoadOutcome = .decodeCorrupt(quarantined: false, quarantineAlreadyExisted: false)
            }
            return NudgeData()
        }
    }

    private enum QuarantineOutcome { case written, alreadyExisted, writeFailed }

    /// Create-only quarantine write: `O_EXCL` guarantees first-wins even
    /// against a non-cooperating writer racing the existence check.
    private func quarantineCorruptData(_ data: Data) -> QuarantineOutcome {
        let fd = open(corruptFileURL.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else {
            return FileManager.default.fileExists(atPath: corruptFileURL.path) ? .alreadyExisted : .writeFailed
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            return .written
        } catch {
            return .writeFailed
        }
    }

    @discardableResult
    public func save(_ data: NudgeData) -> Bool {
        withLock { saveUnlocked(data) }
    }

    private func saveUnlocked(_ data: NudgeData) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let encoded = try encoder.encode(data)
            try encoded.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public var storedFilesExist: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
            || FileManager.default.fileExists(atPath: corruptFileURL.path)
    }

    @discardableResult
    public func clear() -> Bool {
        withLock { clearUnlocked() }
    }

    private func clearUnlocked() -> Bool {
        var removedAll = true
        for url in [fileURL, corruptFileURL] {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                if FileManager.default.fileExists(atPath: url.path) { removedAll = false }
            }
        }
        return removedAll
    }
}

/// Shared inbox used by the share extension: parsed candidates appended to
/// `shared_inbox.json` in the App Group container, drained by the main app
/// on launch/foreground. Falls back to per-container storage when no App
/// Group is available (documented trade-off: see README).
public enum InboxStore {
    public static func fileURL(directory: URL) -> URL {
        directory.appendingPathComponent("shared_inbox.json")
    }

    public static func load(directory: URL) -> [ParsedReminder] {
        StoreFileLock.withLock(directory: directory) { loadUnlocked(directory: directory) }
    }

    private static func loadUnlocked(directory: URL) -> [ParsedReminder] {
        guard let data = try? Data(contentsOf: fileURL(directory: directory)) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ParsedReminder].self, from: data)) ?? []
    }

    @discardableResult
    public static func append(_ candidate: ParsedReminder, directory: URL) -> Bool {
        StoreFileLock.withLock(directory: directory) { appendUnlocked(candidate, directory: directory) }
    }

    private static func appendUnlocked(_ candidate: ParsedReminder, directory: URL) -> Bool {
        var all = loadUnlocked(directory: directory)
        let capped = CapturePolicy.cappedParsed(candidate)
        // Burst dedupe inside the pending queue: identical title+due
        // already waiting is a repeat submission, not a second capture.
        let key = CapturePolicy.normalizedTitleKey(capped.title)
        guard !key.isEmpty else { return false }
        if all.contains(where: { $0.dueDate == capped.dueDate && CapturePolicy.normalizedTitleKey($0.title) == key }) {
            return true
        }
        all.append(capped)
        // Retention cap: bound the inbox file a share-spam loop can grow;
        // oldest pending candidates drop first.
        if all.count > CapturePolicy.maxInboxPending {
            all.removeFirst(all.count - CapturePolicy.maxInboxPending)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        do {
            try encoder.encode(all).write(to: fileURL(directory: directory), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Returns pending candidates and clears the inbox file.
    public static func drain(directory: URL) -> [ParsedReminder] {
        StoreFileLock.withLock(directory: directory) { drainUnlocked(directory: directory) }
    }

    private static func drainUnlocked(directory: URL) -> [ParsedReminder] {
        let pending = loadUnlocked(directory: directory)
        guard !pending.isEmpty else { return [] }
        try? FileManager.default.removeItem(at: fileURL(directory: directory))
        return pending
    }
}
