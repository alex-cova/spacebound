import Cache
import Foundation
import BuildSupport

/// Why a cache directory was chosen.
public enum CacheLocationSource: String, Codable, Sendable {
    /// The caller passed `--cache-dir`.
    case argument
    /// The caller set `SPACEBOUND_CACHE_DIR`.
    case environment
    /// The platform's user cache directory.
    case platform = "default"
}

/// A cache directory together with how it was chosen.
public struct CacheLocation: Equatable, Sendable {
    public var path: String
    public var source: CacheLocationSource

    public init(path: String, source: CacheLocationSource) {
        self.path = path
        self.source = source
    }
}

/// What builds put in the cache, and when old entries are removed.
public enum CacheLayout {
    /// Subdirectories that belong to the compiler. Cleaning touches nothing else.
    /// `reachability` holds persistent analysis summaries and `packs` holds
    /// cached dependency packs (`.sbmeta` archives plus manifests); `layout`
    /// holds the derived vtable and enum layout of `LayoutCache`.
    public static let categories = ["objects", "links", "builds", "module-index", "reachability", "packs", "layout"]
    /// `ObjectCache.prune` starts removing least-recently-used entries (objects,
    /// module indexes, reachability summaries and layouts) above this size.
    public static let pruneLimitBytes: Int64 = Int64(5) << 30
}

/// Files and bytes in one cache subdirectory.
public struct CacheCategoryReport: Codable, Equatable, Sendable {
    public let name: String
    public let exists: Bool
    public let files: Int
    public let bytes: Int64

    public init(name: String, exists: Bool, files: Int, bytes: Int64) {
        self.name = name
        self.exists = exists
        self.files = files
        self.bytes = bytes
    }
}

/// What `spacebound cache describe` prints, and what `describeCache` returns.
public struct CacheReport: Codable, Equatable, Sendable {
    public let path: String
    public let source: CacheLocationSource
    public let exists: Bool
    public let isDirectory: Bool
    public let readable: Bool
    public let writable: Bool
    public let creatable: Bool
    public let usable: Bool
    /// Whether the directory has the cache directory tag; see `CacheMarker`.
    public let marked: Bool
    public let totalFiles: Int
    public let totalBytes: Int64
    public let pruneLimitBytes: Int64
    public let categories: [CacheCategoryReport]

    public init(
        path: String, source: CacheLocationSource, exists: Bool, isDirectory: Bool,
        readable: Bool, writable: Bool, creatable: Bool, usable: Bool, marked: Bool = false,
        totalFiles: Int, totalBytes: Int64, pruneLimitBytes: Int64,
        categories: [CacheCategoryReport]
    ) {
        self.path = path
        self.source = source
        self.exists = exists
        self.isDirectory = isDirectory
        self.readable = readable
        self.writable = writable
        self.creatable = creatable
        self.usable = usable
        self.marked = marked
        self.totalFiles = totalFiles
        self.totalBytes = totalBytes
        self.pruneLimitBytes = pruneLimitBytes
        self.categories = categories
    }
}

/// What `cleanCache(at:dryRun:)` reports about one clean.
public struct CacheCleanResult: Codable, Equatable, Sendable {
    public let path: String
    public let source: CacheLocationSource
    public let dryRun: Bool
    public let found: Bool
    public let deleted: Bool
    public let files: Int
    public let bytes: Int64
    public let categories: [CacheCategoryReport]

    public init(
        path: String, source: CacheLocationSource, dryRun: Bool, found: Bool, deleted: Bool,
        files: Int, bytes: Int64, categories: [CacheCategoryReport]
    ) {
        self.path = path
        self.source = source
        self.dryRun = dryRun
        self.found = found
        self.deleted = deleted
        self.files = files
        self.bytes = bytes
        self.categories = categories
    }
}

/// Resolve the cache location and remember whether an option, the environment,
/// or the platform default supplied it. Does not create anything.
public func resolveCacheLocation(
    explicit: String? = nil,
    environment: [String: String] = ProcessInfo.processInfo.environment
) -> CacheLocation {
    if let explicit {
        return CacheLocation(path: explicit, source: .argument)
    }
    if let dir = environment["SPACEBOUND_CACHE_DIR"], !dir.isEmpty {
        return CacheLocation(path: dir, source: .environment)
    }
    return CacheLocation(path: platformDefaultCacheDirectory(environment: environment), source: .platform)
}

/// Where builds keep their cache unless `--cache-dir` names a directory:
/// `SPACEBOUND_CACHE_DIR`, or the user's directory for caches.
public func defaultCacheDirectory(
    environment: [String: String] = ProcessInfo.processInfo.environment
) -> String {
    resolveCacheLocation(explicit: nil, environment: environment).path
}

private func platformDefaultCacheDirectory(environment: [String: String]) -> String {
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
        writeStandardError("spacebound: warning: building without a cache: cannot create \(dir)\n")
        return nil
    }
    guard FileManager.default.isWritableFile(atPath: dir) else {
        writeStandardError("spacebound: warning: building without a cache: cannot write to \(dir)\n")
        return nil
    }
    return dir
}

