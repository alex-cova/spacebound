import CSystemZlib
import Foundation

/// Why a JDK's platform classes cannot be read.
public enum PlatformError: Error, CustomStringConvertible, Sendable, Equatable {
    /// The file is not what its format says it is.
    case damaged(path: String, why: String)
    /// A format version or a compression that this compiler does not read.
    case unsupported(path: String, why: String)
    case unreadable(path: String, why: String)
    case unavailable(String)

    public var description: String {
        switch self {
        case .damaged(let path, let why): return "spacebound: the JDK runtime image \(path) is damaged: \(why)"
        case .unsupported(let path, let why): return "spacebound: cannot read the JDK runtime image \(path): \(why)"
        case .unreadable(let path, let why): return "spacebound: cannot read \(path): \(why)"
        case .unavailable(let why): return "spacebound: \(why)"
        }
    }
}

/// Reads a JDK runtime image (`lib/modules`, JEP 220), in the format that
/// `jdk.internal.jimage` of OpenJDK reads: a header of seven words, a table
/// that hashes names to slots, a table of the offsets of the locations, the
/// locations, the strings, and then the resources.
///
/// The index is read when the image is opened and resources one at a time, so
/// nothing changes afterwards and reads may run in parallel. The file is not
/// mapped: a file that shrinks while it is open is an error, not a crash.
/// Every offset and size is checked, as the file can be anything.
public final class JImage: Sendable {
    public struct Location: Sendable, Equatable {
        /// From the end of the index.
        let offset: UInt64
        /// The size in the file of a compressed resource, or zero.
        let compressed: UInt64
        public let size: UInt64
    }

    public let path: String
    private let descriptor: Int32
    private let bigEndian: Bool
    private let indexSize: UInt64
    private let strings: [UInt8]
    /// The resources by module and by path in the module, without those that
    /// only a JVM with `--enable-preview` sees.
    private let resources: [String: [String: Location]]

    private static let magic: UInt32 = 0xCAFE_DADA
    private static let compressedMagic: UInt32 = 0xCAFE_FAFA
    private static let headerSize = 28
    private static let compressedHeaderSize = 29
    /// Far more than any resource of a JDK, and little enough to allocate.
    static let largestResource: UInt64 = 1 << 27
    private static let largestIndex: UInt64 = 1 << 28

