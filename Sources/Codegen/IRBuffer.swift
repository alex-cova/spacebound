/// Lines of LLVM IR as the bytes that go to Clang, each with its newline.
struct IRBuffer {
    private(set) var bytes: [UInt8] = []

    var count: Int { bytes.count }

    mutating func reserveCapacity(_ capacity: Int) { bytes.reserveCapacity(capacity) }

    mutating func append(_ line: String) {
        bytes.append(contentsOf: line.utf8)
        bytes.append(UInt8(ascii: "\n"))
    }

    /// Lines that are bytes already, the last one without its newline.
    mutating func append(lines: [UInt8]) {
        bytes.append(contentsOf: lines)
        bytes.append(UInt8(ascii: "\n"))
    }

    mutating func append(_ other: IRBuffer) {
        bytes.append(contentsOf: other.bytes)
    }
}
