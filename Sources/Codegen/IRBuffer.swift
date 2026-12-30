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

    /// Drops the given byte ranges, which must not overlap.
    mutating func remove(_ ranges: [Range<Int>]) {
        var kept: [UInt8] = []
        kept.reserveCapacity(bytes.count)
        var start = 0
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            precondition(range.lowerBound >= start && range.upperBound <= bytes.count)
            kept += bytes[start ..< range.lowerBound]
            start = range.upperBound
        }
        kept += bytes[start...]
        bytes = kept
    }
}
