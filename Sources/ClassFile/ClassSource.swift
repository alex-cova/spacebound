import Foundation
import ZIPFoundation

/// One loadable class: display name plus raw bytes.
public struct ClassEntry: Sendable {
    /// `path.Classes`, `archive.jar!entry`, or plain file path.
    public let name: String
    public let data: Data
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
            let archive = try Archive(url: URL(fileURLWithPath: path), accessMode: .read)
            return try loadArchive(archive, prefix: path + "!", depth: 0)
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
        for case let url as URL in enumerator where url.path.hasSuffix(".class") {
            out.append(ClassEntry(name: url.path, data: try Data(contentsOf: url)))
        }
        return out.sorted { $0.name < $1.name }
    }

    static func loadArchive(_ archive: Archive, prefix: String, depth: Int) throws -> [ClassEntry] {
        var out: [ClassEntry] = []
        for entry in archive {
            if entry.path.hasSuffix(".class") {
                var data = Data()
                _ = try archive.extract(entry, skipCRC32: false, consumer: { data.append($0) })
                out.append(ClassEntry(name: prefix + entry.path, data: data))
            } else if depth < 8, entry.path.hasSuffix(".jar") || entry.path.hasSuffix(".zip") {
                var data = Data()
                _ = try archive.extract(entry, skipCRC32: false, consumer: { data.append($0) })
                let nested = try Archive(data: data, accessMode: .read)
                out += try loadArchive(nested, prefix: prefix + entry.path + "!", depth: depth + 1)
            }
        }
        return out.sorted { $0.name < $1.name }
    }

    /// Paths of the files that are not classes, relative to the root of the
    /// directory or archive that holds them.
    public static func resourceNames(path: String) throws -> [String] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
            throw ClassSourceError.notFound(path)
        }
        if isDir.boolValue {
            return (FileManager.default.enumerator(atPath: path)?.compactMap { $0 as? String } ?? [])
                .filter { !$0.hasSuffix(".class") }
        }
        guard path.hasSuffix(".jar") || path.hasSuffix(".zip") else { return [] }
        return try resourceNames(in: try Archive(url: URL(fileURLWithPath: path), accessMode: .read), depth: 0)
    }

    private static func resourceNames(in archive: Archive, depth: Int) throws -> [String] {
        var out: [String] = []
        for entry in archive where !entry.path.hasSuffix(".class") {
            out.append(entry.path)
            if depth < 8, entry.path.hasSuffix(".jar") || entry.path.hasSuffix(".zip") {
                var data = Data()
                _ = try archive.extract(entry, skipCRC32: false, consumer: { data.append($0) })
                out += try resourceNames(in: try Archive(data: data, accessMode: .read), depth: depth + 1)
            }
        }
        return out
    }
}
