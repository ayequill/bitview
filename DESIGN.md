---
name: MD Viewer
description: A Markdown page you can read and edit in place, on a cool white board with one non-printing blue.
colors:
  board-white: "#FCFDFE"
  ink: "#1B2126"
  ink-heading: "#12171B"
  ink-secondary: "#4F5B65"
  ink-faint: "#64707A"
  mark-blue: "#1A7199"
  link-blue: "#0E628A"
  caret-blue: "#1487B8"
  non-photo-blue: "#C2E5F3"
  code-ground: "#F1F5F8"
  hairline: "#CBD5DB"
  lamp-graphite: "#1A1E22"
  lamp-ink: "#DBE1E5"
  lamp-ink-heading: "#F0F3F5"
  lamp-ink-secondary: "#A6B2BB"
  lamp-mark-blue: "#6DBADA"
  lamp-link-blue: "#8ACBE5"
  lamp-caret-blue: "#5CC1EA"
  lamp-non-photo-blue: "#25495A"
  lamp-code-ground: "#22272C"
  lamp-hairline: "#3A434B"
typography:
  display:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "32px"
    fontWeight: 700
    lineHeight: "40px"
    letterSpacing: "-0.3px"
  headline:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "24px"
    fontWeight: 600
    lineHeight: "32px"
    letterSpacing: "-0.1px"
  title:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: "28px"
  body:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: "27px"
  code:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: "22px"
  label:
    fontFamily: "SF Pro, -apple-system, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 500
    lineHeight: "22px"
rounded:
  inline: "4px"
  block: "8px"
spacing:
  item: "6px"
  heading-after: "12px"
  paragraph: "16px"
  code-outset: "20px"
  list-indent: "28px"
  heading-before: "40px"
  page-top: "60px"
  gutter: "72px"
components:
  page:
    backgroundColor: "{colors.board-white}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    width: "580px"
  page-dark:
    backgroundColor: "{colors.lamp-graphite}"
    textColor: "{colors.lamp-ink}"
    typography: "{typography.body}"
    width: "580px"
  mark:
    textColor: "{colors.mark-blue}"
  link:
    textColor: "{colors.link-blue}"
  code-block:
    backgroundColor: "{colors.code-ground}"
    textColor: "{colors.ink}"
    typography: "{typography.code}"
    rounded: "{rounded.block}"
    padding: "8px 20px 4px"
  inline-code:
    backgroundColor: "#ECF1F5"
    textColor: "{colors.ink}"
    rounded: "{rounded.inline}"
    padding: "1.5px 4px"
  find-hit:
    backgroundColor: "{colors.non-photo-blue}"
    textColor: "{colors.ink}"
  find-hit-current:
    backgroundColor: "{colors.link-blue}"
    textColor: "#FFFFFF"
---

# Design System: MD Viewer

The frontmatter holds the default theme, Board. `Packages/MDViewerKit/Sources/MDViewerKit/Themes/Resources/tokens.json` holds every value for all four themes in both appearances and is what the app is built from. `docs/design/spec.md` describes each surface and state.

## Overview

**Creative North Star: "The Paste-up Board"**

Before pages were made on screens, they were pasted up on white board. Notes were written straight onto the board in a pale blue that the printer's camera could not see. The person at the board saw text and notes together. The reader only ever saw the text.

MD Viewer works the same way. The document is ink. Everything that belongs to the act of editing is blue: Markdown marks, the caret, the selection, find hits. Click a sentence and its blue marks appear around it with the page unmoved. Leave, and they are gone. Print or export to PDF, and there is no blue at all.

The board is cool white, not cream. The dark appearance is the same board under a lamp: graphite, pale ink, the same blue made lighter. The window around the page is plain macOS.

**Key Characteristics:**

- One column of text and almost no interface
- One blue with one meaning
- Marks hang in the margin, so text keeps its left edge
- Blocks reserve the room their source needs, so the page keeps its height
- Native controls everywhere outside the page

## Colors

Blue-black ink on a cool white board, with one blue in two strengths: pale for fields, deep for marks.

### Primary

