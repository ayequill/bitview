import Foundation

/// Files from `Fixtures/`, which `project.yml` copies into the test bundle. Never read them from the
/// source tree: it is in the user's Documents, so macOS asks for access and the run waits on that
/// dialog. They are read-only here; a test that writes copies them to a `TemporaryFolder` first.
enum Fixture {
    private final class Token {}

    static let folder = Bundle(for: Token.self).resourceURL!.appending(path: "Fixtures", directoryHint: .isDirectory)

    /// `Fixture.url("sample/sample.md")`
    static func url(_ path: String) -> URL {
        folder.appending(path: path)
    }

    static let roundTripNames: [String] = ((try? FileManager.default.contentsOfDirectory(
        atPath: url("roundtrip").path
    )) ?? []).filter { $0.hasSuffix(".md") }.sorted()
}
