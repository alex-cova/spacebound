import Analysis
import ClassFile
import Foundation
import BuildSupport

/// A class that an input indexed but could not supply when the build needed
/// it. Its location and cause must reach the user instead of becoming a
/// generic "unloaded class" diagnostic later.
public struct ClassLoadFailure: Error, CustomStringConvertible, Sendable, Hashable {
    public let binaryName: String
    public let location: String
    public let reason: String

    public init(binaryName: String, location: String, reason: String) {
        self.binaryName = binaryName
        self.location = location
        self.reason = reason
    }

    public var description: String {
        "cannot load class \(binaryName.replacingOccurrences(of: "/", with: ".")): \(reason)"
    }
}

/// Parses `.class` bytes on demand from a `ClassIndex` (jar ingest).
public final class LazyClassCatalog: @unchecked Sendable {
    private let index: ClassIndex
    private let lock = NSLock()
    private let reader = JarReader()
    private var cache: [String: ClassFile] = [:]
    /// Parsed by `prepare`, and not yet asked for.
    private var prepared: [String: ClassFile] = [:]
    private var loadOrder: [String] = []
    private var manifests: [String: JarManifest?] = [:]
    private var failures: [String: ClassLoadFailure] = [:]

    public init(index: ClassIndex, preloaded: [String: ClassFile] = [:]) {
        self.index = index
        for (name, file) in preloaded.sorted(by: { $0.key < $1.key }) {
            cache[name] = file
            loadOrder.append(name)
        }
    }

    public var indexedCount: Int { index.count }

    public func indexedBinaryNames() -> [String] {
        index.locations.keys.sorted()
    }

    /// Cheap archive-entry identity for every indexed class.
    func indexedFingerprints() -> [String: String] {
        Dictionary(uniqueKeysWithValues: index.locations.map { ($0.key, $0.value.fingerprint) })
    }

    func indexedLocations() -> [String: ClassLocation] { index.locations }

    /// The class file of an indexed class.
    func bytes(of name: String) -> Data? {
        guard let location = index.locations[name] else { return nil }
        return lock.withLock { try? reader.read(location) }
    }

    func neighbors(of name: String) -> [String]? { index.neighbors(of: name) }

    /// Whether two classes come from the same archive (or nested jar).
    func sameArchive(_ first: String, _ second: String) -> Bool {
        guard let a = index.locations[first], let b = index.locations[second] else { return false }
        func archive(_ location: ClassLocation) -> Substring {
            location.displayName.prefix(upTo: location.displayName.lastIndex(of: "!") ?? location.displayName.startIndex)
        }
        return archive(a) == archive(b)
    }

    public func snapshot() -> [String: ClassFile] {
        lock.withLock { cache }
    }

    public var orderedNames: [String] {
        lock.withLock { loadOrder }
    }

    /// Every indexed class whose read or parse has failed, by binary name.
    public var loadFailures: [String: ClassLoadFailure] {
        lock.withLock { failures }
    }

    /// Load by binary name when present in the index; returns nil if unknown.
    @discardableResult
    public func load(binary name: String) throws -> ClassFile? {
        if let cached = lock.withLock({ cache[name] }) {
            return cached
        }
        if let failure = lock.withLock({ failures[name] }) {
            throw failure
        }
        guard let location = index.locations[name] else {
            return nil
        }
        do {
            let parsed = try lock.withLock { prepared.removeValue(forKey: name) } ?? parse(location)
            lock.withLock {
                if cache[name] == nil {
                    cache[name] = parsed
                    loadOrder.append(name)
                }
            }
            return lock.withLock { cache[name] }
        } catch {
            let failure = ClassLoadFailure(
                binaryName: name, location: location.displayName, reason: String(describing: error))
            lock.withLock {
                if failures[name] == nil { failures[name] = failure }
            }
            throw error
        }
    }

    private func parse(_ location: ClassLocation) throws -> ClassFile {
        let data = try lock.withLock { try reader.read(location) }
        let parsed = withoutDeadBranches(try ClassFile.parse(data, source: location.displayName))
        if parsed.minorVersion == 65535 || !acceptedMajorVersions.contains(parsed.majorVersion) {
            throw ClassFileError(
                source: location.displayName, offset: 6,
                message: "class-file version \(parsed.majorVersion).\(parsed.minorVersion) is unsupported; Java 1.1 (45) to 27 (71) only")
        }
        return parsed
    }

    /// Parse classes that are going to be asked for, by `jobs` threads. It
    /// changes nothing that `load` answers: a class counts as loaded when it
    /// is asked for, and one that cannot be read fails then.
    func prepare(_ names: [String], jobs: Int) {
        let wanted = lock.withLock {
            names.compactMap { name -> (String, ClassLocation)? in
                guard cache[name] == nil, prepared[name] == nil, failures[name] == nil,
                    let location = index.locations[name]
                else { return nil }
                return (name, location)
            }
        }
        let parsed = (try? parallelMap(items: wanted, width: jobs) { name, location in
            (name, try? self.parse(location))
        }) ?? []
        lock.withLock {
            for case (let name, let file?) in parsed where cache[name] == nil { prepared[name] = file }
        }
    }

    /// The manifest of the jar that holds a class. Nil for a class that is not
    /// in the index, and for a jar without one.
    func manifest(ofClass name: String) throws -> JarManifest? {
        guard let location = index.locations[name] else { return nil }
        let directory = location.entryPath.lastIndex(of: "!").map { location.entryPath[...$0] } ?? ""
        let path = directory + "META-INF/MANIFEST.MF"
        return lock.withLock {
            let key = "\(location.jarPath)!\(path)"
            if let known = manifests[key] { return known }
            let data = try? reader.read(
                ClassLocation(displayName: key, jarPath: location.jarPath, entryPath: String(path)))
            manifests[key] = .some(data.map { JarManifest($0) })
            return data.map { JarManifest($0) }
        }
    }

    func resources(
        path: String, root: String, directory: String = "", suffixes: [String] = [""],
        includeClassBytes: Set<String>? = nil
    ) throws -> [Resource] {
        try lock.withLock {
            try reader.resources(
                path: path, root: root, directory: directory, suffixes: suffixes,
                includeClassBytes: includeClassBytes)
        }
    }

    public func contains(binary name: String) -> Bool {
        index.locations[name] != nil || lock.withLock { cache[name] != nil }
    }
}
