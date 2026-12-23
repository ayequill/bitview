# Product

<!-- impeccable:product-schema 1 -->

<!-- Written from an explicit brief without an interview. Facts marked (inferred) were not stated by the user and are open to correction. -->

## Platform

adaptive

The product is a native macOS app only. The schema has no macOS value; `adaptive` is the nearest one that is not a web page. Apple's macOS conventions apply. There is no iOS or Android build.

## Stack

Native AppKit with TextKit 2 for the page, SwiftUI allowed for surrounding interface. Minimum macOS 26.0. No web view anywhere in the app.

## Users

A software engineer who opens READMEs, plans, specs and notes, often several a day, in light and dark mode. The job: double-click a Markdown file, read it properly, fix something by clicking on it, move on.

Secondary users (inferred): other engineers who find the public repository and build it or download it. They arrive with the same job.

## Product Purpose

Previewing Markdown on a Mac has been awkward: files open as raw text, or need an editor, a plug-in or a browser. MD Viewer makes a Markdown file behave like any other document. It opens rendered, and it is editable in place.

Success means the app becomes the default handler for `.md` files and is not thought about again.

## Positioning

The page is always the finished page. Only the block holding the caret shows its Markdown, and it renders again when the caret leaves. There is no preview pane, no edit mode and no internet access.

## Operating Context

- Files arrive by double-click in Finder, from Terminal with `open`, by drag onto the Dock icon, and through Quick Look with the space bar.
- Documents live inside code repositories, so other programs (git, editors, coding agents) change them while they are open.
- Reading happens next to a code editor and a terminal, by day and by night, in both system appearances.
- Files range from a ten-line note to a long specification with tables, code blocks and diagrams.

## Capabilities and Constraints

- Renders headings, emphasis, strikethrough, inline code, links, lists, task checkboxes, blockquotes, code blocks with syntax colours, tables, rules, local images, math and Mermaid diagrams.
- An unsupported Mermaid diagram type shows its source.
- No internet access. Remote images are never fetched; a placeholder stands in for them.
- Outline sidebar and folder sidebar, both hidden by default.
- Find, focus mode, typewriter mode, PDF export, HTML export, themes, and custom themes from a hand-written file.
- Quick Look preview without editing.
- Uses only fonts that ship with macOS.
- The source file is the only store. The app never rewrites Markdown the user did not touch (inferred).

Terminology: **block** is one paragraph, heading, list item, quote, table, code block or diagram. **Active block** is the one holding the caret. **Outline** is the list of headings. **Folder** is the file list.

## Brand Commitments

- Name: MD Viewer.
- The user's words: "modern elegant and very smooth", "feel like Typora".

## Evidence on Hand

No users, testimonials, benchmarks or press exist. None may be implied. The repository will be public, so no personal data or home-directory paths appear in any example.

## Product Principles

1. The document is the interface. Anything that is not the document has to be asked for.
2. Nothing moves unless the user moved it.
3. The file belongs to the user. Never change bytes they did not edit, and never lose bytes they did.
4. Behave like a Mac document app. Standard commands, standard shortcuts, standard controls.
5. When something cannot be shown, say what it is and keep its place.

## Accessibility & Inclusion

- WCAG 2.2 AA text contrast in every built-in theme, in light and dark, measured.
- Every action works from the keyboard and is available to VoiceOver.
- Reduce Motion, Increase Contrast and Reduce Transparency are respected.
- Meaning never depends on colour alone.
