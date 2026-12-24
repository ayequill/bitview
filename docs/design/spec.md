# BitView design spec

What each surface does and how it is laid out. Values come from [`tokens.json`](../../Packages/BitViewKit/Sources/BitViewKit/Themes/Resources/tokens.json); where this file repeats one, `tokens.json` wins. Sizes are points at text size 17. Token names are written like `blocks.codeBlock.outset`.

Contents: [Document window](#1-document-window) · [Editing](#2-editing) · [Markdown elements](#3-markdown-elements) · [Sidebars](#4-sidebars) · [Find](#5-find) · [Focus and typewriter](#6-focus-and-typewriter-modes) · [Themes and text size](#7-themes-and-text-size) · [Export and print](#8-export-and-print) · [File states](#9-file-states) · [Quick Look](#10-quick-look) · [Settings and help](#11-settings-and-help) · [Menus](#12-menus-and-shortcuts) · [Motion](#13-motion) · [Accessibility](#14-accessibility) · [Icon](#15-icon)

## 1. Document window

Mockups: `reading-*`, `narrow-light`.

**Window.** Opens at 860 × 920, limited to the visible screen height minus 40. Minimum 480 × 360. New windows cascade. Size and position are restored per document. System tabs work as usual. The window background is the theme's `page` colour, so page and title bar are one surface.

**Toolbar.** `NSToolbar`, unified style, not customisable, no separator line. The page scrolls under it with the system's scroll edge effect.

| Position | Item | Symbol | Tooltip |
|---|---|---|---|
| Leading | Folder sidebar | `sidebar.leading` | Show Folder / Hide Folder |
| Leading | Title and subtitle | | system behaviour, including the proxy icon and rename menu |
| Trailing | Copy Document (split item: a click copies Markdown, the arrow offers Copy as Markdown and Copy as Plain Text) | `square.on.square` | Copy Document |
| Trailing | View options | `textformat` | View Options |
| Trailing | Outline | `list.bullet.indent` | Show Outline / Hide Outline |

Copy Document stands on its own before View options and Outline, which share one toolbar group. There is no other interface while reading: no status bar, word count or formatting bar.

**Copy Document** puts the whole document on the pasteboard as plain text only, including unsaved edits and input method text still being composed, and changes nothing in the document or on the page. Markdown is the exact source. Plain text is what a reader sees, without marks: blocks separated by blank lines, `•` or numbers for lists, `☐` `☑` for tasks, tabs between table cells, code, math, diagrams, front matter and HTML as their source, links as their text, images as their alt text, footnotes at the end. Afterwards the symbol is `checkmark` for 1.2 seconds and VoiceOver announces `Copied as Markdown` or `Copied as Plain Text`. Disabled while the document is empty.

**Subtitle.** Empty when there is nothing to say. Otherwise one of: `Edited`, `Edited, not saved` (a save failed or needs permission), `Updated just now` (section 9), `Locked`.

**Column.**

- Column width = min(theme `columnWidth`, page width − 2 × 72), centred in the space between the sidebars.
- The first block starts 60 below the toolbar. A bar is 44 high, so it can appear without covering the first line when the document is at the top.
- 160 of empty page follows the last block. Clicking there puts the caret at the end of the document.
- Gap between two blocks = the larger of the first one's `spaceAfter` and the second one's `spaceBefore`. They are not added.
- A heading directly after a heading uses 16 instead of its own `spaceBefore`.
- The first block has no space before it.

**Scroll bars** follow the system setting. Scroll position is restored when a document is reopened.

**Pointer.** I-beam over text, arrow over checkboxes, buttons and empty margins, pointing hand over a link while ⌘ is held.

## 2. Editing

Mockups: `editing-*`, `editing-code-*`, `elements-text-*`, `elements-objects-*`.

### Two states

- **Reading.** No caret. Everything is rendered. This is how every existing document opens.
- **Editing.** The caret is in a block. That block is active and shows its Markdown. Everything else is rendered.

| From | Action | Result |
|---|---|---|
| Reading | Click text | Caret at that character, block becomes active |
| Reading | Return | Caret at the start of the first block that is fully visible |
| Reading | ↑ ↓, Page Up, Page Down, Space, ⇧Space, Home, End | Scroll |
| Reading | Type a letter | Nothing, no alert sound |
| Editing | Esc | Back to reading. If a bar or menu is open, Esc closes that first |
| Editing | Click another block, or move the caret into it | The old block renders, the new one becomes active |
| Editing | Click the empty area below the text | Caret at the end of the document |

A new empty document opens in editing.

### What counts as one block

A paragraph; a heading; one list item without its nested items; one quote or alert; one code block; one table; one rule; one image that is alone in its paragraph; one display formula; one diagram; one footnote; the front matter; one run of raw HTML.

### Selection

- While the mouse button is down, nothing is revealed or hidden. The change happens on mouse-up, so text never shifts under a drag.
- If a selection spans blocks, the block holding its moving end is active. The others stay rendered and show the selection over their rendered text.
- Copy puts the Markdown source on the pasteboard as plain text, and the rendered form as rich text and HTML.
- Selected text is drawn in the theme's `text` colour, so contrast holds over code and marks.

### The reveal must not move the page

Apply these in one layout pass with no animation:

1. Find the source character under the pointer or caret, and note the y position of its line in the viewport.
2. Swap the old and new active blocks and lay them out.
3. Set the scroll position so that the same character's line is at the same y.
4. If that would scroll above the top of the document, stop at the top.

Blocks are built so step 3 has little to do. Measured on the mockups, revealing the paragraph or the code block in the sample document moves no other block at all.

| Block | Height change when active | Why |
|---|---|---|
| Heading, list item, task, quote, alert, rule | none | Leading marks hang left of the text |
| Code block, front matter | none | Fences use the first and last rows, which are always there |
| Table with single-line source rows | none | Source line height = max(22, rendered height ÷ (body rows + 2)) |
| Image alone in a paragraph | none if the source fits one line | The source row uses the space below the image |
| Paragraph, or any text with inline marks | none, or one or more extra lines | Inline marks take width, so lines can wrap differently. Long link addresses are the usual cause |
| Display formula, diagram | grows by source rows × 22 + 5 | The rendered result stays in place and the source opens below it |

### Marks

- Marks use the font, size and line height of the text they belong to, at weight 400, in `mark`.
- Leading marks (`#`, `-`, `1.`, `- [ ]`, `>`) are right-aligned to the text's left edge and extend into the margin. They are part of the text and the caret can move through them.
- Spaces before a nested list marker are drawn exactly as wide as the nested indent.
- Link addresses use `linkDestination` (15 on a 27 line).
- Text between marks keeps its formatting while you type: `**bold**` stays bold.
- Unfinished marks are plain text until they are closed.

### Typing

- Return in a list or quote continues it. Return on an empty item ends the list.
- Tab and ⇧Tab indent and outdent a list item. In a table, Tab and ⇧Tab move to the next and previous cell. Elsewhere Tab inserts a tab character.
- Backspace just after a heading, list or quote mark removes the whole mark.
- Smart quotes, smart dashes, text replacement and automatic capitalisation are off by default, because they change what is in the file. Spell checking is on for prose and off for code and link addresses.
- Undo restores the caret with the text.
- The app only writes characters the user changed. It never reformats a table, renumbers a list or rewraps a line.

### Saving

Documents save themselves the standard macOS way, and ⌘S saves at once. The file keeps its line endings, encoding, byte order mark and final newline.

## 3. Markdown elements

All of these are in `elements-text-*` and `elements-objects-*`, rendered on the left and active on the right.

### Headings

Levels 1 to 6 use `heading1` to `heading6`. Levels 5 and 6 share a size; level 6 is in `textSecondary`. Active: `#` marks hang left at weight 400. Underlined (setext) headings render as levels 1 and 2; active, the `===` or `---` line appears below as a mark row, and the block grows by one line.

### Inline text

| Element | Rendered | Active |
|---|---|---|
| Bold | theme `strong` weight | `**` or `__` in `mark` around bold text |
| Italic | the font's italic | `*` or `_` in `mark` around italic text |
| Strikethrough | 1 pt line, text in `textSecondary` | `~~` in `mark`, not struck |
| Inline code | `inlineCode` on `inlineCodeBackground`, 4 pt corners, 4 pt side padding | Side padding is replaced by the backticks |
| Link | `link` colour, 1 pt underline in `linkUnderline`, 3 below the baseline | `[` text `](` address `)` |
| Inline formula | STIX Two Math at body size | `$` source `$` in the code face at 14.5 |
| Line break | break | two spaces show as `··` in `mark`; a backslash shows as itself |

**Links.** A click edits. ⌘-click opens, and so does Open Link (⌥⌘↩) with the caret in the link. Tooltip after the system delay: `⌘-click to open github.com/…`. Web links go to the default browser. Links to a heading scroll to it. Links to a Markdown file open in BitView. Links to other files are shown in Finder, never run. If a target is missing: alert `“guide.md” can’t be found`, body `The link points to a file that is not there.`, button `OK`.

### Lists and tasks

- Text starts 28 in from the parent's text. Items are 6 apart, or 12 in a loose list.
- Bullets are 5 pt: filled circle, open circle, filled square, then repeating. Numbers are `textSecondary` with tabular figures, right-aligned.
- A checkbox is 15 pt with a 28 pt click area. Clicking it changes `[ ]` to `[x]` without moving the caret or activating the block. Finished text is `textSecondary`, not struck through.

### Quotes and alerts

- A quote indents 22 with a 2 pt line in `quoteRule`. Nested quotes add 22 each.
- `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` and `[!CAUTION]` add an icon and a word in the alert colour, and colour the line. The label has the same height as the `> [!NOTE]` source line.

### Code blocks

- The box extends 20 past the column on each side, so code lines up with prose. Height = 8 + 22 + lines × 22 + 22 + 4.
- The top row shows the language name in `codeLabel`, or nothing when no language is given.
- Long lines wrap with a 2 column hanging indent, both rendered and active. There is no sideways scrolling.
- A copy button (24 × 24, `square.on.square`) sits at the right of the top row while the pointer is over the block or the button has focus. After copying it shows `checkmark` for 1.2 seconds. Tooltip and VoiceOver label: `Copy Code`.
- Active: fences appear in the first and last rows and the box gains a 1 pt `codeActiveBorder`.
- Syntax colours: `syntax*` tokens. Function names are weight 600. Unknown languages use `syntaxPlain`.
- `diff` blocks colour whole lines with `diffAdded*` and `diffRemoved*` and keep the `+` and `-`.
- Indented code has no label. Active, its four leading spaces show as spaces.

### Tables

- Column width fits the content, between 56 and 320. Cells have 7 above and below, 24 between columns, nothing at the outer edges.
- 1.5 pt line under the header, 1 pt line under each row, no fill.
- A table wider than the column grows up to 860 or the page width minus 144, centred on the column. Beyond that, cells wrap. If the narrowest layout still does not fit, the table scrolls sideways on its own.
- Active: source in the code face, pipes and the dash row in `mark`. Rows are shown as typed, not re-aligned.

### Rules

A 1 pt line in the middle of a 27 high row. Active: the source, such as `---`, in the same row.

### Images

- Never enlarged. Scaled down to the column width and at most 720 high. Left-aligned, 4 pt corners.
- Alt text is the VoiceOver label. A title, if present, is the tooltip.
- Active: the source appears in the 22 high row just under the image. The image stays.
- Images inside a line of text sit on the baseline at natural size, limited to the column.

### Image placeholders

72 high, column width, dashed border, 20 pt icon, two lines of text. A placeholder never collapses or changes size. A click on it activates its block; a click on its button does not.

| Case | Icon | Title | Detail | Button |
|---|---|---|---|---|
| Online | `network.slash` | alt text, or `Image` | `Online image, not loaded: img.example.com` | `Copy Link` |
| Missing | `photo` | `Image not found` | the path as written | none |
| No permission | `lock` | `Image needs permission` | `images/a.png is in a folder BitView cannot read.` | `Allow Access…` |
| Unreadable | `photo` | `Image can’t be shown` | `The file is damaged or not an image.` | none |

Small online badges in a line of text become the alt text in `textSecondary` on `inlineCodeBackground`, on the text baseline.

### Math

Display formulas are centred, STIX Two Math at 19, at least 48 high. A formula wider than the column scrolls sideways on its own. Active: source below, starting 5 under the formula, updated as you type. If the source has an error, the last good formula stays and this line appears under the source in `danger` at 12 pt: `Can’t read this formula: ` followed by the reason. If it never rendered, the source is shown as a code block labelled `Math, shown as source because it can’t be read`.

### Mermaid diagrams

- Centred, never enlarged, scaled down to the column and at most 720 high.
- Nodes, lines and labels use the `diagram*` tokens. Colours set in the source are ignored, so contrast always holds.
- Active: source below, starting 5 under the diagram. The diagram redraws 250 ms after typing stops. Errors work as for math: `Can’t read this diagram: ` and the reason.
- Unsupported type: a code block with the source, labelled `Mermaid gitGraph, shown as source because this diagram type is not supported`, with the real type name.

### Front matter, footnotes and HTML

- Front matter is a code block labelled `Front matter`, text in `textSecondary`.
- Footnote references are superscript links. Notes sit at the end after a 120 wide rule, at 15 on 22.
- HTML is shown as source in a code block labelled `HTML`. Comments are shown the same way. `<br>`, `<kbd>`, `<sub>` and `<sup>` in a line of text are rendered.

## 4. Sidebars

Mockups: `sidebars-*`, `sidebars-empty-*`.

Both are hidden by default, and the choice is remembered for new windows. Opening one makes the window wider rather than squeezing the page, if the screen has room, using `preferResizingSplitViewWithFixedSiblings`. Each is 240 wide, adjustable from 180 to 360. Rows are 28 high with 13 pt text and indent 14 per level. If the window is too narrow for both and a 420 wide page, opening one closes the other.

**Folder** (leading, ⌃⌘S). A standard source list with the folder name as its header.

- Shows folders and files ending `.md`, `.markdown`, `.mdown` or `.mkd`. Folders first, then by name in Finder order. Hidden items and folders with no Markdown in them are left out.
- One click opens a file in this window. ⌘-click opens it in a new tab.
- Keyboard: ↑ ↓ move, ← → close and open folders, Return opens the file and moves focus to the page, type to select.
- Context menu: Open in New Tab, Show in Finder, Copy Path.
- Follows changes on disk. The open file is always selected and its folders are expanded.

**Outline** (trailing, ⌃⌘O). An inspector-style pane headed `Outline`.

- Lists headings with their marks and formatting removed. Long ones end in an ellipsis with the full text as a tooltip.
- The selected row is the last heading at or above the caret, or above the top third of the page when reading.
- A click, or Return, scrolls the heading to 60 below the toolbar and leaves the caret alone.
- Updates 200 ms after typing stops.

| Empty state | Title | Text | Button |
|---|---|---|---|
| No folder open | `No Folder Open` | `Open a folder to see its Markdown files here.` | `Open Folder…` |
| Folder has no Markdown | `No Markdown Files` | `“uploader” has no files ending in .md.` | `Open Another Folder…` |
| Folder is gone | `Folder Not Found` | `“uploader” was moved or deleted.` | `Open Another Folder…` |
| No headings | `No Headings` | `Start a line with # to add one.` | none |

Opening a folder with no document open shows a window with the folder sidebar and an empty page reading `Choose a file in the sidebar` in `textFaint`, on the first line of the column.

## 5. Find

Mockup: `find-*`.

⌘F opens a 44 high bar under the toolbar. It slides over the page and the page does not move. The scrollable area gains 44 at the top, so nothing is out of reach.

Left to right: search field (260 wide, with the count inside), previous and next, flexible space, `Replace`, `Done`.

- Opens with the selected text, or with the last search selected.
- Results update as you type. Case is ignored unless the search has a capital letter.
- Hits have a `findMatch` background. The current one has `findCurrent` with `findCurrentText`. The first current hit is the first one at or below the top of the window.
- The page scrolls only if the current hit is off screen, and then puts it a third of the way down.
- Search covers the Markdown source. A hit inside something hidden, such as a link address, highlights the element that hides it.
- Finding does not activate blocks. `Done` or Esc closes the bar and selects the current hit, which makes its block active.
- Return and ⌘G go forward, ⇧Return and ⇧⌘G go back. It wraps around, with the system's wrap symbol.
- Count: `2 of 6`. No hits: `Not found`. VoiceOver reads the count when it changes.

**Replace** (⌥⌘F, or the button) adds a 36 high row with a `Replace with` field and the buttons `Replace` and `Replace All`. Replace All is one undo step.

## 6. Focus and typewriter modes

Mockups: `focus-*`, `typewriter-*`. Both are off by default, remembered, and can be on together.

**Focus** (⇧⌘F). Everything outside the active block is drawn in `focusDim`, one colour for text, marks and code. Its contrast is still at least 4.5:1. Images and diagrams go to 45% opacity. When reading, with no caret, nothing is dimmed. For a list item, only that item is lit.

**Typewriter** (⌥⇧⌘F). The caret's line stays 45% of the way down the visible page. The page gains enough empty space above and below for the first and last lines to reach it. Typing and arrow keys move the page at once with no animation. A click scrolls the line into place over 180 ms, after mouse-up.

## 7. Themes and text size

Mockups: `theme-picker-*`, `theme-*`.

**Built-in themes.** Each has light and dark values. The app follows the system appearance unless Settings or View ▸ Appearance says otherwise.

| Theme | Face | Character |
|---|---|---|
| Board (default) | SF Pro 17/27 | Cool white, blue marks |
| Galley | Charter 18/29 | Neutral grey stock, one ink, no colour outside code and alerts |
| Pad | Avenir Next 17/28 | Pale green engineering pad, green marks |
| Plate | SF Pro 18/30 | Highest contrast, black on white and white on black |

**Picker.** The View options button opens a 300 wide popover: `Theme` with a two-column grid of 128 × 76 samples drawn in each theme's own font and colours, then `Text Size` with minus, value and plus, then switches for `Focus Mode` and `Typewriter Mode`. Changes apply at once. Samples work as a radio group: arrow keys move, Space selects. Custom themes follow the built-in ones, and the grid scrolls after three rows. The same list is in View ▸ Theme.

**Text size.** 13, 14, 15, 16, 17, 18, 20, 22, 24, 28. Everything on the page scales together, including the column, as described in `textSize.rule`. The line at the top of the window stays there. The interface around the page does not scale.

### Custom theme file

A text file ending `.mdtheme` in the Themes folder, in JSON5: JSON that allows comments, trailing commas and unquoted names. A theme needs a name and three colours. Example: `examples/harbour.mdtheme`.

```json5
{
  name: "Harbour",
  font: "Avenir Next",      // optional, any installed family
  codeFont: "Menlo",        // optional
  columnWidth: 580,         // optional, 420 to 860
  light: { page: "#F7F6F9", text: "#24222B", accent: "#5B6FB5" },
  dark:  { page: "#1C1B22", text: "#DEDCE6", accent: "#9FB0EC" }
}
```

- Other colours are worked out from the three by `customTheme.derivation`. Any role in `tokens.json` can also be set by name inside `light` or `dark`.
- Colours are `#RRGGBB`. Without `dark`, one is derived from `light`.
- Every colour goes through the same contrast floors as the built-in themes and is adjusted if it misses, so a custom theme cannot produce unreadable text.
- Type sizes come from Board. With `font` set, body line height is 28.
- `examples/harbour.resolved.json` is the expected result for the example. Use it as a test case.
- The folder is watched. Saving the file updates open windows at once.
- View ▸ Theme ▸ Show Themes Folder opens it in Finder, and puts `Harbour.mdtheme` there as a starting point if the folder is empty.

A theme that cannot be used stays in the menu, disabled, with the reason after its name: `Harbour (light.text is missing)`, `Harbour (line 9 can’t be read)`, `Harbour (“#12” is not a colour)`. An unknown font falls back to the system font: `Harbour (font “Foo” is not installed)`, and the theme still works. If the theme in use breaks, its last good version stays on screen.

## 8. Export and print

Mockup: `pdf-light`.

**PDF** (⇧⌘E) opens a standard save panel with the document's name. Print (⌘P) uses the same layout.

- Always light, on white, in the current theme's fonts. Text is 65% of screen size, so body is about 11 pt.
- The system's default paper size. Text column 377 wide, centred; tables, code and images may use 451. Margins 64 top and bottom.
- No blue: the overrides are in `pdf.overrides`. Links are ink with an underline, and still work.
- Headings become PDF bookmarks. Alt text and heading structure are kept for screen readers.
- A heading stays with the block after it. Rows, images, diagrams, formulas and code up to 12 lines are not split. A longer table repeats its header.
- Page numbers centred at the foot, `1 of 3`, 9 pt. None on a single page.

**HTML** (⌥⇧⌘E) saves one file that needs nothing else: styles inside, local images embedded, formulas and diagrams as SVG with text alternatives, light and dark through `prefers-color-scheme`. Online images keep their link, because the reader's browser may load them. Proper headings, lists, table headers and `lang` are written.

If an image cannot be included, the file is still saved, and an alert lists what was left out: `Exported without 2 images`, body with the paths, button `OK`.

Exports taking longer than half a second show a system progress sheet with `Cancel`. When finished, nothing is shown. If it fails: `“plan.pdf” can’t be saved`, body from the system, button `OK`.

## 9. File states

Messages about the open file use the same bar as Find: 44 high, icon, one sentence, buttons on the right. Only one bar shows at a time; a file message comes before Find. Bars never take keyboard focus, and VoiceOver reads them when they appear. F6 and Tab reach their buttons.

**New document.** Mockup: `new-document-*`. An empty page titled `Untitled`, caret on the first line, `Start writing` in `textFaint` after it. The words go as soon as anything is typed. Closing an untouched new document asks nothing.

**Cannot open.** Mockup: `cannot-open-*`. A standard alert, no window. The default button is `OK`.

| Cause | Title | Body | Other button |
|---|---|---|---|
| Not text or unknown encoding | `“notes.md” can’t be opened` | `The file is not text, or it uses an encoding BitView does not know. The file has not been changed.` | `Show in Finder` |
| No permission | same | `You do not have permission to read this file.` | `Show in Finder` |
| Missing | same | `The file was moved or deleted.` | none |
| Over 50 MB | same | `The file is 84 MB. BitView opens files up to 50 MB.` | `Show in Finder` |

**Changed by another app, nothing unsaved.** The page updates in place. The first visible block that still exists keeps its position. The caret stays if its block is unchanged; otherwise the page returns to reading. The subtitle says `Updated just now` for 4 seconds. No bar.

**Changed by another app, with unsaved edits.** Mockup: `changed-on-disk-*`. Automatic saving pauses.

- Text: `Another app changed this file while you were editing.`
- `Use Version on Disk` loads the file. ⌘Z brings the edits back.
- `Keep Mine` saves over the file, after keeping the disk version in File ▸ Revert To.

**Moved or deleted while open.** A move or rename is followed silently. A deletion shows `This file was deleted. Your copy is still open.` with `Save As…`.

**Folder needs permission.** Mockup: `folder-permission-*`. A file opened by itself can always be saved. Permission is missing when a file was reached through a link or a remembered folder.

- The file opens and can be edited. The bar appears only at the first save that fails, and the subtitle becomes `Edited, not saved`.
- Text: `This change is not saved. BitView needs access to “uploader”.` Button: `Allow Access…`
- The button opens a system folder panel already at that folder, with the message `Choose “uploader” to let BitView save files in it.` and the button `Allow`.
- When access is given, the file saves, the bar closes, and access is remembered. If a different folder is chosen, the bar stays.
- Closing the window first shows the standard unsaved changes alert.

**Locked file.** Reading works. The first edit shows the system's own unlock alert.

## 10. Quick Look

Mockup: `quick-look-*`.

- The Board theme in the system's appearance. Column 580, sides at least 40, 32 above and 48 below.
- Everything is rendered. There is no caret, no editing and no toolbar beyond the system's. Checkboxes do not respond. Text can be selected if the system allows it.
- Links do nothing. Images that Quick Look may not read use the placeholder titled `Image`, detail `Open the file to see this image.`, no button.
- After 1500 blocks it stops, with a last line in `textSecondary`: `This is the first part of the file. Open it to read the rest.`
- Finder thumbnails show the top of the first page.
- A file that is not text falls back to the system's generic preview.

## 11. Settings and help

**Settings** (⌘,) is one 480 wide pane with standard form rows:

- `Appearance`: System, Light, Dark
- `Theme`: pop-up of all themes
- `Text size`: pop-up of the sizes
- `Check spelling while typing`: on
- `Default app`: button `Open Markdown Files with BitView`. Afterwards the row reads `BitView opens Markdown files.`

**Help ▸ BitView Help** opens a bundled, read-only Markdown document in a normal window. It covers editing, every shortcut, supported Markdown and custom themes.

## 12. Menus and shortcuts

Standard macOS items keep their standard names, places and shortcuts. ◦ marks items the system supplies.

| Menu | Items |
|---|---|
| **BitView** | About ◦ · Settings… ⌘, · Services ◦ · Hide ⌘H ◦ · Hide Others ⌥⌘H ◦ · Quit ⌘Q ◦ |
| **File** | New ⌘N · Open… ⌘O · Open Folder… ⇧⌘O · Open Recent ◦ — Close ⌘W ◦ · Save… ⌘S ◦ · Duplicate ⇧⌘S ◦ · Rename… ◦ · Move To… ◦ · Revert To ◦ — Export as PDF… ⇧⌘E · Export as HTML… ⌥⇧⌘E — Share… ◦ · Show in Finder — Page Setup… ⇧⌘P ◦ · Print… ⌘P ◦ |
| **Edit** | Undo ⌘Z ◦ · Redo ⇧⌘Z ◦ — Cut ⌘X ◦ · Copy ⌘C ◦ · Paste ⌘V ◦ · Delete ◦ · Select All ⌘A ◦ — Copy Document as Markdown ⌥⇧⌘C · Copy Document as Plain Text — Find ▸ Find… ⌘F · Find and Replace… ⌥⌘F · Find Next ⌘G · Find Previous ⇧⌘G · Use Selection for Find ⌘E · Jump to Selection ⌘J — Spelling and Grammar ◦ · Substitutions ◦ · Speech ◦ |
| **Format** | Body ⌥⌘0 · Heading 1 to Heading 6 ⌥⌘1 to ⌥⌘6 — Bold ⌘B · Italic ⌘I · Strikethrough ⇧⌘X · Inline Code ⌃⌘C · Link ⌘K · Open Link ⌥⌘↩ — Bulleted List ⇧⌘8 · Numbered List ⇧⌘7 · Task List ⇧⌘9 · Check or Uncheck Task ⌘↩ · Quote ⌥⌘' · Code Block ⌥⌘K — Insert ▸ Table · Image… · Formula · Rule |
| **View** | Show Folder ⌃⌘S · Show Outline ⌃⌘O — Theme ▸ the themes, then Show Themes Folder · Appearance ▸ System · Light · Dark — Actual Size ⌘0 · Zoom In ⌘+ · Zoom Out ⌘− — Focus Mode ⇧⌘F · Typewriter Mode ⌥⇧⌘F — Next Heading ⌃⌘↓ · Previous Heading ⌃⌘↑ — Enter Full Screen ◦ |
| **Window** | standard ◦ |
| **Help** | search ◦ · BitView Help |

- Show items change to Hide when the thing is showing. Modes and themes have a tick.
- Format items are disabled when there is no caret. The tick shows the current block type and inline formats.
- Format commands toggle. With no selection, inline formats apply to the word at the caret, or insert an empty pair with the caret inside.
- Link wraps the selection as `[selection](|)`. If the pasteboard holds a web address, it is filled in and selected.
- Insert ▸ Image… opens a file panel and inserts a path relative to the document. Insert ▸ Table inserts two columns and two rows and selects the first header cell.
- ⌥⌘1 to ⌥⌘6 are used for headings, not ⌘1 to ⌘6 as in Typora, so that ⌘0 can stay Actual Size.
- Right-click on text shows the system text menu, with Open Link and Copy Link added on a link, and Copy Code added on a code block.

## 13. Motion

Values are in `motion`. Curves: `out` is (0.23, 1, 0.32, 1), `inOut` is (0.65, 0, 0.35, 1).

| What | Normal | Reduce Motion |
|---|---|---|
| Typing, caret movement, revealing a block, scroll correction | none | none |
| Sidebar | 220 in, 180 out | at once |
| Bar | slides from under the toolbar, 160 in, 130 out | fades, 100 |
| Outline jump, link to a heading | scrolls 240 if within two window heights, else at once | at once |
| Next or previous find hit | scrolls 160 if within one window height, else at once | at once |
| Typewriter, after a click | 180 | at once |
| Focus dimming, on toggle or click | 140 in, 110 out | at once |
| Checkbox tick | 120 | at once |
| Theme or appearance change | page crossfades, 180 | at once |
| Copy button confirmation | symbol swaps, 120 | at once |

An animation in progress ends immediately when a key is pressed.

## 14. Accessibility

- **Contrast.** `contrast.md` lists every pair in every theme. Text is at least 4.5:1; controls and graphics at least 3:1, including dimmed text in focus mode.
- **Increase Contrast.** Apply the theme's `increaseContrast` values over its colours. Text then reaches 7:1.
- **Reduce Transparency.** System materials handle this. The page has none.
- **Keyboard.** F6 and ⇧F6 move between folder, page, outline, bar and toolbar. With keyboard navigation on, Tab does this too, except in the page while editing, where Tab types. When reading, Tab moves through links, checkboxes and buttons on the page with a 3 pt `focusRing`; Return opens a link and Space ticks a box.
- **VoiceOver.** The page is one text area holding the rendered text. Headings, links, lists, tables, checkboxes, images and code blocks are exposed so the rotor finds them. The active block reads its source. Formulas read as spoken math, and diagrams as `Diagram`, their type, and a list of nodes and connections.
- **Announcements.** Bars, find counts, `Updated just now`, and mode changes (`Focus Mode on`).
- **Colour is never the only sign.** See the Second Signal Rule in `DESIGN.md`.
- **Click areas** are at least 24 × 24, and 28 × 28 for checkboxes.
- **Right-to-left** paragraphs align right and their marks hang in the right margin. The gutter is the same on both sides for this reason.

## 15. Icon

Three lines of a page beside a blue margin. Only the middle line is ink, and only it has its mark in the margin: one block active, the rest of the page untouched.

The app is built from `App/Resources/AppIcon.icon`, a layered Icon Composer file with light, dark and tinted colours. macOS adds the rounded shape and the glass. Markdown files use the same icon.

| File | Use |
|---|---|
| `icon/icon-light.png`, `icon-dark.png`, `icon-tinted.png`, `icon-tinted-light.png` | Finished icon, 1024 × 1024, 824 body with the standard transparent margin. The tint colour is a sample; macOS applies the user's own |
| `icon/icon-light.svg`, `icon-dark.svg`, `icon-tinted.svg` | Flat drawings filling the square, without shape or glass |
| `icon/layers/` | Margin, page, and lines with the mark, as separate layers in each appearance |
