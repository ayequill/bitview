import AppKit
import XCTest
@testable import MDViewer

/// Speed of the real view on a 1 MB document. `scripts/verify.sh` reads the `PERF` lines; the
/// `PERFCPU` lines are the main thread's CPU time for the same steps, which a busy machine
/// distorts less.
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
        let fixture = Fixture.url("generated/large.md")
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

    private typealias Time = (wall: Double, cpu: Double)

    private func milliseconds(_ work: () throws -> Void) rethrows -> Time {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        try work()
        return (
            Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1_000_000,
            Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1_000_000)
    }

    private func percentile95(_ values: [Double]) -> Double {
        values.sorted()[Int((Double(values.count) * 0.95).rounded(.up)) - 1]
    }

    private func report(_ metric: String, _ time: Time) {
        print(String(format: "PERF %@ %.2f", metric, time.wall))
        print(String(format: "PERFCPU %@ %.2f", metric, time.cpu))
    }

    private func report95(_ metric: String, _ times: [Time]) {
        report(metric, (percentile95(times.map(\.wall)), percentile95(times.map(\.cpu))))
    }

    func testOpenOneMegabyte() async throws {
        let url = try large()
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        var opened: LivePageEditor?
        let firstScreen = try milliseconds { opened = try openOnScreen(url) }
        let editor = try XCTUnwrap(opened)
        XCTAssertGreaterThan(editor.textView.string.utf16.count, 1000)
        report("open_1mb", firstScreen)
        // The first screen is not the whole load: also report when all of it can be edited.
        await editor.waitUntilLoaded()
        draw(try XCTUnwrap(editor.view.window))
        print(String(format: "PERF open_1mb_editable %.2f", Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1_000_000))
        // All of it is there, and its very end takes typing.
        let file = try String(contentsOf: url, encoding: .utf8)
        let end = file.utf8.count
        XCTAssertEqual(editor.document.source.utf8.count, end)
        XCTAssertGreaterThan(editor.textView.string.utf16.count, file.utf16.count / 2)
        editor.edit(anchor: end, head: end)
        XCTAssertTrue(editor.isEditing)
        editor.textView.insertText("z", replacementRange: editor.textView.selectedRange())
        XCTAssertEqual(open?.document.textStorage.string.utf8.count, end + 1)
        XCTAssertEqual(open?.document.textStorage.string.last, "z")
    }

    private func loaded(_ url: URL) async throws -> LivePageEditor {
        let editor = try openOnScreen(url)
        await editor.waitUntilLoaded()
        draw(try XCTUnwrap(editor.view.window))
        return editor
    }

    func testKeystrokeP95() async throws {
        let editor = try await loaded(try large())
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

        var times: [Time] = []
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
        report95("keystroke_p95", times)
    }

    func testScrollStepP95() async throws {
        let editor = try await loaded(try large())
        let window = try XCTUnwrap(editor.view.window)
        var times: [Time] = []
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
        report95("scroll_p95", times)
    }
}