/// Read-only description of a cache directory. A missing cache is not created.
public func describeCache(_ location: CacheLocation) -> CacheReport {
    let files = FileManager.default
    var isDirectory: ObjCBool = false
    let exists = files.fileExists(atPath: location.path, isDirectory: &isDirectory)
    let directory = exists && isDirectory.boolValue
    let readable = directory && files.isReadableFile(atPath: location.path)
    let writable = directory && files.isWritableFile(atPath: location.path)
    let creatable = !exists && canCreateDirectory(atPath: location.path)
    let categories = CacheLayout.categories.map { scanCacheCategory($0, at: location.path) }
    return CacheReport(
        path: location.path, source: location.source, exists: exists, isDirectory: directory,
        readable: readable, writable: writable, creatable: creatable,
        usable: (readable && writable) || creatable,
        marked: directory && CacheMarker.isMarked(location.path),
        totalFiles: categories.reduce(0) { $0 + $1.files },
        totalBytes: categories.reduce(Int64(0)) { $0 + $1.bytes },
        pruneLimitBytes: CacheLayout.pruneLimitBytes,
        categories: categories)
}

/// Remove cached compilation artifacts, or with `dryRun` only report what
/// would be removed. Files outside the compiler's categories are left alone.
/// Throws, also for a dry run, for a directory that is not a cache; see
/// `requireCacheDirectory`.
public func cleanCache(
    at location: CacheLocation, dryRun: Bool = false, force: Bool = false
) throws -> CacheCleanResult {
    let report = describeCache(location)
    let found = report.categories.contains(where: \.exists)
    if found { try requireCacheDirectory(location.path, force: force) }
    let deleted = !dryRun && found ? try cleanCache(location.path, force: force) : false
    return CacheCleanResult(
        path: location.path, source: location.source, dryRun: dryRun, found: found, deleted: deleted,
        files: report.totalFiles, bytes: report.totalBytes, categories: report.categories)
}

private func scanCacheCategory(_ name: String, at root: String) -> CacheCategoryReport {
    let files = FileManager.default
    let url = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(name)
    var isDirectory: ObjCBool = false
    guard files.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        return CacheCategoryReport(name: name, exists: false, files: 0, bytes: 0)
    }
    var count = 0
    var bytes: Int64 = 0
    if isDirectory.boolValue {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let keySet = Set(keys)
        if let enumerator = files.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        {
            for case let file as URL in enumerator {
                guard let values = try? file.resourceValues(forKeys: keySet),
                    values.isRegularFile == true, values.isSymbolicLink != true,
                    let size = values.fileSize
                else { continue }
                count += 1
                bytes += Int64(size)
            }
        }
    } else if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
        // A category path that is a file is still something a clean removes.
        count = 1
        bytes = Int64(size)
    }
    return CacheCategoryReport(name: name, exists: true, files: count, bytes: bytes)
}

/// Whether `createDirectory` could plausibly create `path`: the nearest
/// existing ancestor must be a writable directory. Read-only, like describe.
private func canCreateDirectory(atPath path: String) -> Bool {
    let files = FileManager.default
    guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
    var cursor = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    if files.fileExists(atPath: cursor.path) { return false }
    while !files.fileExists(atPath: cursor.path) {
        let parent = cursor.deletingLastPathComponent()
        if parent.path == cursor.path { return false }
        cursor = parent
    }
    var isDirectory: ObjCBool = false
    guard files.fileExists(atPath: cursor.path, isDirectory: &isDirectory), isDirectory.boolValue else {
        return false
    }
    return files.isWritableFile(atPath: cursor.path)
}

/// Throws unless `dir` is a Spacebound cache: it has the cache directory
/// tag, or holds only what builds put in a cache. `force` skips the check,
/// for a directory that the user knows is one. Writes nothing.
public func requireCacheDirectory(_ dir: String, force: Bool) throws {
    guard !force, !CacheMarker.isMarked(dir) else { return }
    let found = CacheMarker.foreignEntries(dir)
    guard !found.isEmpty else { return }
    throw BuildError.io(
        "spacebound: refusing to clean \(dir): it has no \(CacheMarker.fileName) and holds files that a "
            + "Spacebound cache does not (\(found.joined(separator: ", "))). If it is a cache, "
            + "pass --force to remove its \(CacheLayout.categories.joined(separator: ", ")) directories")
}

/// Remove what builds put in a cache directory, and the directory if nothing
/// else is in it. Returns whether there was anything. Throws for a directory
/// that is not a cache, unless `force`.
public func cleanCache(_ dir: String, force: Bool = false) throws -> Bool {
    guard !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw BuildError.io("cache directory path is empty")
    }
    guard URL(fileURLWithPath: dir).standardizedFileURL.path != "/" else {
        throw BuildError.io("refusing to clean the filesystem root")
    }
    let files = FileManager.default
    let present = CacheLayout.categories.filter { files.fileExists(atPath: dir + "/" + $0) }
    guard !present.isEmpty else { return false }
    try requireCacheDirectory(dir, force: force)
    for name in present {
        try files.removeItem(atPath: dir + "/" + name)
    }
    if let rest = try? files.contentsOfDirectory(atPath: dir),
        rest.allSatisfy({ $0 == CacheMarker.fileName || $0 == ".DS_Store" })
    {
        try files.removeItem(atPath: dir)
    }
    return true
}
