import ClassFile
import Foundation

/// Parses `.class` bytes on demand from a `ClassIndex` (jar ingest).
public final class LazyClassCatalog: @unchecked Sendable {
    private let index: ClassIndex
    private let lock = NSLock()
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
        let data = try ClassSource.readBytes(location: location)
        let parsed = try ClassFile.parse(data, source: location.displayName)
        if parsed.minorVersion == 65535 || (parsed.majorVersion != 61 && parsed.majorVersion != 65) {
            throw ClassFileError(
                source: location.displayName, offset: 6,
                message: "class-file version \(parsed.majorVersion).\(parsed.minorVersion) is outside the Beta subset; --release 17 and 21 only")
        }
        lock.withLock {
            if cache[name] == nil {
                cache[name] = parsed
                loadOrder.append(name)
            }
        }
        return lock.withLock { cache[name] }
    }

    public func contains(binary name: String) -> Bool {
        index.locations[name] != nil || lock.withLock { cache[name] != nil }
    }
}