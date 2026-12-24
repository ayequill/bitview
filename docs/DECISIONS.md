# Decisions

One line each: decision, why, and the cost if it is wrong. These win over older notes and briefs.

- **Engine:** Quoin (MIT) at `743a692a54a41c33361ba1e72e1355ad5e56cb48`, vendored in `Packages/Quoin` and patched. It covers most of the feature list natively. Cost if wrong: the editor and page rendering are redone on another engine.
- **Typing cost:** a keystroke parses and renders only the block being edited. A full parse runs off the main thread after a typing pause. Cost if wrong: large files feel slow to type in.
- **Saving:** `MarkdownDocument` is the only place that reads and writes the file. The engine never touches the disk. Cost if wrong: two writers can overwrite each other.
- **Math font:** the system's STIX Two Math. No fonts are bundled, because the engine's own are not MIT, BSD or Apache. Cost if wrong: formulas need a font licence decision.
- **Dependencies:** exact versions only.
- **Speed limits:** measured in `scripts/verify.sh`. Numbers taken while the machine is under heavy load are reported, not used to decide anything.
- **Design tokens:** one copy, in `Packages/BitViewKit/Sources/BitViewKit/Themes/Resources/tokens.json`.
- **Math macros:** removed. `\def` and `\newcommand` show as source, because a few bytes could expand into unbounded work and three limits on it were bypassed; nothing promised them. Cost if wrong: a document that defines macros shows those formulas as source.
