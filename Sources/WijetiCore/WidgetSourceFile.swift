import Foundation

/// Finds the file a user should edit for an installed widget.
///
/// Presets ship `index.jsx`; imported widgets may keep their original `.coffee`, `.js` or `.html`
/// wrapper; a hand-built folder can use any of them. The rules live in Core so both the editor
/// action and the import path agree on what "the source" means.
public enum WidgetSourceFile {
    /// Entry candidates in the order the importer prefers them, then any single code file.
    public static let entryNames = [
        "index.jsx", "index.coffee", "index.js", "index.html", "index.htm",
    ]
    public static let codeExtensions: Set<String> = ["jsx", "coffee", "js", "html", "htm"]

    /// The entry file inside a widget folder, or `nil` when the folder has none.
    ///
    /// Falls back to the first code file in the folder sorted by name, so a widget that keeps its
    /// original file name (`clock.coffee`) is still editable.
    public static func entry(in folder: URL, fileManager: FileManager = .default) -> URL? {
        if (try? folder.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            return isEditable(folder) ? folder : nil
        }
        // The generated wrapper reads this page at runtime; editing it changes what is rendered.
        let page = folder.appendingPathComponent("page.html")
        if WidgetImporter.manifest(in: folder)?["kind"] as? String == "html",
           (try? page.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            return page
        }
        // A widget's own manifest wins: a community widget can keep its original file name.
        if let manifest = WidgetImporter.manifestEntry(in: folder),
           codeExtensions.contains((manifest as NSString).pathExtension.lowercased()),
           fileManager.fileExists(atPath: folder.appendingPathComponent(manifest).path) {
            return folder.appendingPathComponent(manifest)
        }
        for name in entryNames {
            let url = folder.appendingPathComponent(name)
            if fileManager.fileExists(atPath: url.path) { return url }
        }
        guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else { return nil }
        let candidates = names
            .filter { name in
                !name.hasPrefix(".") && codeExtensions.contains((name as NSString).pathExtension.lowercased())
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard let first = candidates.first else { return nil }
        var isDirectory: ObjCBool = false
        let url = folder.appendingPathComponent(first)
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return nil }
        return url
    }

    /// True when the file is one a user can meaningfully edit as widget source.
    public static func isEditable(_ url: URL) -> Bool {
        codeExtensions.contains(url.pathExtension.lowercased())
    }
}
