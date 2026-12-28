import Foundation
import Testing

@testable import Driver

@Suite("Lines of calls")
struct LineTableFillerTests {
    /// The header that Clang writes, and then the opcodes.
    private func program(_ opcodes: [UInt8], step: UInt8 = 1) -> [UInt8] {
        let lengths: [UInt8] = [0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1]
        let header: [UInt8] = [step, 1, 1, UInt8(bitPattern: -5), 14, 13] + lengths + [0, 0]
        let rest: [UInt8] = [4, 0] + word(header.count) + header + opcodes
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

    private var start: [UInt8] { [0, 9, 2] + [UInt8](repeating: 0, count: 8) }
    private let end: [UInt8] = [0, 1, 1]

    @Test("A method has the rows between its start and the next one's")
    func reads() {
        let first = LineProgram.firstMethod
        let table = methods(program(
            start + [3] + leb(first - 1) + [1]  // method 0 at 0
                + [2, 4, 3] + [UInt8(0x80 | ((12 - first) & 0x7F)), 0x80, 0x80, 0x78] + [1]  // line 12 at 4
                + [13 + 14 * 3 + 5 + 2]  // 3 further, 2 lines down
                + [2, 9, 3] + leb(first + 1 - 14) + [1]  // method 1 at 16
                + [2, 16] + end))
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
        #expect(Array(table[0..<16]) == word(16 + 6) + word(5) + word(16) + word(310))
        #expect(Array(table[16..<22]) == [5, 12, 0xA9, 0x02, 0x7F, 0])
        #expect(Array(table[22...]) == [1, 0xC8, 0x01, 0])
    }

    @Test("Another kind of file has no sections")
    func otherFiles() {
        for bytes in [[], [0x7F, 0x45, 0x4C, 0x46], [UInt8](repeating: 0xFF, count: 200)] as [[UInt8]] {
            bytes.withUnsafeBytes { #expect(ObjectFile(bytes: $0).section("sb_lines") == nil) }
        }
    }
}
