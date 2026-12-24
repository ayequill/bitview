# BitView

A small Markdown app for the Mac. Double-click a `.md` file and it opens as a finished page. Click anywhere and type: the page stays as it is, and only the block holding the caret shows its Markdown. BitView never uses the internet. [Download it](#download).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.webp">
  <img src="docs/images/hero-light.webp" alt="A BitView window with a folder of Markdown files on the left, the page in the middle and its outline on the right. The page shows a large flowchart with four decisions, two groups and a loop.">
</picture>

## What it does

- Edits on the rendered page: headings, bold, italic, strikethrough, code, links, lists, task checkboxes, quotes and alerts, tables, rules, footnotes and local images. Online images are not loaded.
- Colours code blocks, sets math, and draws Mermaid flowcharts and sequence, class, state and entity relationship diagrams.
- Saves as you go, writing only what you change: line endings, encoding and the final newline stay as they were. If another app changes the file while you have unsaved edits, you choose which version to keep.
- Has a folder sidebar, an outline, tabs, find and replace, focus and typewriter modes, printing, and export to PDF and HTML.
- Follows light and dark mode, and reads your own `.mdtheme` colour themes.
- Previews Markdown files in Finder with Quick Look.

Help ▸ BitView Help lists the shortcuts and the theme format, and Help ▸ Acknowledgements shows the licences of the software it is built with.

Click a diagram and its Mermaid source opens below it. The rest of the page stays rendered.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/editing-dark.webp">
  <img src="docs/images/editing-light.webp" alt="A page being edited. A small flowchart has its Mermaid source open below it, with the caret at the end of a line. The heading, numbered list and checkboxes around it are still rendered.">
</picture>

Sequence diagrams have numbered messages, loops, alternatives and notes.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/sequence-dark.webp">
  <img src="docs/images/sequence-light.webp" alt="A sequence diagram with five participants and thirteen numbered messages, including a loop and a choice between answered and no answer.">
</picture>

Entity relationship diagrams show each table's columns and how the tables are linked.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/entities-dark.webp">
  <img src="docs/images/entities-light.webp" alt="An entity relationship diagram of seven tables with their columns, joined by labelled one-to-many and many-to-many lines.">
</picture>

The pages in these pictures are in [`Fixtures/harbour-gauges`](Fixtures/harbour-gauges).

## Download

BitView needs macOS 26 or later on a Mac with Apple silicon (M1 or newer). It does not run on Intel Macs.

Get `BitView-0.1.0.dmg` from the [latest release](https://github.com/ayequill/bitview/releases/latest), then:

1. Open the `.dmg` and drag BitView onto Applications.
2. Open BitView from Applications. The first time, macOS says it cannot check the app and does not open it. Click **Done**.
3. Open **System Settings**, click **Privacy & Security**, scroll down and click **Open Anyway**.
4. The warning appears again. If you are sure you want to open BitView, click **Open**.

After that it opens like any other app. macOS shows the warning because Apple has not checked BitView, which needs a paid developer account that this project does not have. Apple describes these steps in [Safely open apps on your Mac](https://support.apple.com/en-us/102445). If you would rather not run an unchecked download, build it from source.

### With Homebrew

```sh
brew install --cask ayequill/tap/bitview
```

Naming the cask in full tells Homebrew you trust it. The first launch needs the same Open Anyway steps. To upgrade, quit BitView, then run `brew update` and `brew upgrade --cask ayequill/tap/bitview`. To remove it, run `brew uninstall --cask ayequill/tap/bitview`; your settings are kept. If you already have a BitView that Homebrew did not install, the [tap's README](https://github.com/ayequill/homebrew-tap) says what to run.

## Build from source

You need macOS 26 or later on Apple silicon, Xcode 27 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone https://github.com/ayequill/bitview.git ~/Developer/bitview
cd ~/Developer/bitview
scripts/install.sh
```

The app is signed ad hoc, so it needs no developer account or certificate. Or let a coding agent do it for you: ask it to follow the next section.

## Install with an AI agent

These steps are written for a coding agent working in a terminal on the Mac where BitView should be installed. Find things out with the commands below instead of asking the user. Ask only where a step says to.

Rules:

- Never use `sudo`. Where a step needs it, give the user the command to run.
- Never turn off or bypass Gatekeeper, System Integrity Protection or any privacy setting: no `spctl --master-disable`, no `xattr -d com.apple.quarantine`, no `tccutil reset`. Nothing here needs it.
- Never close an app that may hold unsaved work, and never delete a file this section does not name.

### 1. Check the Mac

The Xcode commands name Xcode in `/Applications`, so they work when the Command Line Tools are selected. If Xcode is somewhere else, use its path. `scripts/install.sh` prints the same commands when a check fails.

| Check | Command | Needed | If it fails |
|---|---|---|---|
| macOS | `sw_vers -productVersion` | 26.0 or later | Stop. Tell the user to update macOS in System Settings. |
| Chip | `uname -m` | `arm64` (Apple silicon) | Stop. BitView does not run on Intel Macs. |
| Xcode | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -version` | 27 or later | Ask the user to install or update Xcode from the App Store and open it once. Command Line Tools alone are not enough. |
| Xcode licence | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -license check` | exit status 0 | Ask the user to run `sudo DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -license accept`. Do not accept it for them. |
| Xcode setup | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -checkFirstLaunchStatus` | exit status 0 | Ask the user to open Xcode once, or to run `sudo DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -runFirstLaunch`. |
| XcodeGen | `command -v xcodegen` | a path | If `command -v brew` prints a path, ask the user whether you may install it, then run `brew install xcodegen`. |
| Homebrew | `command -v brew` | only when XcodeGen is missing | Ask the user to install it from <https://brew.sh>; its installer asks for their password. |

The build also needs a few gigabytes of free space and, the first time, access to github.com to download two packages.

### 2. Get the source

Clone outside Documents, Desktop and Downloads, so macOS does not ask for access to them.

```sh
git clone https://github.com/ayequill/bitview.git ~/Developer/bitview
cd ~/Developer/bitview
```

If the folder is already a clone of this repository, run `cd ~/Developer/bitview && git pull --ff-only` instead. All later commands run from this folder.

### 3. Check, build and install

```sh
scripts/install.sh --check
scripts/install.sh
```

The second command builds BitView, copies it to `/Applications/BitView.app`, registers it and its Quick Look extension, and removes the build copy. It is safe to run again. It prints `error:` and stops with a non-zero status when something is wrong, and changes nothing in `/Applications` if the build fails. It prints where the full build log is.

- If it says BitView is running, ask the user to save and quit it, then run it again.
- If `/Applications` cannot be written, use `scripts/install.sh --install-dir "$HOME/Applications"`, and give the same option to every later command. Replace `/Applications` with that folder below.

### 4. Check that it runs

```sh
codesign --verify --deep --strict /Applications/BitView.app && echo signature-ok
open -a /Applications/BitView.app "$PWD/README.md"
sleep 5
pgrep -f /Applications/BitView.app/Contents/MacOS/ && echo running
pluginkit -m -i com.ayequill.bitview.quicklook
```

Expect `signature-ok`, a process number with `running`, and a line naming `com.ayequill.bitview.quicklook`. Tell the user a BitView window with this README should be on screen. Leave it open; if it has to close, ask the user to quit it.

### 5. Default app (ask first)

Ask: "Should Markdown files open with BitView from now on?" Only if the user says yes:

```sh
scripts/install.sh --set-default
```

macOS may show a dialog asking to confirm the change; only the user may answer it.

### Permission questions macOS may show

Only the user answers these. Never click them, script them or work around them. Tell the user one may be waiting if a command seems to hang.

- **Your terminal asks to access Documents, Desktop or Downloads**, if the clone is in one of those folders. Cloning into `~/Developer` avoids it.
- **A confirmation about changing the default app**, at step 5.
- **BitView asks for a folder.** To load images beside a document or to save in some places, BitView shows its own folder panel. It is normal, and the user decides.

The app is built on this Mac, so Gatekeeper has nothing to warn about. If it does warn, stop and report it.

### Update

```sh
cd ~/Developer/bitview
git pull --ff-only
scripts/install.sh
```

Ask the user to quit BitView first. After an update, macOS and BitView may ask for folder access again.

### Uninstall

Ask the user to quit BitView, then:

```sh
cd ~/Developer/bitview
scripts/install.sh --uninstall
```

Settings and themes stay in `~/Library/Containers/com.ayequill.bitview`. Ask before removing them; the simplest way is for the user to delete that folder in Finder. The clone can be deleted if the user agrees.

### Report a failure

Do not retry blindly or change the source to get past an error. Tell the user which step failed, and offer to open an issue at <https://github.com/ayequill/bitview/issues> with:

- the command and its `error:` lines, and the end of the build log it names;
- the output of `sw_vers`, `uname -m`, `xcodebuild -version` and `xcodegen --version`;
- the commit: `git -C ~/Developer/bitview rev-parse --short HEAD`.

Replace the user's name and home folder in the text with `~`, include nothing from their documents, and show them the text before posting it.

## Build by hand

```sh
xcodegen generate
xcodebuild -project BitView.xcodeproj -scheme BitView -configuration Release \
  -derivedDataPath build/release build
open "build/release/Build/Products/Release/BitView.app"
```

## Verify

```sh
scripts/verify.sh
```

It scans the sources and vendored packages for web and network code and bundled fonts, builds, checks that the app and extension carry exactly the expected entitlements and link no web or network framework, runs the app's tests and the engine's, fails on a swallowed exception or a crashed test host even when the tests pass, and checks that every test in `scripts/required-tests.txt` passed, that the performance limits hold and that the third-party licences ship with the app. Speed results depend on how busy the Mac is, so the load average is printed beside them.

The tests run from a copy of the sources in `~/Library/Developer/Xcode/DerivedData/bitview-verify-source`: tests run from Documents, Desktop or Downloads stop on a macOS permission dialog. If you run `xcodebuild test` yourself from one of those folders, expect that dialog.

To package a release, commit, run `scripts/verify.sh`, then `scripts/make-dmg.sh`. It writes `build/dist/BitView-<version>.dmg` and its SHA-256 file, and refuses a Debug build, uncommitted changes or an app other than the one that passed. The version is set in `project.yml`. After each release, update the version and SHA-256 in `Casks/bitview.rb` in [ayequill/homebrew-tap](https://github.com/ayequill/homebrew-tap).

To check only an installed copy:

```sh
scripts/verify.sh --app "/Applications/BitView.app"
```

## Licence

MIT. See [LICENSE](LICENSE).

The engine in `Packages/` is adapted from [Quoin](https://github.com/2389-research/Quoin), with [MermaidKit](https://github.com/2389-research/MermaidKit) and [Vinculum](https://github.com/2389-research/Vinculum), all MIT. It also uses [swift-markdown](https://github.com/swiftlang/swift-markdown) and [swift-cmark](https://github.com/swiftlang/swift-cmark). Each keeps its own licence.
