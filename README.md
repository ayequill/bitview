# MD Viewer

A small, native macOS Markdown app. A file opens as a finished page; click anywhere and edit it in place. Only the block holding the caret shows its Markdown. It never uses the internet.

## What it does

- Edits on the rendered page: headings, bold, italic, strikethrough, code, links, lists, task checkboxes, quotes and alerts, tables, rules, footnotes and local images. Online images are not loaded.
- Colours code blocks, sets math, and draws Mermaid flowcharts and sequence, class, state and entity relationship diagrams.
- Saves as you go, writing only what you change: line endings, encoding and the final newline stay as they were. If another app changes the file while you have unsaved edits, you choose which version to keep.
- Has a folder sidebar, an outline, tabs, find and replace, focus and typewriter modes, printing, and export to PDF and HTML.
- Follows light and dark mode, and reads your own `.mdtheme` colour themes.
- Previews Markdown files in Finder with Quick Look.

Help ▸ MD Viewer Help lists the shortcuts and the theme format, and Help ▸ Acknowledgements shows the licences of the software it is built with.

## Build

Needs macOS 26 or later, Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
xcodebuild -project MDViewer.xcodeproj -scheme MDViewer -configuration Release \
  -derivedDataPath build/release build
open "build/release/Build/Products/Release/MD Viewer.app"
```

The build is signed ad hoc, so it needs no developer account or certificate.

## Verify

```sh
scripts/verify.sh
```

It scans the sources and vendored packages for web and network code and bundled fonts, builds, checks that the app and extension carry exactly the expected entitlements and link no web or network framework, runs the app's tests and the engine's, fails on a swallowed exception or a crashed test host even when the tests pass, and checks that every test in `scripts/required-tests.txt` passed, that the performance limits hold and that the third-party licences ship with the app. Speed results depend on how busy the Mac is, so the load average is printed beside them.

The tests are built in `~/Library/Developer/Xcode/DerivedData/md-viewer-verify-tests`, outside the project: a test app under Documents, Desktop or Downloads stops on a macOS permission dialog. If you run `xcodebuild test` yourself, keep `-derivedDataPath` outside those folders too.

To check only an installed copy:

```sh
scripts/verify.sh --app "/path/to/MD Viewer.app"
```

## Licence

MIT. See [LICENSE](LICENSE).

The engine in `Packages/` is adapted from [Quoin](https://github.com/2389-research/Quoin), with [MermaidKit](https://github.com/2389-research/MermaidKit) and [Vinculum](https://github.com/2389-research/Vinculum), all MIT. It also uses [swift-markdown](https://github.com/swiftlang/swift-markdown) and [swift-cmark](https://github.com/swiftlang/swift-cmark). Each keeps its own licence.
