import Foundation

/// Thrown when class-file bytes are malformed. Every failure carries the
/// source (file or `jar!entry`) and the byte offset, which is what
/// milestone 3 reports for unsupported constructs.
public struct ClassFileError: Error, CustomStringConvertible, Sendable {
    public let source: String
    public let offset: Int?
    public let message: String

    public init(source: String, offset: Int?, message: String) {
        self.source = source
        self.offset = offset
        self.message = message
    }

    public var description: String {
        if let offset {
            return "\(source): offset \(offset): \(message)"
        }
        return "\(source): \(message)"
    }
}

/// Big-endian cursor over class-file bytes.
struct ByteReader {
    let bytes: [UInt8]
    var offset: Int
    let end: Int
    let source: String

    init(_ data: Data, source: String) {
        self.bytes = Array(data)
        self.offset = 0
        self.end = self.bytes.count
        self.source = source
    }

    init(bytes: [UInt8], offset: Int, end: Int, source: String) {
        self.bytes = bytes
        self.offset = offset
        self.end = end
        self.source = source
    }

    var remaining: Int { end - offset }

    mutating func readU8() throws -> UInt8 {
        guard remaining >= 1 else { throw underflow(want: 1) }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func readU16() throws -> UInt16 {
        guard remaining >= 2 else { throw underflow(want: 2) }
        defer { offset += 2 }
        return (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    mutating func readU32() throws -> UInt32 {
        guard remaining >= 4 else { throw underflow(want: 4) }
        defer { offset += 4 }
        return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    mutating func readI32() throws -> Int32 {
        Int32(bitPattern: try readU32())
    }

    mutating func readBytes(_ count: Int) throws -> [UInt8] {
        guard remaining >= count else { throw underflow(want: count) }
        defer { offset += count }
        return Array(bytes[offset ..< offset + count])
    }

    mutating func subreader(length: Int) throws -> ByteReader {
        guard remaining >= length else { throw underflow(want: length) }
        defer { offset += length }
        return ByteReader(bytes: bytes, offset: offset, end: offset + length, source: source)
    }

    func underflow(want: Int) -> ClassFileError {
        ClassFileError(
            source: source, offset: offset,
            message: "truncated class file (need \(want) bytes, have \(remaining))")
    }
}
