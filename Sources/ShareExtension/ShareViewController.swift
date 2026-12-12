import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Automatic capture from anywhere: accepts shared text/URLs, NL-parses
/// them with the shared `NLParser`, appends the candidate to the App Group
/// inbox (`shared_inbox.json`), and dismisses itself — there is no confirm
/// screen. If only a bare title parses (no confident date), it is still
/// saved with that title and due now (Inbox). The main app drains the
/// inbox on launch/foreground.
///
/// Trade-off (documented in the README): this needs the App Group
/// `group.dev.sanchit.nudge` for the exchange. When the group container is
/// unavailable at signing time, `NudgeFileStore.defaultDirectory()` falls
/// back to the extension's own container and the `nudge://add?title=…`
/// URL-scheme path in the main app covers manual handoff instead.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = "Saving to Nudge…"
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        Task { await processSharedItems() }
    }

    private func processSharedItems() async {
        let strings = await collectSharedStrings()
        let directory = NudgeFileStore.defaultDirectory()
        for text in strings {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let parsed = NLParser.parse(trimmed, now: Date(), calendar: Calendar.current)
            guard !parsed.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            _ = InboxStore.append(parsed, directory: directory)
        }
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    private func collectSharedStrings() async -> [String] {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return [] }
        var results: [String] = []
        for item in items {
            for provider in item.attachments ?? [] {
                if let text = await loadString(from: provider, typeIdentifiers: [UTType.plainText.identifier, UTType.url.identifier]) {
                    results.append(text)
                }
            }
        }
        return results
    }

    private func loadString(from provider: NSItemProvider, typeIdentifiers: [String]) async -> String? {
        for identifier in typeIdentifiers where provider.hasItemConformingToTypeIdentifier(identifier) {
            if let value: String = await load(from: provider, identifier: identifier, as: String.self) {
                return value
            }
            if let url: URL = await load(from: provider, identifier: identifier, as: URL.self) {
                return url.absoluteString
            }
        }
        return nil
    }

    private func load<T>(from provider: NSItemProvider, identifier: String, as type: T.Type) async -> T? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, _ in
                continuation.resume(returning: item as? T)
            }
        }
    }
}
