import Foundation

/// The file that marks a directory as a Spacebound cache: a cache directory
/// tag (https://bford.info/cachedir/), which backup tools also skip. Only a
/// marked directory has entries that pruning or `cache clean` may remove;
/// any other directory that `--cache-dir` names can hold the user's files.
public enum CacheMarker {
    public static let fileName = "CACHEDIR.TAG"
    static let signature = "Signature: 8a477f597d28d172789f06886806bc55"
    static let contents = signature + """

        # This file is a cache directory tag created by Spacebound.
        # For information about cache directory tags, see https://bford.info/cachedir/

        """

    /// What a Spacebound cache has at its top: the directories that builds
    /// fill, and the marker.
    public static let entries: Set<String> = [
        "objects", "links", "builds", "module-index", "reachability", "packs", "layout", fileName,
    ]

    public static func isMarked(_ root: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: root + "/" + fileName) else { return false }
        return data.starts(with: Data(signature.utf8))
    }

    /// Marks `root` unless something else is in it. A directory that does
    /// not exist yet or is empty becomes a cache, and so does one that holds
    /// only what Spacebound puts in a cache, which builds from before the
    /// marker leave. Returns whether `root` is marked.
    @discardableResult
    public static func adopt(_ root: String) -> Bool {
        if isMarked(root) { return true }
        guard foreignEntries(root).isEmpty else { return false }
        let files = FileManager.default
        do {
            try files.createDirectory(atPath: root, withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: URL(fileURLWithPath: root + "/" + fileName), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// What in `root` a Spacebound cache would not have, at most `limit`
    /// names: files and directories at the top other than its own; in
    /// `objects` anything but the fan-out directories, which are named by two
    /// hexadecimal digits; and in `builds` and `links`, which pruning empties
    /// of old files, anything but build records (`.json`) and link stamps
    /// (`.stamp`). Empty for a directory that does not exist.
    public static func foreignEntries(_ root: String, limit: Int = 5) -> [String] {
        let files = FileManager.default
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: root, isDirectory: &isDirectory) else { return [] }
        guard isDirectory.boolValue else { return [root] }
        guard let top = try? files.contentsOfDirectory(atPath: root) else { return [root] }
        var found = top.filter { !entries.contains($0) && $0 != ".DS_Store" }.sorted()
        func check(_ name: String, allows: (String, Bool) -> Bool) {
            let path = root + "/" + name
            guard files.fileExists(atPath: path, isDirectory: &isDirectory) else { return }
            guard isDirectory.boolValue else { return found.append(name) }
            for entry in ((try? files.contentsOfDirectory(atPath: path)) ?? []).sorted()
            where !entry.hasPrefix(".") {
                var isSubdirectory: ObjCBool = false
                _ = files.fileExists(atPath: path + "/" + entry, isDirectory: &isSubdirectory)
                if !allows(entry, isSubdirectory.boolValue) { found.append(name + "/" + entry) }
            }
        }
        check("objects") { name, isDirectory in
            isDirectory && name.utf8.count == 2
                && name.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        check("builds") { name, isDirectory in !isDirectory && name.hasSuffix(".json") }
        check("links") { name, isDirectory in !isDirectory && name.hasSuffix(".stamp") }
        return Array(found.prefix(limit))
    }
}
