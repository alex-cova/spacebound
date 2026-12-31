import Foundation
import ZIPFoundation

/// Bytes of one class file read from `jmods/java.base.jmod`.
public struct JmodClassBytes: Sendable {
    public var binaryName: String
    public var entry: String
    public var data: Data
}

public enum JmodError: Error, CustomStringConvertible, Sendable {
    case missingJmod(String)
    case badJmod(String)
    case missingClass(binaryName: String, jmod: String)
    case unreadable(String, String)

    public var description: String {
        switch self {
        case .missingJmod(let path):
            return "spacebound: --jdk did not contain \(path) (some JDKs are jlink runtimes without jmods)"
        case .badJmod(let path):
            return "spacebound: --jdk jmod is not a jmod or zip: \(path)"
        case .missingClass(let name, let jmod):
            return "spacebound: --jdk did not contain admitted class \(name) (looked in \(jmod))"
        case .unreadable(let path, let why):
            return "spacebound: cannot read \(path): \(why)"
        }
    }
}

/// Load admitted classes from a JDK's `java.base` module. Jmods are a
/// 4-byte header (`JM` plus a version) followed by a zip archive; a bare
/// zip is accepted too.

/// Shared immutable caches for jmod payloads and already extracted classes.
/// JDK admission calls `loadJavaBase` several times as superclasses are found;
/// rereading and rescanning the module file each time is unnecessary.
private final class JmodCache: @unchecked Sendable {
    private let lock = NSLock()
    private var payloads: [String: (identity: String, payload: Data)] = [:]
    private var classes: [String: (identity: String, data: Data)] = [:]

    func payload(path: String, identity: String, load: () throws -> Data) throws -> Data {
        lock.lock()
        if let hit = payloads[path], hit.identity == identity {
            lock.unlock()
            return hit.payload
        }
        lock.unlock()
        let data = try load()
        lock.lock()
        payloads[path] = (identity, data)
        lock.unlock()
        return data
    }

    func classData(key: String, identity: String, load: () throws -> Data) throws -> Data {
        lock.lock()
        if let hit = classes[key], hit.identity == identity {
            lock.unlock()
            return hit.data
        }
        lock.unlock()
        let data = try load()
        lock.lock()
        classes[key] = (identity, data)
        lock.unlock()
        return data
    }
}

public enum JmodLoader {
    private static let cache = JmodCache()
    public static let relativeJmod = "jmods/java.base.jmod"

    static func fileIdentity(_ path: String) -> String {
        var info = stat()
        guard stat(path, &info) == 0 else { return "missing" }
        #if canImport(Darwin)
        let modified = info.st_mtimespec
        #else
        let modified = info.st_mtim
        #endif
        return "\(info.st_size):\(modified.tv_sec):\(modified.tv_nsec):\(info.st_ino)"
    }

    static func cachedArchiveForIndex(path: String, url: URL) throws -> (String, Archive) {
        try cachedArchive(path: path, url: url)
    }

    private static func cachedArchive(path: String, url: URL) throws -> (String, Archive) {
        let identity = fileIdentity(path)
        let raw: Data
        do {
            raw = try cache.payload(path: path, identity: identity) {
                try Data(contentsOf: url)
            }
        } catch {
            throw JmodError.unreadable(path, "\(error)")
        }
        let payload = try zipPayload(raw, path: path)
        do {
            return (identity, try Archive(data: payload, accessMode: .read))
        } catch {
            throw JmodError.badJmod(path)
        }
    }

    static func extractCached(
        _ archive: Archive, _ entry: Entry, location: String, identity: String,
        key: String? = nil
    ) throws -> Data {
        func extract() throws -> Data {
            var data = Data()
            do {
                _ = try archive.extract(entry, skipCRC32: false, consumer: { data.append($0) })
                return data
            } catch {
                throw JmodError.unreadable(location, "\(error)")
            }
        }
        guard let key else { return try extract() }
        return try cache.classData(key: key, identity: identity, load: extract)
    }

    public static func loadJavaBase(javaHome: String, binaryNames: [String]) throws -> (
        jmodPath: String, classes: [JmodClassBytes]
    ) {
        let jmodURL = URL(fileURLWithPath: javaHome).appendingPathComponent(relativeJmod)
        let jmodPath = jmodURL.path
        guard FileManager.default.fileExists(atPath: jmodPath) else {
            throw JmodError.missingJmod(relativeJmod)
        }
        let (identity, archive) = try cachedArchive(path: jmodPath, url: jmodURL)
        var wanted: [String] = []
        var seen = Set<String>()
        for name in binaryNames where seen.insert(name).inserted {
            wanted.append(name)
        }
        let wantedSet = Set(wanted)
        var found: [String: JmodClassBytes] = [:]
        for entry in archive {
            let path = entry.path
            guard path.hasPrefix("classes/"), path.hasSuffix(".class") else { continue }
            let binary = String(path.dropFirst("classes/".count).dropLast(".class".count))
            guard wantedSet.contains(binary), found[binary] == nil else { continue }
            let data = try extractCached(
                archive, entry, location: path, identity: identity,
                key: jmodPath + "!" + path)
            found[binary] = JmodClassBytes(binaryName: binary, entry: path, data: data)
        }
        var classes: [JmodClassBytes] = []
        for name in wanted {
            guard let item = found[name] else {
                throw JmodError.missingClass(binaryName: name, jmod: relativeJmod)
            }
            classes.append(item)
        }
        return (jmodPath, classes)
    }

