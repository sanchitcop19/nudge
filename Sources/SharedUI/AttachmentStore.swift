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
        let ext = (preferredName as NSString).pathExtension
        let filename = ext.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(ext)"
        do {
            try data.write(to: dir.appendingPathComponent(filename), options: .atomic)
        } catch {
            return nil
        }
        return AttachmentRef(filename: filename, isImage: isImage)
    }

    public static func fileURL(for ref: AttachmentRef, baseDirectory: URL) -> URL {
        directory(base: baseDirectory).appendingPathComponent(ref.filename)
    }

    public static func deleteFiles(for reminder: Reminder, directory: URL) {
        for ref in reminder.attachments {
            try? FileManager.default.removeItem(at: fileURL(for: ref, baseDirectory: directory))
        }
    }

    public static func delete(ref: AttachmentRef, baseDirectory: URL) {
        try? FileManager.default.removeItem(at: fileURL(for: ref, baseDirectory: baseDirectory))
    }

    #if os(iOS)
    public static func thumbnail(for ref: AttachmentRef, baseDirectory: URL) -> UIImage? {
        UIImage(contentsOfFile: fileURL(for: ref, baseDirectory: baseDirectory).path)
    }
    #else
    public static func thumbnail(for ref: AttachmentRef, baseDirectory: URL) -> NSImage? {
        NSImage(contentsOf: fileURL(for: ref, baseDirectory: baseDirectory))
    }
    #endif
}
