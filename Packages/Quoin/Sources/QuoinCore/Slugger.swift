import Foundation

/// Generates GitHub-style heading anchors: lowercase, alphanumerics and
/// hyphens kept, spaces become hyphens, duplicates get -1, -2… suffixes.
struct Slugger {
    private var seen: [String: Int] = [:]
    /// Headings with this base that came before the text being slugged.
    var earlier: (String) -> Int = { _ in 0 }

    static func base(for title: String) -> String {
        var base = ""
        for scalar in title.lowercased().unicodeScalars {
            if scalar == " " {
                base.append("-")
            } else if scalar == "-" || scalar == "_"
                || CharacterSet.alphanumerics.contains(scalar) {
                base.unicodeScalars.append(scalar)
            }
            // Other punctuation is dropped.
        }
        return base
    }

    mutating func slug(for title: String) -> String {
        let base = Self.base(for: title)
        let count = seen[base] ?? earlier(base)
        seen[base] = count + 1
        return count == 0 ? base : "\(base)-\(count)"
    }
}
