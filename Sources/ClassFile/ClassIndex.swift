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
            let locations = try buildIndex(path: path).locations
            func archive(_ location: ClassLocation) -> Substring {
                location.displayName.prefix(upTo: location.displayName.lastIndex(of: "!") ?? location.displayName.startIndex)
            }
            guard let place = locations[name].map(archive) else { return nil }
            return locations.filter { archive($0.value) == place }.map(\.key)
        }
        let names = try load(path: path).map { try ClassFile.parse($0.data, source: $0.name).thisClass }
        return names.contains(name) ? names : nil
    }

    public static func readBytes(location: ClassLocation) throws -> Data {
        if location.entryPath.contains("!") {
            return try readNestedBytes(jarPath: location.jarPath, entryPath: location.entryPath)
        }
        let archive = try Archive(url: URL(fileURLWithPath: location.jarPath), accessMode: .read)
        guard let entry = archive[location.entryPath] else {
            throw ClassSourceError.notFound(
                "\(location.jarPath):\(location.entryPath)")
        }
        var data = Data()
        _ = try archive.extract(entry, skipCRC32: false, consumer: { data.append($0) })
        return data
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

    /// Read a class nested inside one or more jars within `jarPath`.
    static func readNestedBytes(jarPath: String, entryPath: String) throws -> Data {
        let segments = entryPath.split(separator: "!", omittingEmptySubsequences: false)
        guard let first = segments.first else {
            throw ClassSourceError.notFound(entryPath)
        }
        let archive = try Archive(url: URL(fileURLWithPath: jarPath), accessMode: .read)
        guard let jarEntry = archive[String(first)] else {
            throw ClassSourceError.notFound("\(jarPath):\(first)")
        }
        if segments.count == 1 {
            var data = Data()
            _ = try archive.extract(jarEntry, skipCRC32: false, consumer: { data.append($0) })
            return data
        }
        var nestedData = Data()
        _ = try archive.extract(jarEntry, skipCRC32: false, consumer: { nestedData.append($0) })
        var current = try Archive(data: nestedData, accessMode: .read)
        var idx = 1
        while idx < segments.count - 1 {
            let seg = String(segments[idx])
            guard let e = current[seg] else {
                throw ClassSourceError.notFound("\(jarPath):\(entryPath)")
            }
            var nextData = Data()
            _ = try current.extract(e, skipCRC32: false, consumer: { nextData.append($0) })
            current = try Archive(data: nextData, accessMode: .read)
            idx += 1
        }
        let classSeg = String(segments[idx])
        guard let classEntry = current[classSeg] else {
            throw ClassSourceError.notFound("\(jarPath):\(entryPath)")
        }
        var data = Data()
        _ = try current.extract(classEntry, skipCRC32: false, consumer: { data.append($0) })
        return data
    }
}