    /// Every `*.jmod` under `javaHome/jmods`, sorted by module name.
    public static func jmodModules(javaHome: String) throws -> [(name: String, path: String)] {
        let home = URL(fileURLWithPath: javaHome).resolvingSymlinksInPath()
        let dir = home.appendingPathComponent("jmods")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            throw JmodError.missingJmod("jmods")
        }
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])
        } catch {
            throw JmodError.unreadable(dir.path, "\(error)")
        }
        let modules = urls.filter { $0.pathExtension == "jmod" }.map { url in
            (name: url.deletingPathExtension().lastPathComponent, path: url.path)
        }.sorted { $0.name < $1.name }
        if modules.isEmpty {
            throw JmodError.missingJmod("jmods/*.jmod")
        }
        return modules
    }

    /// Visit every `classes/**/*.class` entry in one jmod. The visitor
    /// sees the raw class bytes; parsing is the caller's job so a single
    /// unreadable class can be counted without aborting the module.
    public static func forEachClass(
        jmodPath: String, _ body: (JmodClassBytes) throws -> Void
    ) throws {
        let url = URL(fileURLWithPath: jmodPath)
        let (identity, archive) = try cachedArchive(path: jmodPath, url: url)
        for entry in archive {
            let path = entry.path
            guard path.hasPrefix("classes/"), path.hasSuffix(".class") else { continue }
            let binary = String(path.dropFirst("classes/".count).dropLast(".class".count))
            let data = try extractCached(archive, entry, location: path, identity: identity)
            try body(JmodClassBytes(binaryName: binary, entry: path, data: data))
        }
    }

    static func zipPayload(_ data: Data, path: String) throws -> Data {
        if data.count >= 2, data[data.startIndex] == 0x50, data[data.startIndex + 1] == 0x4B {
            return data
        }
        if data.count >= 6, data[data.startIndex + 4] == 0x50, data[data.startIndex + 5] == 0x4B {
            return Data(data.dropFirst(4))
        }
        throw JmodError.badJmod(path)
    }
}

/// Class files of one jmod by binary name, read one at a time.
public final class JmodClassIndex {
    private let archive: Archive
    private let entries: [String: Entry]
    private let files: [String: Entry]
    private let jmodPath: String
    private let identity: String

    /// Indexes one module of the JDK at `javaHome`.
    public init(javaHome: String, module: String = "java.base") throws {
        let relative = "jmods/\(module).jmod"
        let url = URL(fileURLWithPath: javaHome).appendingPathComponent(relative)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw JmodError.missingJmod(relative)
        }
        let (identity, archive) = try JmodLoader.cachedArchiveForIndex(path: url.path, url: url)
        self.archive = archive
        self.jmodPath = url.path
        self.identity = identity
        var entries: [String: Entry] = [:]
        var files: [String: Entry] = [:]
        for entry in archive {
            let path = entry.path
            guard path.hasPrefix("classes/"), path.hasSuffix(".class") else {
                files[path] = entry
                continue
            }
            entries[String(path.dropFirst("classes/".count).dropLast(".class".count))] = entry
        }
        self.entries = entries
        self.files = files
    }

    /// Whether the module contains this class.
    public func contains(_ binaryName: String) -> Bool {
        entries[binaryName] != nil
    }

    public var classNames: [String] { entries.keys.sorted() }

    /// The files that are not classes.
    public var filePaths: [String] { Array(files.keys) }

    /// Bytes of a file that is not a class, such as `lib/tzdb.dat`.
    public func readFile(_ path: String) throws -> [UInt8]? {
        try files[path].map { [UInt8](try extract($0)) }
    }

    /// Bytes of `binaryName`, or nil when the module does not have it.
    public func read(_ binaryName: String) throws -> JmodClassBytes? {
        guard let entry = entries[binaryName] else { return nil }
        return JmodClassBytes(binaryName: binaryName, entry: entry.path, data: try extract(entry))
    }

    private func extract(_ entry: Entry) throws -> Data {
        try JmodLoader.extractCached(
            archive, entry, location: entry.path, identity: identity,
            key: jmodPath + "!" + entry.path)
    }
}
