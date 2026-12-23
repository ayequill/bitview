# MD Viewer Help

MD Viewer shows a Markdown file as a finished page that you can edit in place. It never uses the internet.

## Editing

A file opens for reading. Click any text to edit it: the block you are in shows its Markdown, and everything else stays as a page. Press Esc to go back to reading.

- Return in a list or quote continues it. Return on an empty item ends the list.
- Tab and ⇧Tab indent and outdent a list item, and move between table cells.
- Backspace just after a heading, list or quote mark removes the whole mark.
- ⌘-click a link to open it.

Documents save themselves, and ⌘S saves at once. MD Viewer only writes the characters you change. Line endings, encoding and the final newline stay as they were.

If another app changes a file you have not edited, the page updates. If you have unsaved edits, a bar lets you choose between the version on disk and yours.

## Sidebars

The folder sidebar (⌃⌘S) lists the Markdown files in a folder. Click a file to open it in this window, or ⌘-click to open it in a new tab. The outline (⌃⌘O) lists the headings; click one to jump to it.

## Shortcuts

| Action | Shortcut |
|---|---|
| Settings | ⌘, |
| New | ⌘N |
| Open | ⌘O |
| Open Folder | ⇧⌘O |
| Close | ⌘W |
| Save | ⌘S |
| Duplicate | ⇧⌘S |
| Export as PDF | ⇧⌘E |
| Export as HTML | ⌥⇧⌘E |
| Page Setup | ⇧⌘P |
| Print | ⌘P |
| Undo, Redo | ⌘Z, ⇧⌘Z |
| Cut, Copy, Paste | ⌘X, ⌘C, ⌘V |
| Select All | ⌘A |
| Copy Document as Markdown | ⌥⇧⌘C |
| Find | ⌘F |
| Find and Replace | ⌥⌘F |
| Find Next, Find Previous | ⌘G, ⇧⌘G |
| Use Selection for Find | ⌘E |
| Jump to Selection | ⌘J |
| Body | ⌥⌘0 |
| Heading 1 to Heading 6 | ⌥⌘1 to ⌥⌘6 |
| Bold, Italic | ⌘B, ⌘I |
| Strikethrough | ⇧⌘X |
| Inline Code | ⌃⌘C |
| Link | ⌘K |
| Open Link | ⌥⌘↩ |
| Bulleted List | ⇧⌘8 |
| Numbered List | ⇧⌘7 |
| Task List | ⇧⌘9 |
| Check or Uncheck Task | ⌘↩ |
| Quote | ⌥⌘' |
| Code Block | ⌥⌘K |
| Show or Hide Folder | ⌃⌘S |
| Show or Hide Outline | ⌃⌘O |
| Actual Size, Zoom In, Zoom Out | ⌘0, ⌘+, ⌘− |
| Focus Mode | ⇧⌘F |
| Typewriter Mode | ⌥⇧⌘F |
| Next Heading, Previous Heading | ⌃⌘↓, ⌃⌘↑ |
| Move between folder, page, outline and bar | F6, ⇧F6 |

## Markdown

- Headings, bold, italic, strikethrough, inline code and links
- Bulleted, numbered and task lists
- Quotes, and the `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` and `[!CAUTION]` alerts
- Code blocks with syntax colours, including `diff`
- Tables, rules, local images and footnotes
- Math between `$` or `$$`
- Mermaid flowcharts, sequence, class, state and entity relationship diagrams
- Front matter and HTML, shown as source

Online images are not loaded.

## Custom themes

A theme is a text file ending `.mdtheme`, written in JSON with comments allowed. Choose View ▸ Theme ▸ Show Themes Folder; if the folder is empty, an example is put there. A theme needs a name and three colours:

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

Other colours are worked out from these three, and any of them can also be set by name inside `light` or `dark`. Colours that would be hard to read are adjusted. Saving the file updates open windows at once.
