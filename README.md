# MD Viewer

A small, native macOS Markdown app with live editing: the page stays rendered, and only the block holding the caret shows its Markdown source. It has no network access.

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

It scans the sources, builds, checks the bundle's entitlements and linked libraries, runs all tests, and checks that every test in `scripts/required-tests.txt` passed and that the performance limits hold.

To check only an installed copy:

```sh
scripts/verify.sh --app "/path/to/MD Viewer.app"
```

## Licence

MIT. See [LICENSE](LICENSE).
