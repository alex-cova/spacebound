import Foundation
import Hashing
import ZIPFoundation

/// Where to read one `.class` without holding its bytes in the index.
public struct ClassLocation: Sendable, Hashable {
    public let displayName: String
    public let jarPath: String
    public let entryPath: String
    /// Identity of the archive entry's bytes (see `EntryDigests`), or empty
    /// when unknown. Used to tell unchanged classes from edited ones without
    /// decompressing the whole archive.
    public let fingerprint: String

    public init(
        displayName: String, jarPath: String, entryPath: String, fingerprint: String = ""
    ) {
        self.displayName = displayName
        self.jarPath = jarPath
        self.entryPath = entryPath
        self.fingerprint = fingerprint
    }
}

/// Binary name → location map for lazy jar loads.
public struct ClassIndex: Sendable {
    public let locations: [String: ClassLocation]

    public init(locations: [String: ClassLocation]) {
        self.locations = locations
    }

    public var count: Int { locations.count }

    /// Class names in the same physical archive as the given class. Use the
    /// already-built index for reflection roots instead of extracting every
    /// nested archive again.
    public func neighbors(of name: String) -> [String]? {
        func archive(_ location: ClassLocation) -> Substring {
            location.displayName.prefix(upTo: location.displayName.lastIndex(of: "!") ?? location.displayName.startIndex)
        }
        guard let place = locations[name].map(archive) else { return nil }
        return locations.filter { archive($0.value) == place }.map(\.key)
    }
}

extension ClassSource {
    /// Index every `.class` in a jar (including nested jars) without parsing.
    public static func buildIndex(path: String) throws -> ClassIndex {
        try buildIndex(path: path, limits: .default)
    }

