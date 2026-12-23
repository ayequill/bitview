# MD Viewer sample

Every feature the app promises, in one document.

## Headings

### Third level

#### Fourth level

##### Fifth level

###### Sixth level

## Inline styles

**Bold**, *italic*, ***both***, ~~strikethrough~~ and `inline code`.

A [relative link](images/gradient.png), a [web link](https://example.com) and an autolink: <https://example.com/autolink>.

## Lists

- First item
- Second item
  - Nested item
    1. Nested numbered item
- Third item

1. One
2. Two
3. Three

## Tasks

- [ ] Open task
- [x] Finished task
  - [ ] Nested task

## Quote

> A blockquote with **bold** text.
>
> > A nested quote.

## Code

```swift
struct Greeting {
    let name: String

    func text() -> String {
        "Hello, \(name)!" // a comment
    }
}
```

```python
def fib(n: int) -> int:
    return n if n < 2 else fib(n - 1) + fib(n - 2)
```

```json
{ "name": "MD Viewer", "offline": true, "version": 1 }
```

```
A block without a language.
```

## Table

| Feature | Status | Notes           |
|:--------|:------:|----------------:|
| Tables  |   ✓    | left, centre, right |
| Pipes   |   ✓    | a \| b          |

## Rule

---

## Images

A local image, by relative path:

![A gradient](images/gradient.png)

A remote image, which shows a placeholder and is never fetched:

![Remote image](https://example.com/remote.png)

## Math

Inline math: $e^{i\pi} + 1 = 0$ and $\sqrt{a^2 + b^2}$.

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

$$
\sum_{k=1}^{n} k = \frac{n(n+1)}{2} \qquad
\begin{pmatrix} a & b \\ c & d \end{pmatrix}
$$

## Diagrams

### Flowchart

```mermaid
flowchart TD
    A[Open file] --> B{Markdown?}
    B -- yes --> C[Render]
    B -- no --> D[Show error]
    C --> E((Done))
```

### Sequence

```mermaid
sequenceDiagram
    participant U as User
    participant A as App
    U->>A: Double-click file
    A-->>U: Rendered page
    Note over U,A: Editing is live
```

### Class

```mermaid
classDiagram
    class Document {
        +String text
        +save() void
    }
    class MarkdownDocument
    Document <|-- MarkdownDocument
    MarkdownDocument --> "1" Window : shows
```

### State

```mermaid
stateDiagram-v2
    [*] --> Rendered
    Rendered --> Editing: caret enters block
    Editing --> Rendered: caret leaves block
    Rendered --> [*]
```

### Entity relationship

```mermaid
erDiagram
    FOLDER ||--o{ DOCUMENT : contains
    DOCUMENT ||--|{ BLOCK : has
    DOCUMENT {
        string path
        int size
    }
```

## The end

Press ⌘F and search for "needle": needle, Needle, NEEDLE.
