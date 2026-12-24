# Vendored Quoin

- Source: https://github.com/2389-research/Quoin
- Revision: `743a692a54a41c33361ba1e72e1355ad5e56cb48`
- Licence: MIT, copyright (c) 2026 Clint Ecker (`LICENSE`)

`Fixtures/`, `Sources/` and `Tests/` were copied from that revision, then changed.

## Changes

### Package

- macOS 26 only; exact dependency versions.
- `QuoinEditorKit` and its tests are deleted: an experimental second editor the reader view never used.
- Vinculum and MermaidKit are vendored beside this package (`../Vinculum`, `../MermaidKit`); `QuoinRender` takes its theme from `../BitViewKit`.
- Math macros are removed, from Vinculum (`MathMacros`) and from the converter: `\def`, `\newcommand` and `\renewcommand` are unknown commands, so a formula with them shows as source.

### QuoinCore

- An edit parses only around itself (`IncrementalParse.swift`), with a full parse as the fallback and again, off the main thread, after a typing pause.
- Block ids no longer depend on where a block is: ranges nested in a block are relative to the start of the active unit holding them.
- `ActiveUnit.swift`: the one definition of what shows its Markdown (a list item, a footnote, an image alone, and so on).
- `DocumentSession` is a main-actor class over text. It never reads, writes or watches a file; it keeps undo history, the file's line ending and task toggles.
- A display formula is masked rather than cut out before cmark, so links and footnotes keep working in a document that has one.
- Lone-CR line endings are counted as line endings.
- `NestingLimit.swift`: cmark parses first and the depth of its tree is measured, because swift-markdown converts it by recursion and can overflow the stack. Quotes and list items past 18 levels, and emphasis, links and images past 10, are shown as plain text. `QuoinCore` therefore depends on `swift-cmark` directly.
- Fixes: a block no longer overlaps the next one after a setext heading; a one-word footnote definition is a footnote, not a link definition; link definitions no longer move footnote numbering or ranges.
- Removed: CriticMarkup suggestions, the review metadata block, `==highlight==`, `[TOC]`; the library, scratch, window-state, file-watching and autosave code; text exporters, word counting, search index, preview bounding and other unused helpers.

### QuoinRender

Also changed by the rendering and editing work (not listed here): the theme comes from `BitViewKit`, and upstream's reader view and coordinator are replaced by the app's own editor.

### Tests

Tests of removed features are deleted. `IncrementalParseTests` compares edited documents with full parses; `KeystrokeWorkTests` counts the work per keystroke and checks byte-exact round trips.