    static func buildIndex(path: String, limits: ArchiveLimits) throws -> ClassIndex {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
            throw ClassSourceError.notFound(path)
        }
        guard path.hasSuffix(".jar") || path.hasSuffix(".zip") else {
            throw ClassSourceError.unsupported(path)
        }
        let archive = try InputArchive.open(url: URL(fileURLWithPath: path), location: path)
        var locations: [String: ClassLocation] = [:]
        let budget = ArchiveBudget(limits: limits)
        let bytes = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        try indexArchive(
            archive, digests: EntryDigests(bytes), jarPath: path, prefix: path + "!", archiveLocation: path, depth: 0,
            into: &locations, budget: budget)
        return ClassIndex(locations: locations)
    }

    /// Names of the classes in the same directory or archive as a class. Nil
    /// if the input does not hold that class.
    public static func neighbors(of name: String, inInput path: String) throws -> [String]? {
        if path.hasSuffix(".jar") || path.hasSuffix(".zip") {
            return try buildIndex(path: path).neighbors(of: name)
        }
        let names = try load(path: path).map { try ClassFile.parse($0.data, source: $0.name).thisClass }
        return names.contains(name) ? names : nil
    }

    static func binaryName(fromEntryPath path: String) -> String {
        var p = path
        if p.hasPrefix("BOOT-INF/classes/") {
            p = String(p.dropFirst("BOOT-INF/classes/".count))
        }
        if p.hasSuffix(".class") {
            p = String(p.dropLast(".class".count))
        }
        return p
    }

    /// The Java release that a program is built for. It selects the files of
    /// a jar with some for later releases. A build binds it to the release of
    /// its JDK; jars are only listed on the thread of the build.
    @TaskLocal public static var release = 21

    /// The entries of a multi-release jar that stand in for another name, by
    /// that name: of the releases up to `release`, the latest. `named` gives
    /// the path below `META-INF/versions/<release>/` of an entry.
    static func versionedEntries(
        of archive: Archive, location: String, budget: ArchiveBudget?,
        named: (Entry) -> String? = { $0.path }
    ) throws -> [String: Entry] {
        let versions = "META-INF/versions/"
        var found: [String: (release: Int, entry: Entry)] = [:]
        var isMultiRelease: Bool?
        for entry in archive {
            guard let path = named(entry), path.hasPrefix(versions) else { continue }
            let rest = path.dropFirst(versions.count)
            guard let slash = rest.firstIndex(of: "/"), let version = Int(rest[..<slash]),
                version >= 9, version <= release
            else { continue }
            if isMultiRelease == nil {
                isMultiRelease = try manifest(
                    of: archive, location: location, budget: budget)["Multi-Release"]?.lowercased() == "true"
            }
            guard isMultiRelease == true else { return [:] }
            let name = String(rest[rest.index(after: slash)...])
            if !name.isEmpty, version > found[name]?.release ?? 0 { found[name] = (version, entry) }
        }
        return found.mapValues(\.entry)
    }

    /// The class files of a jar and the names of their classes. A jar whose
    /// manifest says `Multi-Release: true` has classes for later releases
    /// under `META-INF/versions`. Module descriptors are no classes.
    static func classEntries(
        of archive: Archive, location: String, budget: ArchiveBudget? = nil
    ) throws -> [(name: String, entry: Entry)] {
        var found: [(name: String, entry: Entry)] = []
        for entry in archive where entry.path.hasSuffix(".class") {
            let name = binaryName(fromEntryPath: entry.path)
            guard !name.isEmpty, name != "module-info", !name.hasSuffix("/module-info"),
                !name.hasPrefix("META-INF/versions/")
            else { continue }
            found.append((name, entry))
        }
        var versioned = try versionedEntries(of: archive, location: location, budget: budget) {
            $0.path.hasSuffix(".class") ? binaryName(fromEntryPath: $0.path) : nil
        }.filter { $0.key != "module-info" && !$0.key.hasSuffix("/module-info") }
        for index in found.indices {
            if let newer = versioned.removeValue(forKey: found[index].name) { found[index].entry = newer }
        }
        return found + versioned.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// The main attributes of a jar's manifest.
    public static func manifest(of archive: Archive) throws -> [String: String] {
        guard let entry = archive["META-INF/MANIFEST.MF"] else { return [:] }
        var data = Data()
        _ = try archive.extract(entry, consumer: { data.append($0) })
        return JarManifest(data).main
    }

    private static func manifest(
        of archive: Archive, location: String, budget: ArchiveBudget? = nil
    ) throws -> [String: String] {
        guard let entry = archive["META-INF/MANIFEST.MF"] else { return [:] }
        let data = try InputArchive.extract(archive, entry, from: location, budget: budget)
        return JarManifest(data).main
    }

    private static func fingerprint(
        of entry: Entry, in archive: Archive, digests: EntryDigests, location: String, budget: ArchiveBudget
    ) throws -> String {
        if let digest = digests.digest(of: entry.path) { return digest }
        var digest = Hashing.SHA256.Digest()
        let data = try InputArchive.extract(archive, entry, from: location, budget: budget)
        data.withUnsafeBytes { digest.update($0) }
        return "inflated:" + digest.finalize()
    }

    static func indexArchive(
        _ archive: Archive, digests: EntryDigests, jarPath: String, prefix: String, archiveLocation: String,
        depth: Int, into locations: inout [String: ClassLocation], budget: ArchiveBudget
    ) throws {
        for (binary, entry) in try classEntries(
            of: archive, location: archiveLocation, budget: budget)
        where locations[binary] == nil {
            let fingerprint = try fingerprint(
                of: entry, in: archive, digests: digests, location: archiveLocation, budget: budget)
            locations[binary] = ClassLocation(
                displayName: prefix + entry.path,
                jarPath: jarPath,
                entryPath: entry.path, fingerprint: fingerprint)
        }
        for entry in archive where entry.path.hasSuffix(".jar") || entry.path.hasSuffix(".zip") {
            let nestedLocation = prefix + entry.path
            try budget.checkDepth(depth + 1, next: nestedLocation)
            try budget.noteNestedArchive(location: nestedLocation)
            let data = try InputArchive.extract(
                archive, entry, from: archiveLocation, budget: budget)
            let nested = try InputArchive.open(data: data, location: nestedLocation)
            try indexNestedArchive(
                nested, digests: EntryDigests(data), outerJarPath: jarPath, nestedEntryPath: entry.path,
                displayPrefix: prefix + entry.path + "!", archiveLocation: nestedLocation,
                depth: depth + 1, into: &locations, budget: budget)
        }
    }

    /// Classes inside a nested jar share the outer file on disk; entry paths
    /// are recorded relative to that outer archive.
    static func indexNestedArchive(
        _ nested: Archive, digests: EntryDigests, outerJarPath: String, nestedEntryPath: String,
        displayPrefix: String, archiveLocation: String, depth: Int,
        into locations: inout [String: ClassLocation], budget: ArchiveBudget
    ) throws {
        for (binary, entry) in try classEntries(
            of: nested, location: archiveLocation, budget: budget)
        where locations[binary] == nil {
            let fingerprint = try fingerprint(
                of: entry, in: nested, digests: digests, location: archiveLocation, budget: budget)
            locations[binary] = ClassLocation(
                displayName: displayPrefix + entry.path,
                jarPath: outerJarPath,
                entryPath: nestedEntryPath + "!" + entry.path,
                fingerprint: fingerprint)
        }
        for entry in nested where entry.path.hasSuffix(".jar") || entry.path.hasSuffix(".zip") {
            let innerLocation = archiveLocation + "!" + entry.path
            try budget.checkDepth(depth + 1, next: innerLocation)
            try budget.noteNestedArchive(location: innerLocation)
            let data = try InputArchive.extract(
                nested, entry, from: archiveLocation, budget: budget)
            let inner = try InputArchive.open(data: data, location: innerLocation)
            try indexNestedArchive(
                inner, digests: EntryDigests(data), outerJarPath: outerJarPath,
                nestedEntryPath: nestedEntryPath + "!" + entry.path,
                displayPrefix: displayPrefix + entry.path + "!",
                archiveLocation: innerLocation, depth: depth + 1, into: &locations,
                budget: budget)
        }
    }
}

