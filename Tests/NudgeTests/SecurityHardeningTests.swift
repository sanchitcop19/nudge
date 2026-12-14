import XCTest
import Foundation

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
}
