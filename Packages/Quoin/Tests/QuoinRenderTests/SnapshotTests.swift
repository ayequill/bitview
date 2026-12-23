import AppKit
import MDViewerKit
import QuoinCore
import Testing
@testable import QuoinRender

/// Pictures of the real page view, written to `.scratch/render/` to be read
/// beside the mockups.
@MainActor
@Suite struct SnapshotTests {

    static let plan = """
        # Upload retry plan

        Uploads fail when the network drops, and today the worker gives up after one attempt. This plan adds retries with a cap, so a short outage no longer needs a person.

        ## How a retry works

        The worker keeps a count on each job. When a request **times out** or returns a `5xx` status, the job goes back in the queue with a delay. The [delay table](#delays) lists the exact waits.

        - [x] Store the attempt count with the job
        - [x] Add the delay before the job is queued again
        - [ ] Report jobs that use all six attempts

        ```swift
        func delay(for attempt: Int) -> Duration {
            // Doubles each time, never above five minutes.
            let base = min(300, 2 << attempt)
            return .seconds(base + Int.random(in: 0...3))
        }
        ```

        ## Delays

        | Attempt | Wait | Total elapsed |
        | ------: | ----: | ------------: |
        |       1 |  4 s |           4 s |
        |       2 |  8 s |          12 s |
        |       3 | 16 s |          28 s |
        |       6 | 128 s |         252 s |
        """

    static let text = """
        # Heading one

        ## Heading two

        ### Heading three

        #### Heading four

        ##### Heading five

        ###### Heading six

        Text can be **bold**, _italic_ or ~~struck out~~, with `code` and a [link](guide.md).

        - A bulleted item
            - A nested item

        1. A numbered item

        - [x] A finished task
        - [ ] An open task

        > A quotation keeps its own line at the left and steps in from the text.

        > [!WARNING]
        > Retries cost money on metered links.

        ---

        A note.[^1] Press <kbd>⌘F</kbd>, H<sub>2</sub>O.  
        A hard break, *nested **bold** inside italic*.

        [^1]: The footnote itself.
        """

    static let objects = """
        ---
        title: Upload retry plan
        status: draft
        ---

        $$
        t_n = \\min(t_{\\max},\\, t_0 \\cdot 2^n) + \\sum_{i=1}^{n} \\frac{j_i}{2}
        $$

        ```mermaid
        stateDiagram-v2
          Queued --> Uploading
          Uploading --> Done: ok
          Uploading --> Waiting: error
          Waiting --> Uploading: retry
          Waiting --> Failed: 6 tries
        ```

        ![A gradient](images/gradient.png)

        ```mermaid
        gitGraph
          commit
          branch retry
          commit
        ```

        ![Build status](https://img.example.com/status.svg)

        ![Queue depth](images/queue-depth.png)

        ```diff
        - let retries = 0
        + let retries = 6
        ```
        """

    private func snapshot(
        _ name: String, _ source: String, active: String? = nil, dark: Bool = false,
        id: String = "board", size: Int = 17
    ) throws {
        let theme = theme(id, dark ? .dark : .light, size: size)
        let rendered = page(source, active: active, with: renderer(theme)).page
        let view = PageView(rendered.attributed, theme: theme)
        try view.png(to: repository.appending(path: ".scratch/render/\(name)-\(dark ? "dark" : "light").png"))
    }

    @Test(arguments: [false, true])
    func writesSample(dark: Bool) throws {
        let source = try String(contentsOf: sampleFolder.appending(path: "sample.md"), encoding: .utf8)
        try snapshot("sample", source, dark: dark)
    }

    @Test(arguments: [false, true])
    func writesMockups(dark: Bool) throws {
        try snapshot("reading", Self.plan, dark: dark)
        try snapshot("editing", Self.plan, active: "The worker keeps", dark: dark)
        try snapshot("editing-code", Self.plan, active: "func delay", dark: dark)
        try snapshot("elements-text", Self.text, dark: dark)
        try snapshot("elements-objects", Self.objects, dark: dark)
    }

    @Test func writesOtherThemesAndSizes() throws {
        try snapshot("theme-galley", Self.plan, active: "The worker keeps", id: "galley")
        try snapshot("theme-pad", Self.text, id: "pad")
        try snapshot("theme-plate", Self.objects, dark: true, id: "plate")
        try snapshot("size-24", Self.text, active: "###### Heading six", size: 24)
    }

    @Test func writesEachActiveElement() throws {
        for (name, marker) in [
            ("h1", "# Heading one"), ("h6", "###### Heading six"), ("inline", "Text can be"),
            ("bullet", "A bulleted"), ("nested", "A nested item"), ("number", "A numbered"), ("task", "An open task"),
            ("quote", "A quotation"), ("alert", "Retries cost"), ("rule", "---\n"), ("break", "A note."),
            ("footnote", "The footnote itself"),
        ] {
            try snapshot("active-\(name)", Self.text, active: marker)
        }
        for (name, marker) in [
            ("front", "title:"), ("math", "t_n ="), ("diagram", "stateDiagram"), ("image", "![A gradient"),
            ("gitgraph", "gitGraph"), ("placeholder", "![Build status"), ("diff", "let retries = 0"),
        ] {
            try snapshot("active-\(name)", Self.objects, active: marker)
        }
        try snapshot("active-table", Self.plan, active: "|       1")
    }
}
