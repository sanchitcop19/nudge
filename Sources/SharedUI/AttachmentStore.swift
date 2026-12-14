import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Copies picked photos/files into `Attachments/` beside the JSON store and
/// removes them with their reminder. References (`AttachmentRef`) live on
/// the reminder itself, so the store file stays the single source of truth.
public enum AttachmentStore {
    public static func directory(base: URL) -> URL {
        base.appendingPathComponent("Attachments", isDirectory: true)
    }

    /// Stores `data` under a fresh filename and returns its reference.
    @discardableResult
    public static func store(data: Data, preferredName: String, isImage: Bool, baseDirectory: URL) -> AttachmentRef? {
        let dir = directory(base: baseDirectory)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        // Extension is sanitized to alphanumerics so the generated name is
        // always a valid leaf filename (see AttachmentRef.isValidFilename),
        // whatever the user picked.
        let rawExt = (preferredName as NSString).pathExtension
        let ext = String(rawExt.filter { $0.isLetter || $0.isNumber }.prefix(16))
        let filename = ext.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(ext)"
        do {
            try data.write(to: dir.appendingPathComponent(filename), options: .atomic)
        } catch {
            return nil
        }
        return AttachmentRef(filename: filename, isImage: isImage)
    }

    /// Resolved URL for a reference, or nil when the stored filename is
    /// unsafe or resolves outside the Attachments/ directory.
    public static func fileURL(for ref: AttachmentRef, baseDirectory: URL) -> URL? {
        guard AttachmentRef.isValidFilename(ref.filename) else { return nil }
        let dir = directory(base: baseDirectory).standardizedFileURL
        let url = dir.appendingPathComponent(ref.filename).standardizedFileURL
        guard url.path.hasPrefix(dir.path + "/") else { return nil }
        return url
    }

    public static func deleteFiles(for reminder: Reminder, directory: URL) {
        for ref in reminder.attachments {
            guard let url = fileURL(for: ref, baseDirectory: directory) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    public static func delete(ref: AttachmentRef, baseDirectory: URL) {
        guard let url = fileURL(for: ref, baseDirectory: baseDirectory) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    #if os(iOS)
    public static func thumbnail(for ref: AttachmentRef, baseDirectory: URL) -> UIImage? {
        guard let url = fileURL(for: ref, baseDirectory: baseDirectory) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
    #else
    public static func thumbnail(for ref: AttachmentRef, baseDirectory: URL) -> NSImage? {
        guard let url = fileURL(for: ref, baseDirectory: baseDirectory) else { return nil }
        return NSImage(contentsOf: url)
    }
    #endif
}