- **Mark Blue** (#1A7199, dark #6DBADA): Markdown marks in the active block, and ticked checkboxes.
- **Link Blue** (#0E628A, dark #8ACBE5): Link text, always underlined, and the current find hit.
- **Caret Blue** (#1487B8, dark #5CC1EA): The caret and the focus ring on page elements.
- **Non-photo Blue** (#C2E5F3, dark #25495A): Selection and find hits. A field behind text, never text.

### Neutral

- **Board White** (#FCFDFE, dark #1A1E22): The page, title bar and bars.
- **Ink** (#1B2126, dark #DBE1E5): Body text. Headings are one step stronger (#12171B, dark #F0F3F5).
- **Secondary Ink** (#4F5B65, dark #A6B2BB): Quotes, list markers, finished tasks, level six headings.
- **Code Ground** (#F1F5F8, dark #22272C): Code blocks and placeholders.
- **Hairline** (#CBD5DB, dark #3A434B): Rules and table lines.

Syntax colours are rust, green, ochre, plum and teal. None of them is the mark blue.

### Named Rules

**The Blue Does Not Print Rule.** If it is blue, it is live on screen and absent from paper. Nothing decorative is blue.

**The Second Signal Rule.** Colour never works alone. Links are underlined, the current find hit inverts, alerts have an icon and a word, and changed lines in a diff keep their plus or minus.

## Typography

**Display and Body Font:** SF Pro
**Code Font:** SF Mono

One family does everything on the page. Size and weight make the hierarchy. The other themes change the face: Charter in Galley, Avenir Next in Pad, SF Pro at a larger size in Plate.

### Hierarchy

- **Display** (700, 32/40): Level one heading.
- **Headline** (600, 24/32): Level two heading.
- **Title** (600, 20/28): Level three heading.
- **Body** (400, 17/27, 580 pt column, about 72 characters): Text, lists and quotes. Level four headings use the same size at 600.
- **Code** (400, 13/22): Code blocks and source rows.
- **Label** (500, 11/22): The language name in a code block.

### Named Rules

**The Same Metrics Rule.** A block uses the same font, size and line height whether it is rendered or raw. Tables, images, math and diagrams show their source in the code face, inside space already reserved for it where that is possible.

## Layout

A single centred column, 580 pt wide, with at least 72 pt on each side. The side margin holds hanging marks, so it never closes. The first line starts 60 pt below the toolbar, which leaves room for one bar to slide over the page without covering text.

Spacing is tight inside a group and open between groups: 6 pt between list items, 16 pt between paragraphs, 40 pt above a level two heading and 12 pt below it.

Code blocks extend 20 pt past the column on both sides so that code and prose share a left edge. Tables have no outer padding for the same reason.

### Named Rules

**The Hanging Marks Rule.** Marks at the start of a line sit to the left of the text, never in front of it.

**The Still Page Rule.** The line under the pointer stays where it is. If a block grows, everything else gives way around that line, with no animation.

## Elevation & Depth

The page is flat. It has no shadows, and depth is one tonal step: the code ground against the board. Shadows and glass exist only where macOS draws them, on the window, toolbar buttons, sidebar, menus and popovers.

## Shapes

Corners are 8 pt on code blocks and placeholders, and 4 pt on inline code, checkboxes and images. Lines are 1 pt, except the rule under a table header (1.5 pt) and the line beside a quote (2 pt). Dashed borders mean something is missing.

## Components

### Active block

No box and no tint. The marks and the caret are the only sign. A code block is the exception: its ground gains a 1 pt blue border, because its fences alone are easy to miss.

### Code block

Code ground, 8 pt corners. The first and last rows hold the language label when rendered and the fences when active, so its height never changes. A copy button appears on hover and on keyboard focus.

### Table

Header rule, thin row rules, no vertical lines and no fill. Numbers use tabular figures.

### Task checkbox

15 pt, 4 pt corners. Empty has a 1.5 pt border. Ticked is filled with a tick. Finished text turns to secondary ink and is not struck through.

### Placeholder

72 pt high, dashed border, icon, one line saying what is missing and one saying where it should be. It has a button only when there is something the reader can do.

### Bars

Find, file changes and permission requests share one 44 pt bar under the toolbar. It slides over the page.

### Sidebars, toolbar, menus and popovers

Standard macOS controls and materials, tinted by the system accent colour rather than the theme.

## Do's and Don'ts

### Do:

- **Do** keep blue for marks, links, caret, selection and find hits.
- **Do** hang marks at the start of a line in the left margin.
- **Do** reserve room for source inside the rendered block.
- **Do** check every new colour pair in all four themes and both appearances: 4.5:1 for text, 3:1 for controls and graphics.
- **Do** use native controls for anything outside the page.

### Don't:

- **Don't** animate typing, caret movement or the reveal.
- **Don't** put a box, card or tint around the active block.
- **Don't** add a status bar, word count or formatting toolbar to the window.
- **Don't** use cream paper, gradients, glows or shadows on the page.
- **Don't** set prose or headings in the code face.
