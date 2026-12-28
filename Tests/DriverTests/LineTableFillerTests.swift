import Foundation
import Testing

@testable import Driver

@Suite("Lines of calls")
struct LineTableFillerTests {
    /// The header that Clang writes, and then the opcodes.
    private func program(_ opcodes: [UInt8], step: UInt8 = 1) -> [UInt8] {
        let lengths: [UInt8] = [0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1]
        var header: [UInt8] = [step, 1, 1, UInt8(bitPattern: -5), 14, 13]
        header += lengths
        header += [0, 0]
        var rest: [UInt8] = [4, 0]
        rest += word(header.count)
        rest += header
        rest += opcodes
        return word(rest.count) + rest
    }

    private func word(_ value: Int) -> [UInt8] {
        withUnsafeBytes(of: UInt32(value).littleEndian) { Array($0) }
    }

    private func leb(_ value: Int) -> [UInt8] {
        var out: [UInt8] = []
        var rest = value
        while rest >= 0x40 {
            out.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        return out + [UInt8(rest)]
    }

    private func methods(_ bytes: [UInt8]) -> [LineTableFiller.Method] {
        bytes.withUnsafeBytes { raw in
            var program = LineProgram(bytes: raw)
            return program?.methods() ?? []
        }
    }

    private let start: [UInt8] = [0, 9, 2, 0, 0, 0, 0, 0, 0, 0, 0]
    private let end: [UInt8] = [0, 1, 1]

    @Test("A method has the rows between its start and the next one's")
    func reads() {
        let first = LineProgram.firstMethod
        var opcodes = start
        // Method 0 at 0.
        opcodes += [3]
        opcodes += leb(first - 1)
        opcodes += [1]
        // Line 12 at 4.
        let back = UInt8(truncatingIfNeeded: 12 - first) | 0x80
        opcodes += [2, 4, 3, back, 0x80, 0x80, 0x78, 1]
        // 3 further, 2 lines down.
        let special: UInt8 = 13 + 14 * 3 + 5 + 2
        opcodes += [special]
        // Method 1 at 16.
        opcodes += [2, 9, 3]
        opcodes += leb(first + 1 - 14)
        opcodes += [1, 2, 16]
        opcodes += end
        let table = methods(program(opcodes))
        #expect(table.count == 2)
        #expect(table.first == .init(number: 0, rows: [(4, 12), (7, 14)], size: 16))
        #expect(table.last == .init(number: 1, rows: [], size: 16))
    }

    @Test("The rows of a method end where the runtime expects")
    func encodes() {
        let table = LineTableFiller.encode([
            .init(number: 1, rows: [(4, 12), (300, 11)], size: 310),
            .init(number: 0, rows: [(0, 200)], size: 5),
        ])
        let index: [UInt8] = [22, 5, 16, 310].flatMap { word($0) }
        #expect(Array(table[0..<16]) == index)
        #expect(Array(table[16..<22]) == [5, 12, 0xA9, 0x02, 0x7F, 0])
        #expect(Array(table[22...]) == [1, 0xC8, 0x01, 0])
    }

    @Test("Another kind of file has no sections")
    func otherFiles() {
        let files: [[UInt8]] = [[], [0x7F, 0x45, 0x4C, 0x46], [UInt8](repeating: 0xFF, count: 200)]
        for bytes in files {
            bytes.withUnsafeBytes { #expect(ObjectFile(bytes: $0).section("sb_lines") == nil) }
        }
    }
}
