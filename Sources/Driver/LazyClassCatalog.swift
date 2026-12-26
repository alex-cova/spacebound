import Analysis
import ClassFile
import Foundation

/// Parses `.class` bytes on demand from a `ClassIndex` (jar ingest).
public final class LazyClassCatalog: @unchecked Sendable {
    private let index: ClassIndex
    private let lock = NSLock()
    private let reader = JarReader()
    private var cache: [String: ClassFile] = [:]
    private var loadOrder: [String] = []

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

    func neighbors(of name: String) -> [String]? { index.neighbors(of: name) }

    public func snapshot() -> [String: ClassFile] {
        lock.withLock { cache }
    }

    public var orderedNames: [String] {
        lock.withLock { loadOrder }
    }

    /// Load by binary name when present in the index; returns nil if unknown.
    @discardableResult
    public func load(binary name: String) throws -> ClassFile? {
        if let cached = lock.withLock({ cache[name] }) {
            return cached
        }
        guard let location = index.locations[name] else {
            return nil
        }
        let data = try lock.withLock { try reader.read(location) }
        let parsed = withoutDeadBranches(try ClassFile.parse(data, source: location.displayName))
        if parsed.minorVersion == 65535 || !acceptedMajorVersions.contains(parsed.majorVersion) {
            throw ClassFileError(
                source: location.displayName, offset: 6,
                message: "class-file version \(parsed.majorVersion).\(parsed.minorVersion) is unsupported; Java 8 (52) to 21 (65) only")
        }
        lock.withLock {
            if cache[name] == nil {
                cache[name] = parsed
                loadOrder.append(name)
            }
        }
        return lock.withLock { cache[name] }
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