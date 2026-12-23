import AppKit
import XCTest
@testable import MDViewer

/// Speed of the real view on a 1 MB document. `scripts/verify.sh` reads the `PERF` lines.
@MainActor
final class PerformanceTests: XCTestCase {
    private var folder: TemporaryFolder!
    private var open: (document: MarkdownDocument, controller: DocumentWindowController)?

    override func tearDown() async throws {
        open?.document.updateChangeCount(.changeCleared)
        open?.document.close()
        open = nil
        folder?.remove()
    }

    private func large() throws -> URL {
        let fixture = URL(filePath: #filePath).appending(path: "../../../Fixtures/generated/large.md").standardizedFileURL
        folder = try TemporaryFolder()
        let url = folder.url.appending(path: "large.md")
        try Data(contentsOf: fixture).write(to: url)
        return url
    }

    /// Opens the document and draws its first screen.
    private func openOnScreen(_ url: URL) throws -> LivePageEditor {
        let (document, controller) = try openWithWindow(url)
        open = (document, controller)
        controller.showWindow(nil)
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 860, height: 760))
        window.layoutIfNeeded()
        draw(window)
        return try XCTUnwrap(controller.editor as? LivePageEditor)
    }

    private func draw(_ window: NSWindow) {
        window.displayIfNeeded()
        CATransaction.flush()
    }

    private func milliseconds(_ work: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private func percentile95(_ values: [Double]) -> Double {
        values.sorted()[Int((Double(values.count) * 0.95).rounded(.up)) - 1]
    }

    private func report(_ metric: String, _ value: Double) {
        print(String(format: "PERF %@ %.2f", metric, value))
    }

    func testOpenOneMegabyte() throws {
        let url = try large()
        var editor: LivePageEditor?
        let time = try milliseconds { editor = try openOnScreen(url) }
        XCTAssertGreaterThan(editor?.textView.string.utf16.count ?? 0, 1000)
        report("open_1mb", time)
    }

    func testKeystrokeP95() async throws {
        let editor = try openOnScreen(try large())
        let window = try XCTUnwrap(editor.view.window)
        // A paragraph in the middle of the document.
        let source = editor.document.source
        let middle = try XCTUnwrap(source.range(of: "keeps the", range: source.index(source.startIndex, offsetBy: source.count / 2)..<source.endIndex))
        let offset = source.utf8.distance(from: source.startIndex, to: middle.lowerBound)
        window.makeFirstResponder(editor.textView)
        editor.edit(anchor: offset, head: offset)
        editor.scrollCaretIntoView()
        draw(window)
        let before = editor.document.source.utf8.count

        var times: [Double] = []
        for index in 0..<120 {
            let key = index % 6 == 5 ? " " : "a"
            times.append(milliseconds {
                editor.textView.insertText(key, replacementRange: editor.textView.selectedRange())
                draw(window)
            })
            // Time between keys, as typing has, so nothing piles up.
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(editor.document.source.utf8.count, before + 120)
        report("keystroke_p95", percentile95(times))
    }

    func testScrollStepP95() async throws {
        let editor = try openOnScreen(try large())
        let window = try XCTUnwrap(editor.view.window)
        var times: [Double] = []
        for _ in 0..<200 {
            let from = editor.clip.bounds.minY
            times.append(milliseconds {
                editor.clip.scroll(to: NSPoint(x: 0, y: from + 120))
                editor.scrollView.reflectScrolledClipView(editor.clip)
                draw(window)
            })
            XCTAssertGreaterThan(editor.clip.bounds.minY, from)
            try await Task.sleep(for: .milliseconds(2))
        }
        report("scroll_p95", percentile95(times))
    }
}