/// Reads classes from jars, and keeps those open: finding an entry in a zip
/// file reads its whole directory, and a nested jar has to be unpacked first.
/// Not safe to use from two threads.
public final class JarReader {
    private struct OpenJar {
        let archive: Archive
        let entries: [String: Entry]
    }

    /// By path, with `!` before the path of a nested jar.
    private var jars: [String: OpenJar] = [:]

    public init() {}

    // Borrow archives already opened for lazy class ingest. Do not retain
    // additional archives just for an inventory/resource walk.
    func cachedArchive(path: String, nested: [String]) -> Archive? {
        jars[([path] + nested).joined(separator: "!")]?.archive
    }

    public func resources(
        path: String, root: String, directory: String = "", suffixes: [String] = [""],
        includeClassBytes: Set<String>? = nil
    ) throws -> [Resource] {
        try ClassSource.resources(
            path: path, root: root, directory: directory, suffixes: suffixes,
            includeClassBytes: includeClassBytes, reader: self)
    }

    public func read(_ location: ClassLocation) throws -> Data {
        let budget = ArchiveBudget(limits: .default)
        guard let bang = location.entryPath.lastIndex(of: "!") else {
            return try read(
                location.entryPath, inJar: location.jarPath, nested: [], budget: budget)
        }
        let nested = location.entryPath[..<bang].split(separator: "!", omittingEmptySubsequences: false).map(String.init)
        return try read(
            String(location.entryPath[location.entryPath.index(after: bang)...]),
            inJar: location.jarPath, nested: nested, budget: budget)
    }

    private func read(
        _ path: String, inJar jarPath: String, nested: [String], budget: ArchiveBudget
    ) throws -> Data {
        let jar = try open(jarPath, nested: nested, budget: budget)
        guard let entry = jar.entries[path] else {
            throw ClassSourceError.notFound((["\(jarPath):"] + nested.map { $0 + "!" } + [path]).joined())
        }
        return try InputArchive.extract(
            jar.archive, entry, from: ([jarPath] + nested).joined(separator: "!"), budget: budget)
    }

    private func open(_ jarPath: String, nested: [String], budget: ArchiveBudget) throws -> OpenJar {
        let key = ([jarPath] + nested).joined(separator: "!")
        if let jar = jars[key] { return jar }
        let archive: Archive
        if let last = nested.last {
            try budget.checkDepth(nested.count, next: key)
            try budget.noteNestedArchive(location: key)
            archive = try InputArchive.open(
                data: try read(
                    last, inJar: jarPath, nested: Array(nested.dropLast()), budget: budget),
                location: key)
        } else {
            archive = try InputArchive.open(url: URL(fileURLWithPath: jarPath), location: jarPath)
        }
        // The first of two entries with one name counts, as in the index.
        let jar = OpenJar(
            archive: archive,
            entries: Dictionary(archive.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first }))
        jars[key] = jar
        return jar
    }
}
