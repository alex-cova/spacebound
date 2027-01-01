import Foundation

/// What a build keeps of its searches, for one that changed only method bodies.
public struct ReachabilitySnapshotContents: Equatable {
    public struct Call: Equatable {
        /// Of everything that the search was given.
        public var key: String
        /// The classes that it loaded.
        public var loaded: [String]
        /// See `ReachabilitySession.searchedArgumentKeys`.
        public var searched: [String]
        /// See `ReadCalls`.
        public var read: [String]
        /// See `ReachabilitySession.scansForThreadPool`.
        public var usesThreadPool: Bool
        /// See `encodeReachabilityResult`.
        public var result: [UInt8]

        public init(
            key: String, loaded: [String], searched: [String], read: [String], usesThreadPool: Bool,
            result: [UInt8]
        ) {
            self.key = key
            self.loaded = loaded
            self.searched = searched
            self.read = read
            self.usesThreadPool = usesThreadPool
            self.result = result
        }
    }

    /// What each class of the inputs is, by name.
    public var identities: [String: String]
    /// The class files of the application, which an edit is compared with.
    public var classes: [String: Data]
    /// The searches of the build, in their order.
    public var calls: [Call]

    public init(identities: [String: String] = [:], classes: [String: Data] = [:], calls: [Call] = []) {
        self.identities = identities
        self.classes = classes
        self.calls = calls
    }

    public func encoded() -> [UInt8] {
        var writer = SummaryWriter()
        writer.u32(2)
        writer.u32(UInt32(identities.count))
        for name in identities.keys.sorted() {
            writer.string(name)
            writer.string(identities[name]!)
        }
        writer.u32(UInt32(classes.count))
        for name in classes.keys.sorted() {
            writer.string(name)
            writer.u32(UInt32(classes[name]!.count))
            writer.bytes += classes[name]!
        }
        writer.u32(UInt32(calls.count))
        for call in calls {
            writer.string(call.key)
            writer.strings(call.loaded)
            writer.strings(call.searched)
            writer.strings(call.read)
            writer.bool(call.usesThreadPool)
            writer.u32(UInt32(call.result.count))
            writer.bytes += call.result
        }
        return writer.bytes
    }

    /// Nil for bytes that `encoded` did not make.
    public init?(bytes: [UInt8]) {
        var reader = SummaryReader(bytes: bytes, start: 0, end: bytes.count)
        func size() -> Int? {
            guard let count = reader.u32(), Int(count) <= reader.remaining else { return nil }
            return Int(count)
        }
        func blob() -> ArraySlice<UInt8>? {
            guard let count = size() else { return nil }
            defer { reader.position += count }
            return bytes[reader.position ..< reader.position + count]
        }
        guard reader.u32() == 2, let identityCount = size() else { return nil }
        self.init()
        identities.reserveCapacity(identityCount)
        for _ in 0 ..< identityCount {
            guard let name = reader.string(), let identity = reader.string() else { return nil }
            identities[name] = identity
        }
        guard let classCount = size() else { return nil }
        for _ in 0 ..< classCount {
            guard let name = reader.string(), let data = blob() else { return nil }
            classes[name] = Data(data)
        }
        guard let callCount = size() else { return nil }
        for _ in 0 ..< callCount {
            guard let key = reader.string(), let loaded = reader.strings(), let searched = reader.strings(),
                let read = reader.strings(), let usesThreadPool = reader.bool(), let result = blob()
            else { return nil }
            calls.append(Call(
                key: key, loaded: loaded, searched: searched, read: read, usesThreadPool: usesThreadPool,
                result: Array(result)))
        }
        guard reader.position == bytes.count else { return nil }
    }
}
