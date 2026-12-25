import Foundation

/// Where builds keep their cache unless `--cache-dir` names a directory:
/// `SPACEBOUND_CACHE_DIR`, or the user's directory for caches.
public func defaultCacheDirectory(
    environment: [String: String] = ProcessInfo.processInfo.environment
) -> String {
    if let dir = environment["SPACEBOUND_CACHE_DIR"], !dir.isEmpty { return dir }
    let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
    #if os(macOS)
    return home + "/Library/Caches/spacebound"
    #else
    // The XDG specification says to ignore a relative path.
    if let caches = environment["XDG_CACHE_HOME"], caches.hasPrefix("/") { return caches + "/spacebound" }
    return home + "/.cache/spacebound"
    #endif
}

/// The directory for the cache of a build. An unusable default, such as a
/// home directory that is read-only, gives a warning and no cache, because
/// nobody asked for one.
public func cacheDirectory(explicit: String?, disabled: Bool) -> String? {
    if disabled { return nil }
    if let explicit { return explicit }
    let dir = defaultCacheDirectory()
    do {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    } catch {
        fputs("spacebound: warning: building without a cache: cannot create \(dir)\n", stderr)
        return nil
    }
    guard FileManager.default.isWritableFile(atPath: dir) else {
        fputs("spacebound: warning: building without a cache: cannot write to \(dir)\n", stderr)
        return nil
    }
    return dir
}

/// Remove what builds put in a cache directory, and the directory if nothing
/// else is in it. Returns whether there was anything.
public func cleanCache(_ dir: String) throws -> Bool {
    let files = FileManager.default
    var found = false
    for name in ["objects", "links", "builds", "verification", "module-index"] where files.fileExists(atPath: dir + "/" + name) {
        try files.removeItem(atPath: dir + "/" + name)
        found = true
    }
    if let rest = try? files.contentsOfDirectory(atPath: dir), rest.isEmpty {
        try files.removeItem(atPath: dir)
    }
    return found
}
