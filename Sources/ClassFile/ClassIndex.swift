import Foundation
import ZIPFoundation

/// Where to read one `.class` without holding its bytes in the index.
public struct ClassLocation: Sendable, Hashable {
    public let displayName: String
    public let jarPath: String
    public let entryPath: String

    public init(displayName: String, jarPath: String, entryPath: String) {
        self.displayName = displayName
        self.jarPath = jarPath
        self.entryPath = entryPath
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
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
            throw ClassSourceError.notFound(path)
        }
        guard path.hasSuffix(".jar") || path.hasSuffix(".zip") else {
            throw ClassSourceError.unsupported(path)
        }
        let archive = try Archive(url: URL(fileURLWithPath: path), accessMode: .read)
        var locations: [String: ClassLocation] = [:]
        try indexArchive(
            archive, jarPath: path, prefix: path + "!", depth: 0, into: &locations)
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

    static func indexArchive(
        _ archive: Archive, jarPath: String, prefix: String, depth: Int,
        into locations: inout [String: ClassLocation]
    ) throws {
        for entry in archive {
            if entry.path.hasSuffix(".class") {
                let binary = binaryName(fromEntryPath: entry.path)
                guard !binary.isEmpty, locations[binary] == nil else { continue }
                locations[binary] = ClassLocation(
                    displayName: prefix + entry.path,
                    jarPath: jarPath,
                    entryPath: entry.path)
            } else if depth < 8, entry.path.hasSuffix(".jar") || entry.path.hasSuffix(".zip") {
                var data = Data()
                _ = try archive.extract(entry, skipCRC32: false, consumer: { data.append($0) })
                let nested = try Archive(data: data, accessMode: .read)
                try indexNestedArchive(
                    nested, outerJarPath: jarPath, nestedEntryPath: entry.path,
                    displayPrefix: prefix + entry.path + "!", depth: depth + 1,
                    into: &locations)
            }
        }
    }

    /// Classes inside a nested jar share the outer file on disk; entry paths
    /// are recorded relative to that outer archive.
    static func indexNestedArchive(
        _ nested: Archive, outerJarPath: String, nestedEntryPath: String,
        displayPrefix: String, depth: Int, into locations: inout [String: ClassLocation]
    ) throws {
        for entry in nested {
            if entry.path.hasSuffix(".class") {
                let binary = binaryName(fromEntryPath: entry.path)
                guard !binary.isEmpty, locations[binary] == nil else { continue }
                let storagePath = nestedEntryPath + "!" + entry.path
                locations[binary] = ClassLocation(
                    displayName: displayPrefix + entry.path,
                    jarPath: outerJarPath,
                    entryPath: storagePath)
            } else if depth < 8, entry.path.hasSuffix(".jar") || entry.path.hasSuffix(".zip") {
                var data = Data()
                _ = try nested.extract(entry, skipCRC32: false, consumer: { data.append($0) })
                let inner = try Archive(data: data, accessMode: .read)
                try indexNestedArchive(
                    inner, outerJarPath: outerJarPath,
                    nestedEntryPath: nestedEntryPath + "!" + entry.path,
                    displayPrefix: displayPrefix + entry.path + "!", depth: depth + 1,
                    into: &locations)
            }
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
        guard let bang = location.entryPath.lastIndex(of: "!") else {
            return try read(location.entryPath, inJar: location.jarPath, nested: [])
        }
        let nested = location.entryPath[..<bang].split(separator: "!", omittingEmptySubsequences: false).map(String.init)
        return try read(
            String(location.entryPath[location.entryPath.index(after: bang)...]), inJar: location.jarPath, nested: nested)
    }

    private func read(_ path: String, inJar jarPath: String, nested: [String]) throws -> Data {
        let jar = try open(jarPath, nested: nested)
        guard let entry = jar.entries[path] else {
            throw ClassSourceError.notFound((["\(jarPath):"] + nested.map { $0 + "!" } + [path]).joined())
        }
        var data = Data()
        _ = try jar.archive.extract(entry, skipCRC32: false, consumer: { data.append($0) })
        return data
    }

    private func open(_ jarPath: String, nested: [String]) throws -> OpenJar {
        let key = ([jarPath] + nested).joined(separator: "!")
        if let jar = jars[key] { return jar }
        let archive: Archive
        if let last = nested.last {
            archive = try Archive(
                data: try read(last, inJar: jarPath, nested: nested.dropLast()), accessMode: .read)
        } else {
            archive = try Archive(url: URL(fileURLWithPath: jarPath), accessMode: .read)
        }
        // The first of two entries with one name counts, as in the index.
        let jar = OpenJar(
            archive: archive,
            entries: Dictionary(archive.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first }))
        jars[key] = jar
        return jar
    }
}