    public init(path: String) throws {
        self.path = path
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw PlatformError.unreadable(path: path, why: String(cString: strerror(errno)))
        }
        var keep = false
        defer { if !keep { close(descriptor) } }
        self.descriptor = descriptor

        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            throw PlatformError.unreadable(path: path, why: String(cString: strerror(errno)))
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw PlatformError.unreadable(path: path, why: "not a regular file")
        }
        let fileSize = UInt64(max(0, info.st_size))
        func damaged(_ why: String) -> PlatformError { .damaged(path: path, why: why) }
        guard fileSize >= UInt64(Self.headerSize) else { throw damaged("it is shorter than a header") }
        let header = try Self.read(descriptor, path: path, at: 0, count: Self.headerSize)
        let bigEndian: Bool
        if Self.word(header, 0, bigEndian: false) == Self.magic {
            bigEndian = false
        } else if Self.word(header, 0, bigEndian: true) == Self.magic {
            bigEndian = true
        } else {
            throw damaged("it does not start with the magic number of an image")
        }
        self.bigEndian = bigEndian
        func field(_ index: Int) -> UInt64 { UInt64(Self.word(header, index * 4, bigEndian: bigEndian)) }
        let major = field(1) >> 16, minor = field(1) & 0xFFFF
        guard major == 1, minor <= 1 else {
            throw PlatformError.unsupported(
                path: path, why: "it has format version \(major).\(minor), and this compiler reads 1.0 and 1.1")
        }
        let resourceCount = field(3), tableLength = field(4)
        let locationsSize = field(5), stringsSize = field(6)
        // Four 32-bit values: no sum of them overflows 64 bits.
        let indexSize = UInt64(Self.headerSize) + tableLength * 8 + locationsSize + stringsSize
        guard indexSize <= fileSize else { throw damaged("its index is longer than the file (truncated?)") }
        guard indexSize <= Self.largestIndex else { throw damaged("its index is \(indexSize) bytes") }
        guard resourceCount <= tableLength else {
            throw damaged("it has \(resourceCount) resources in a table of \(tableLength)")
        }
        self.indexSize = indexSize
        let index = try Self.read(descriptor, path: path, at: 0, count: Int(indexSize))
        let offsetsStart = Self.headerSize + Int(tableLength) * 4
        let locationsStart = offsetsStart + Int(tableLength) * 4
        let stringsStart = locationsStart + Int(locationsSize)
        let locations = index[locationsStart ..< stringsStart]
        let strings = [UInt8](index[stringsStart...])
        self.strings = strings

        var names: [UInt64: String] = [:]
        func string(_ offset: UInt64) throws -> String {
            if let known = names[offset] { return known }
            let text = try Self.string(strings, at: offset, path: path)
            names[offset] = text
            return text
        }

        // Attribute 8, the preview flags, came with format 1.1.
        let attributeCount = minor == 0 ? 8 : 9
        var found: [String: [String: Location]] = [:]
        var count: UInt64 = 0
        for slot in 0 ..< Int(tableLength) {
            let start = UInt64(Self.word(index, offsetsStart + slot * 4, bigEndian: bigEndian))
            // The first byte of the locations is reserved, so zero is an empty slot.
            if start == 0 { continue }
            guard start < locationsSize else { throw damaged("a location starts outside the locations") }
            var at = locations.startIndex + Int(start)
            var attributes = [UInt64](repeating: 0, count: 9)
            while true {
                guard at < locations.endIndex else { throw damaged("a location has no end") }
                let byte = locations[at]
                at += 1
                if byte <= 7 { break }
                let kind = Int(byte >> 3), length = Int(byte & 7) + 1
                guard kind < attributeCount else { throw damaged("a location has an unknown attribute \(kind)") }
                guard length <= locations.endIndex - at else { throw damaged("a location is cut off") }
                attributes[kind] = locations[at ..< at + length].reduce(0) { $0 << 8 | UInt64($1) }
                at += length
            }
            count += 1
            let module = try string(attributes[1])
            // The directory trees `/modules` and `/packages`.
            if module.isEmpty || module == "modules" || module == "packages" { continue }
            guard !module.contains("/") else { throw damaged("'\(module)' is no module name") }
            let parent = try string(attributes[2]), base = try string(attributes[3])
            let suffix = try string(attributes[4])
            let name = (parent.isEmpty ? "" : parent + "/") + base + (suffix.isEmpty ? "" : "." + suffix)
            let location = Location(offset: attributes[5], compressed: attributes[6], size: attributes[7])
            let stored = location.compressed != 0 ? location.compressed : location.size
            guard location.size <= Self.largestResource, stored <= Self.largestResource else {
                throw damaged("\(module)/\(name) is \(max(location.size, stored)) bytes")
            }
            let room = fileSize - indexSize
            guard location.offset <= room, stored <= room - location.offset else {
                throw damaged("\(module)/\(name) reaches past the end of the file (truncated?)")
            }
            // Flag 4: there only for `--enable-preview`.
            if attributes[8] & 4 != 0 || name.hasPrefix("META-INF/preview/") { continue }
            guard found[module, default: [:]].updateValue(location, forKey: name) == nil else {
                throw damaged("\(module)/\(name) is in it twice")
            }
        }
        // A zeroed entry of the offsets would otherwise drop a class without a word.
        guard count == resourceCount else {
            throw damaged("its header counts \(resourceCount) resources and it has \(count)")
        }
        guard found["java.base"] != nil else { throw damaged("it has no module java.base") }
        resources = found
        // A compression that cannot be read shows when the image is opened.
        if let location = found["java.base"]?["java/lang/Object.class"], location.compressed != 0 {
            _ = try Self.contents(
                of: location, "java.base/java/lang/Object.class", descriptor: descriptor, path: path,
                indexSize: indexSize, bigEndian: bigEndian, strings: strings)
        }
        keep = true
    }

    deinit { close(descriptor) }

    public var moduleNames: [String] { resources.keys.sorted() }

    public func paths(in module: String) -> [String] {
        resources[module].map { $0.keys.sorted() } ?? []
    }

    public func contains(_ path: String, in module: String) -> Bool {
        resources[module]?[path] != nil
    }

    /// The bytes of a resource, or nil if the module does not have it.
    public func read(_ resource: String, in module: String) throws -> Data? {
        guard let location = resources[module]?[resource] else { return nil }
        return try Self.contents(
            of: location, "\(module)/\(resource)", descriptor: descriptor, path: path,
            indexSize: indexSize, bigEndian: bigEndian, strings: strings)
    }

    private static func contents(
        of location: Location, _ name: String, descriptor: Int32, path: String,
        indexSize: UInt64, bigEndian: Bool, strings: [UInt8]
    ) throws -> Data {
        let stored = location.compressed != 0 ? location.compressed : location.size
        var bytes = try read(descriptor, path: path, at: indexSize + location.offset, count: Int(stored))
        if location.compressed == 0 { return Data(bytes) }
        func damaged(_ why: String) -> PlatformError { .damaged(path: path, why: "\(name): \(why)") }
        // Each step of compression has a header; the image has few.
        var steps = 0
        while bytes.count >= compressedHeaderSize, word(bytes, 0, bigEndian: bigEndian) == compressedMagic {
            steps += 1
            guard steps <= 4 else { throw damaged("it is compressed over and over") }
            let size = long(bytes, 12, bigEndian: bigEndian)
            guard size <= largestResource else { throw damaged("it expands to \(size) bytes") }
            let decompressor = try string(
                strings, at: UInt64(word(bytes, 20, bigEndian: bigEndian)), path: path)
            guard decompressor == "zip" else {
                throw PlatformError.unsupported(
                    path: path, why: "it has resources compressed with '\(decompressor)', and this compiler reads 'zip'")
            }
            guard let expanded = inflate(bytes[compressedHeaderSize...], size: Int(size)) else {
                throw damaged("its compressed bytes do not expand to the \(size) bytes it says")
            }
            bytes = expanded
        }
        guard steps > 0 else { throw damaged("it has no compression header") }
        guard UInt64(bytes.count) == location.size else {
            throw damaged("it expands to \(bytes.count) bytes, not \(location.size)")
        }
        return Data(bytes)
    }

    /// The `size` bytes that a zlib stream holds, or nil if it holds others.
    private static func inflate(_ input: ArraySlice<UInt8>, size: Int) -> [UInt8]? {
        // One byte more, to notice a stream that is longer.
        var output = [UInt8](repeating: 0, count: size + 1)
        var length = uLongf(output.count)
        let status = input.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target in
                uncompress(target.baseAddress, &length, source.baseAddress, uLong(source.count))
            }
        }
        guard status == Z_OK, length == uLongf(size) else { return nil }
        output.removeLast()
        return output
    }

    private static func read(_ descriptor: Int32, path: String, at offset: UInt64, count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        var done = 0
        while done < count {
            let got = bytes.withUnsafeMutableBytes { buffer in
                pread(descriptor, buffer.baseAddress! + done, count - done, off_t(offset) + off_t(done))
            }
            if got < 0 && errno == EINTR { continue }
            if got < 0 { throw PlatformError.unreadable(path: path, why: String(cString: strerror(errno))) }
            if got == 0 { throw PlatformError.damaged(path: path, why: "it ended early (truncated?)") }
            done += got
        }
        return bytes
    }

    private static func word(_ bytes: [UInt8], _ at: Int, bigEndian: Bool) -> UInt32 {
        let four = bytes[at ..< at + 4]
        return bigEndian
            ? four.reduce(0) { $0 << 8 | UInt32($1) }
            : four.reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func long(_ bytes: [UInt8], _ at: Int, bigEndian: Bool) -> UInt64 {
        let first = UInt64(word(bytes, at, bigEndian: bigEndian))
        let second = UInt64(word(bytes, at + 4, bigEndian: bigEndian))
        return bigEndian ? first << 32 | second : second << 32 | first
    }

    /// The string at an offset: modified UTF-8 up to a zero byte.
    private static func string(_ strings: [UInt8], at offset: UInt64, path: String) throws -> String {
        guard offset < UInt64(strings.count), let end = strings[Int(offset)...].firstIndex(of: 0) else {
            throw PlatformError.damaged(path: path, why: "a string is outside the strings")
        }
        let bytes = strings[Int(offset) ..< end]
        if bytes.allSatisfy({ $0 < 0x80 }) { return String(decoding: bytes, as: UTF8.self) }
        var units: [UInt16] = []
        var at = bytes.startIndex
        while at < bytes.endIndex {
            let first = bytes[at]
            let length = first < 0x80 ? 1 : first & 0xE0 == 0xC0 ? 2 : first & 0xF0 == 0xE0 ? 3 : 0
            guard length > 0, length <= bytes.endIndex - at,
                bytes[at + 1 ..< at + length].allSatisfy({ $0 & 0xC0 == 0x80 })
            else { throw PlatformError.damaged(path: path, why: "a string is not modified UTF-8") }
            let lead = UInt16(length == 1 ? first : length == 2 ? first & 0x1F : first & 0x0F)
            units.append(bytes[at + 1 ..< at + length].reduce(lead) { $0 << 6 | UInt16($1 & 0x3F) })
            at += length
        }
        return String(decoding: units, as: UTF16.self)
    }
}
