#!/bin/sh
# Writes a mixed Markdown document of at least 1 MiB. Same output every run.
# Usage: Fixtures/generate-large.sh [output]   (default: Fixtures/generated/large.md)
set -eu

out=${1:-"$(dirname "$0")/generated/large.md"}
mkdir -p "$(dirname "$out")"

# LC_ALL=C makes length() count bytes.
LC_ALL=C awk -v target=1048576 '
BEGIN {
    split("quiet river page block caret render simple modern smooth native document editor outline folder theme export", word, " ")
    for (n = 1; size < target; n++) {
        emit("## Section " n "\n\n")
        emit(sentence(n) " " sentence(n + 3) " **" pick(n + 1) "** and *" pick(n + 2) "*, ~~" pick(n + 4) "~~, `code_" n "`, [a link](https://example.com/" n "), $x_{" n "}^2$.\n\n")
        emit("### Details " n "\n\n" sentence(n + 5) " " sentence(n + 7) " Caf\303\251 \360\237\232\200.\n\n")
        kind = n % 8
        if (kind == 0) emit("- " pick(n) "\n- " pick(n + 1) "\n  - " pick(n + 2) "\n\n1. " pick(n + 3) "\n2. " pick(n + 4) "\n\n")
        if (kind == 1) emit("- [ ] " sentence(n) "\n- [x] " sentence(n + 1) "\n\n")
        if (kind == 2) emit("> " sentence(n) "\n> " sentence(n + 2) "\n\n")
        if (kind == 3) emit("```swift\nfunc value" n "() -> Int {\n    let total = " n " * 2 // doubled\n    return total\n}\n```\n\n")
        if (kind == 4) emit("| Name | Count |\n|:-----|------:|\n| " pick(n) " | " n " |\n| " pick(n + 1) " | " (n + 1) " |\n\n")
        if (kind == 5) emit("$$\n\\sum_{k=1}^{" n "} k\n$$\n\n---\n\n")
        if (kind == 6) emit("![gradient](../sample/images/gradient.png)\n\n")
        if (kind == 7 && n % 64 == 7) emit("```mermaid\nflowchart LR\n    A" n "[Start] --> B" n "{Check}\n    B" n " --> C" n "[Stop]\n```\n\n")
    }
}
function emit(text) { printf "%s", text; size += length(text) }
function pick(i) { return word[i % 16 + 1] }
function sentence(i) { return "The " pick(i) " " pick(i * 3 + 1) " keeps the " pick(i * 5 + 2) " " pick(i * 7 + 3) " in view." }
' > "$out"
