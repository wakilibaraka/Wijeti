import Foundation

/// Resolves user-entered or catalog widget URLs into downloadable archive or source file targets.
public enum WidgetURLResolver {
    public enum ResolvedSource: Equatable, Sendable {
        case zipArchive([URL])
        case singleFile(URL)
    }

    private static let singleFileExtensions: Set<String> = ["jsx", "js", "coffee", "html", "htm"]

    public static func resolve(_ raw: String) -> ResolvedSource? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let url = parseURL(trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }

        if host == "github.com" || host == "www.github.com" {
            return resolveGitHub(url)
        }

        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
            return .zipArchive([url])
        }
        if singleFileExtensions.contains(ext) {
            return .singleFile(url)
        }
        return nil
    }

    private static func parseURL(_ raw: String) -> URL? {
        if let direct = URL(string: raw), direct.scheme != nil {
            return direct
        }
        if let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let url = URL(string: encoded),
           url.scheme != nil {
            return url
        }
        return nil
    }

    private static func resolveGitHub(_ url: URL) -> ResolvedSource? {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
            return .zipArchive([url])
        }

        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") {
            repo = String(repo.dropLast(4))
        }
        guard !owner.isEmpty, !repo.isEmpty else { return nil }

        // Repo root: https://github.com/<owner>/<repo>
        if parts.count == 2 {
            let mainURL = URL(string: "https://github.com/\(owner)/\(repo)/archive/refs/heads/main.zip")
            let masterURL = URL(string: "https://github.com/\(owner)/\(repo)/archive/refs/heads/master.zip")
            let candidates = [mainURL, masterURL].compactMap { $0 }
            return candidates.isEmpty ? nil : .zipArchive(candidates)
        }

        // Branch tree: https://github.com/<owner>/<repo>/tree/<branch>
        if parts.count >= 4, parts[2] == "tree" {
            let branch = parts.dropFirst(3).joined(separator: "/")
            guard !branch.isEmpty,
                  let branchZip = URL(string: "https://github.com/\(owner)/\(repo)/archive/refs/heads/\(branch).zip") else {
                return nil
            }
            return .zipArchive([branchZip])
        }

        // Blob single file: https://github.com/<owner>/<repo>/blob/<branch>/<file>
        if parts.count >= 5, parts[2] == "blob", singleFileExtensions.contains(ext) {
            let branchAndPath = parts.dropFirst(3).joined(separator: "/")
            let rawString = "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branchAndPath)"
            if let rawURL = parseURL(rawString) {
                return .singleFile(rawURL)
            }
        }

        if singleFileExtensions.contains(ext) {
            return .singleFile(url)
        }
        return nil
    }
}

/// Formats internal widget identifiers or relative file paths into readable user-facing titles.
public enum WidgetTitleFormatter {
    nonisolated(unsafe) private static var manifestTitleCache: [String: String] = [:]
    private static let manifestTitleLock = NSLock()

    public static func displayTitle(id: String, filePath: String? = nil) -> String {
        if let filePath, let title = manifestTitle(for: filePath) { return title }
        let source = (filePath?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? id
        var raw = source

        // Use the widget folder name when given a nested path like `analog-clock.widget/index.jsx`.
        let pathParts = raw.split(separator: "/").map(String.init)
        if pathParts.count >= 2 {
            let last = pathParts.last?.lowercased() ?? ""
            if last.hasPrefix("index.") {
                raw = pathParts[pathParts.count - 2]
            } else {
                raw = pathParts.last ?? raw
            }
        }

        for suffix in ["-index-jsx", "-index-js", "-index-coffee", "-index-html",
                       ".widget", ".jsx", ".js", ".coffee", ".html", ".htm", "-widget"] {
            if raw.lowercased().hasSuffix(suffix) {
                raw = String(raw.dropLast(suffix.count))
            }
        }
        if raw.lowercased().hasPrefix("katikati-") {
            raw = String(raw.dropFirst("katikati-".count))
        }

        // Insert spaces before CamelCase boundaries before splitting tokens.
        var spaced = ""
        for (i, ch) in raw.enumerated() {
            if i > 0, ch.isUppercase {
                let prev = raw[raw.index(raw.startIndex, offsetBy: i - 1)]
                if prev.isLowercase || prev.isNumber {
                    spaced.append(" ")
                }
            }
            spaced.append(ch)
        }

        let words = spaced
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .map { word -> String in
                let lower = word.lowercased()
                if lower == "cpu" || lower == "ram" || lower == "ip" || lower == "ui" || lower == "to" || lower == "do" {
                    return lower == "to" || lower == "do" ? lower.capitalized : lower.uppercased()
                }
                return lower.prefix(1).uppercased() + lower.dropFirst()
            }

        let joined = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? id : joined
    }

    /// Reads the widget's own `widget.json` title, which is the name its author chose and is
    /// better than an internal id such as `Index` or `Clock-jsx`.
    private static func manifestTitle(for filePath: String) -> String? {
        let url = URL(fileURLWithPath: filePath)
        var isDirectory: ObjCBool = false
        let folder = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
            ? url
            : url.deletingLastPathComponent()
        let manifest = folder.appendingPathComponent("widget.json").path

        manifestTitleLock.lock()
        let cached = manifestTitleCache[manifest]
        manifestTitleLock.unlock()
        if let cached { return cached.isEmpty ? nil : cached }

        var title: String?
        if let data = try? Data(contentsOf: URL(fileURLWithPath: manifest)),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let raw = object["title"] as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { title = trimmed }
        }

        manifestTitleLock.lock()
        manifestTitleCache[manifest] = title ?? ""
        manifestTitleLock.unlock()
        return title
    }
}
