import Foundation
import ZIPFoundation

/// One loadable class: display name plus raw bytes.
public struct ClassEntry: Sendable {
    /// `path.Classes`, `archive.jar!entry`, or plain file path.
    public let name: String
    public let data: Data
}

/// A file or directory of an input.
public struct Resource: Sendable {
    /// The input that holds it.
    public let root: String
    public let name: String
    /// Nil for a directory.
    public let data: Data?
    /// Whether this resource is a nested jar/zip whose members are exposed
    /// under `root/name`.
    public let isArchive: Bool

    public init(root: String, name: String, data: Data?, isArchive: Bool = false) {
        self.root = root
        self.name = name
        self.data = data
        self.isArchive = isArchive
    }
}

public enum ClassSourceError: Error, CustomStringConvertible, Sendable {
    case notFound(String)
    case unsupported(String)

    public var description: String {
        switch self {
        case .notFound(let path):
            return "`\(path)` does not exist (need a .class file, directory, or .jar)"
        case .unsupported(let path):
            return "`\(path)` is not a .class file, directory, or .jar"
        }
    }
}

/// Read classes from a `.class` file, a directory tree, or a JAR
/// (including Spring Boot fat jars: nested `BOOT-INF/lib/*.jar` entries
/// are read in memory, up to a nesting depth of 8).
public enum ClassSource {
    public static func load(path: String) throws -> [ClassEntry] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
            throw ClassSourceError.notFound(path)
        }
        if isDir.boolValue {
            return try loadDirectory(path)
        }
        if path.hasSuffix(".jar") || path.hasSuffix(".zip") {
            let budget = ArchiveBudget(limits: .default)
            let archive = try InputArchive.open(url: URL(fileURLWithPath: path), location: path)
            return try loadArchive(
                archive, prefix: path + "!", archiveLocation: path, depth: 0, budget: budget)
        }
        if path.hasSuffix(".class") {
            return [ClassEntry(name: path, data: try Data(contentsOf: URL(fileURLWithPath: path)))]
        }
        throw ClassSourceError.unsupported(path)
    }

    static func loadDirectory(_ path: String) throws -> [ClassEntry] {
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: path),
            includingPropertiesForKeys: [.isRegularFileKey])
        else {
            throw ClassSourceError.notFound(path)
        }
        var out: [ClassEntry] = []
        for case let url as URL in enumerator
        where url.path.hasSuffix(".class") && url.lastPathComponent != "module-info.class" {
            out.append(ClassEntry(name: url.path, data: try Data(contentsOf: url)))
        }
        return out.sorted { $0.name < $1.name }
    }

    static func loadArchive(
        _ archive: Archive, prefix: String, archiveLocation: String, depth: Int,
        budget: ArchiveBudget
    ) throws -> [ClassEntry] {
        var out: [ClassEntry] = []
        for (_, entry) in try classEntries(of: archive, location: archiveLocation, budget: budget) {
            let data = try InputArchive.extract(
                archive, entry, from: archiveLocation, budget: budget)
            out.append(ClassEntry(name: prefix + entry.path, data: data))
        }
        for entry in archive where entry.path.hasSuffix(".jar") || entry.path.hasSuffix(".zip") {
            let nestedLocation = prefix + entry.path
            try budget.checkDepth(depth + 1, next: nestedLocation)
            try budget.noteNestedArchive(location: nestedLocation)
            let data = try InputArchive.extract(
                archive, entry, from: archiveLocation, budget: budget)
            let nested = try InputArchive.open(data: data, location: nestedLocation)
            out += try loadArchive(
                nested, prefix: prefix + entry.path + "!", archiveLocation: nestedLocation,
                depth: depth + 1, budget: budget)
        }
        return out.sorted { $0.name < $1.name }
    }

    /// The files of a directory or archive, also of the archives inside it.
    /// `root` stands for the input in their paths.
    ///
    /// With `directory`, only the files below it, and with `suffixes`, only
    /// those whose names end in one of them.
    public static func resources(
        path: String, root: String, directory: String = "", suffixes: [String] = [""],
        includeClassBytes: Set<String>? = nil
    ) throws -> [Resource] {
        try resources(
            path: path, root: root, directory: directory, suffixes: suffixes,
            includeClassBytes: includeClassBytes, reader: nil)
    }

    // A missing class payload is intentional when the caller supplies the
    // reachable binary names. Its resource name is still returned, so the
    // image can distinguish an omitted class from a nonexistent file.
    static func resources(
        path: String, root: String, directory: String, suffixes: [String],
        includeClassBytes: Set<String>?, reader: JarReader?
    ) throws -> [Resource] {
        func isIncluded(_ name: String) -> Bool {
            name.hasPrefix(directory) && suffixes.contains { name.hasSuffix($0) }
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
            throw ClassSourceError.notFound(path)
        }
        let url = URL(fileURLWithPath: path)
        if isDir.boolValue {
            let names = (FileManager.default.enumerator(atPath: path)?.compactMap { $0 as? String } ?? []).sorted()
            return try [Resource(root: root, name: "", data: nil)] + names.filter(isIncluded).map { name in
                let file = url.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                _ = FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory)
                return Resource(
                    root: root, name: name,
                    data: isDirectory.boolValue || omitClassBytes(name, including: includeClassBytes)
                        ? nil : try Data(contentsOf: file))
            }
        }
        guard path.hasSuffix(".jar") || path.hasSuffix(".zip") else { return [] }
        let archive = try reader?.cachedArchive(path: path, nested: [])
            ?? InputArchive.open(url: url, location: path)
        let budget = ArchiveBudget(limits: .default)
        return try resources(
            in: archive, root: root, isIncluded: isIncluded, depth: 0,
            path: path, nestedPath: [], includeClassBytes: includeClassBytes, reader: reader,
            budget: budget)
    }

    private static func omitClassBytes(_ name: String, including classes: Set<String>?) -> Bool {
        guard let classes, name.hasSuffix(".class") else { return false }
        return !classes.contains(String(name.dropLast(6)))
    }

    private static func resources(
        in archive: Archive, root: String, isIncluded: (String) -> Bool, depth: Int,
        path: String, nestedPath: [String], includeClassBytes: Set<String>?, reader: JarReader?,
        budget: ArchiveBudget
    ) throws -> [Resource] {
        var out: [Resource] = []
        var nested: [Resource] = []
        let archiveLocation = ([path] + nestedPath).joined(separator: "!")
        // What a name gives in a multi-release jar, also a name that only a
        // later release has. The entries below `META-INF/versions` keep their
        // own names too.
        var versioned = try versionedEntries(of: archive, location: archiveLocation, budget: budget)
            .filter { !$0.key.hasSuffix("/") && !$0.key.hasPrefix("META-INF/") }
        func appendVersioned(_ entryPath: String, _ newer: Entry) throws {
            let classes = "BOOT-INF/classes/"
            let isInClasses = entryPath.hasPrefix(classes)
            let name = isInClasses ? String(entryPath.dropFirst(classes.count)) : entryPath
            guard isIncluded(name) else { return }
            let data = omitClassBytes(name, including: includeClassBytes)
                ? nil : try InputArchive.extract(archive, newer, from: archiveLocation, budget: budget)
            out.append(Resource(root: isInClasses ? "\(root)/BOOT-INF/classes" : root, name: name, data: data))
        }
        for entry in archive {
            if let newer = versioned.removeValue(forKey: entry.path) {
                try appendVersioned(entry.path, newer)
                continue
            }
            // As the launcher of Spring Boot does.
            let classes = "BOOT-INF/classes/"
            let isInClasses = entry.path.hasPrefix(classes)
            if entry.path.hasSuffix("/") {
                if isInClasses {
                    let name = String(entry.path.dropFirst(classes.count).dropLast())
                    if !name.isEmpty {
                        out.append(Resource(root: "\(root)/BOOT-INF/classes", name: name, data: nil))
                    }
                } else {
                    out.append(Resource(root: root, name: String(entry.path.dropLast()), data: nil))
                }
                continue
            }
            let name = isInClasses ? String(entry.path.dropFirst(classes.count)) : entry.path
            let isArchive = entry.path.hasSuffix(".jar") || entry.path.hasSuffix(".zip")
            let included = isIncluded(name)
            guard isArchive || included else { continue }
            let nextLocation = ([path] + nestedPath + [entry.path]).joined(separator: "!")
            if isArchive { try budget.checkDepth(depth + 1, next: nextLocation) }
            let omitted = omitClassBytes(name, including: includeClassBytes)
            let nextNested = nestedPath + [entry.path]
            let cached = isArchive ? reader?.cachedArchive(path: path, nested: nextNested) : nil
            var data: Data? = nil
            // In a filtered scan (e.g. META-INF/services), reuse an already
            // open nested archive without decompressing the container again.
            if included && !omitted || isArchive && cached == nil {
                if isArchive && cached == nil { try budget.noteNestedArchive(location: nextLocation) }
                data = try InputArchive.extract(
                    archive, entry, from: archiveLocation, budget: budget)
            }
            if included {
                out.append(Resource(
                    root: isInClasses ? "\(root)/BOOT-INF/classes" : root, name: name,
                    data: data, isArchive: isArchive))
            }
            if isArchive {
                let inner: Archive
                if let cached { inner = cached }
                else if let data {
                    inner = try InputArchive.open(
                        data: data, location: ([path] + nextNested).joined(separator: "!"))
                } else { throw ClassSourceError.unsupported(entry.path) }
                nested += try resources(
                    in: inner, root: "\(root)/\(entry.path)", isIncluded: isIncluded, depth: depth + 1,
                    path: path, nestedPath: nextNested, includeClassBytes: includeClassBytes,
                    reader: reader, budget: budget)
            }
        }
        for (entryPath, newer) in versioned.sorted(by: { $0.key < $1.key }) {
            try appendVersioned(entryPath, newer)
        }
        return out + nested
    }
}
