import Foundation

/// A folder or Markdown file in the folder sidebar.
final class FolderNode: Sendable {
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]

    let url: URL
    /// `nil` for a file.
    let children: [FolderNode]?

    var name: String { url.lastPathComponent }
    var isFolder: Bool { children != nil }

    private init(url: URL, children: [FolderNode]?) {
        self.url = url
        self.children = children
    }

    /// The Markdown files under `root` and the folders that hold some: folders first, then by name
    /// in Finder order, without hidden items. `nil` when `root` is not a folder that can be read.
    static func scan(_ root: URL) -> FolderNode? {
        var ancestors: Set<String> = []
        guard let children = children(of: root, ancestors: &ancestors) else { return nil }
        return FolderNode(url: root, children: children)
    }

    private static func children(of folder: URL, ancestors: inout Set<String>) -> [FolderNode]? {
        // Links can point back up the tree; each real folder is entered once per branch.
        let real = folder.resolvingSymlinksInPath().path
        guard ancestors.insert(real).inserted else { return nil }
        defer { ancestors.remove(real) }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: real) else { return nil }

        var folders: [FolderNode] = []
        var files: [FolderNode] = []
        for name in names where !name.hasPrefix(".") {
            if Task.isCancelled { return nil }
            // Built from `folder`, so paths under a link keep the link's name.
            var url = folder.appending(path: name, directoryHint: .notDirectory)
            guard var values = try? url.resourceValues(forKeys: Set(keys + [.isHiddenKey])), values.isHidden != true
            else { continue }
            if values.isSymbolicLink == true {
                guard let target = try? url.resolvingSymlinksInPath().resourceValues(forKeys: Set(keys))
                else { continue }
                values = target
            }
            if values.isDirectory == true {
                url = folder.appending(path: name, directoryHint: .isDirectory)
                if values.isPackage != true, let nested = children(of: url, ancestors: &ancestors), !nested.isEmpty {
                    folders.append(FolderNode(url: url, children: nested))
                }
            } else if markdownExtensions.contains(url.pathExtension.lowercased()) {
                files.append(FolderNode(url: url, children: nil))
            }
        }
        func inFinderOrder(_ a: FolderNode, _ b: FolderNode) -> Bool {
            a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return folders.sorted(by: inFinderOrder) + files.sorted(by: inFinderOrder)
    }

    /// The folders leading to `file` and the file itself, or `nil` if it is not listed.
    func path(to file: URL) -> [FolderNode]? {
        let wanted = file.standardizedFileURL.path
        for child in children ?? [] {
            let path = child.url.standardizedFileURL.path
            if child.isFolder {
                if wanted.hasPrefix(path.hasSuffix("/") ? path : path + "/"), let rest = child.path(to: file) {
                    return [child] + rest
                }
            } else if path == wanted {
                return [child]
            }
        }
        return nil
    }
}
