import Foundation
import BuildSupport

/// Writes the lines of a module's calls into its object, from the DWARF line
/// table that Clang made. `LineTable` in Codegen tells what they are for.
///
/// `sb_lines` gets two numbers of four bytes for each method, where its rows
/// start and how much code it has, and then the rows. A row is how much code
/// comes before it (LEB128, plus one) and how many lines it is away from the
/// row before (signed LEB128). A zero ends the rows.
enum LineTableFiller {
    struct NoRoom: Error {
        let needed: Int
    }

    struct Malformed: Error, CustomStringConvertible {
        let object: String
        let problem: String
        var description: String { "\(object): \(problem)" }
    }

    /// Does nothing to an object without the section.
    static func fill(_ object: URL) throws {
        let data = try Data(contentsOf: object)
        let filled: (at: Int, bytes: [UInt8])? = try data.withUnsafeBytes { raw in
            let file = ObjectFile(bytes: raw)
            guard let room = file.section("sb_lines") ?? file.section("__sb_lines") else { return nil }
            guard let lines = file.section(".debug_line") ?? file.section("__debug_line"),
                var program = LineProgram(bytes: UnsafeRawBufferPointer(rebasing: raw[lines]))
            else { throw Malformed(object: object.lastPathComponent, problem: "no line table") }
            let table = encode(program.methods())
            guard table.count <= room.count else { throw NoRoom(needed: table.count) }
            return (room.lowerBound, table)
        }
        guard let filled else { return }
        let handle = try FileHandle(forUpdating: object)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(filled.at))
        try handle.write(contentsOf: Data(filled.bytes))
    }

    /// The code of a method, by what its calls have as their line.
    struct Method: Equatable {
        var number: Int
        /// Where each row starts, from the start of the method.
        var rows: [(offset: Int, line: Int)] = []
        var size = 0

        static func == (a: Method, b: Method) -> Bool {
            a.number == b.number && a.size == b.size && a.rows.elementsEqual(b.rows, by: ==)
        }
    }

    static func encode(_ methods: [Method]) -> [UInt8] {
        let count = (methods.map(\.number).max() ?? -1) + 1
        var out = [UInt8](repeating: 0, count: 8 * count)
        func append(_ value: Int, signed: Bool) {
            var rest = value
            while true {
                let byte = UInt8(truncatingIfNeeded: rest & 0x7F)
                rest >>= 7
                if signed ? (rest == 0 && byte & 0x40 == 0) || (rest == -1 && byte & 0x40 != 0) : rest == 0 {
                    out.append(byte)
                    return
                }
                out.append(byte | 0x80)
            }
        }
        for method in methods {
            withUnsafeBytes(of: (UInt32(out.count).littleEndian, UInt32(method.size).littleEndian)) { head in
                for (i, byte) in head.enumerated() { out[8 * method.number + i] = byte }
            }
            var offset = 0
            var line = 0
            for row in method.rows {
                append(row.offset - offset + 1, signed: false)
                append(row.line - line, signed: true)
                offset = row.offset
                line = row.line
            }
            out.append(0)
        }
        return out
    }
}

/// The sections of an ELF or Mach-O object of 64 bits.
struct ObjectFile {
    let bytes: UnsafeRawBufferPointer

    private func number<T: FixedWidthInteger>(_ at: Int, as type: T.Type) -> Int {
        guard at >= 0, at + MemoryLayout<T>.size <= bytes.count else { return 0 }
        return Int(truncatingIfNeeded: T(littleEndian: bytes.loadUnaligned(fromByteOffset: at, as: type)))
    }

    private func isText(_ text: String, at: Int, room: Int) -> Bool {
        let wanted = text.utf8
        guard at >= 0, at + wanted.count <= bytes.count, wanted.count <= room else { return false }
        guard bytes[at..<(at + wanted.count)].elementsEqual(wanted) else { return false }
        return wanted.count == room || at + wanted.count == bytes.count || bytes[at + wanted.count] == 0
    }

    private func range(from start: Int, count: Int) -> Range<Int>? {
        start >= 0 && count >= 0 && start + count <= bytes.count ? start..<(start + count) : nil
    }

    func section(_ name: String) -> Range<Int>? {
        switch number(0, as: UInt32.self) {
        case 0x464C_457F:
            let table = number(0x28, as: UInt64.self)
            let size = number(0x3A, as: UInt16.self)
            // More sections than the header has room for are in the first one.
            let headed = number(0x3C, as: UInt16.self)
            let count = headed == 0 ? number(table + 0x20, as: UInt64.self) : headed
            let index = number(0x3E, as: UInt16.self)
            let names = number(table + size * (index == 0xFFFF ? number(table + 0x28, as: UInt32.self) : index) + 0x18, as: UInt64.self)
            for section in stride(from: table, to: table + size * count, by: max(size, 1)) {
                if isText(name, at: names + number(section, as: UInt32.self), room: .max) {
                    return range(from: number(section + 0x18, as: UInt64.self), count: number(section + 0x20, as: UInt64.self))
                }
            }
        case 0xFEED_FACF:
            var command = 32
            for _ in 0..<number(16, as: UInt32.self) {
                if number(command, as: UInt32.self) == 0x19 {
                    for i in 0..<number(command + 64, as: UInt32.self) where isText(name, at: command + 72 + 80 * i, room: 16) {
                        let section = command + 72 + 80 * i
                        return range(from: number(section + 48, as: UInt32.self), count: number(section + 40, as: UInt64.self))
                    }
                }
                command += max(number(command + 4, as: UInt32.self), 8)
            }
        default: break
        }
        return nil
    }
}

/// Reads the line table of a module (DWARF 4, one unit).
struct LineProgram {
    private let bytes: UnsafeRawBufferPointer
    private var at: Int
    private let step: Int
    private let lineBase: Int
    private let lineRange: Int
    private let opcodeBase: Int
    private let lengths: [UInt8]
    /// `LineTable.firstMethod` in Codegen.
    static let firstMethod = 1 << 24

    init?(bytes: UnsafeRawBufferPointer) {
        // length 4, version 2, length of the rest of the header 4, then
        // the smallest instruction, 1, is_stmt, line base and range, opcodes
        guard bytes.count > 20, bytes.loadUnaligned(fromByteOffset: 4, as: UInt16.self).littleEndian == 4 else { return nil }
        self.bytes = bytes
        at = 10 + Int(bytes.loadUnaligned(fromByteOffset: 6, as: UInt32.self).littleEndian)
        step = Int(bytes[10])
        lineBase = Int(Int8(bitPattern: bytes[13]))
        lineRange = Int(bytes[14])
        opcodeBase = Int(bytes[15])
        guard lineRange > 0, opcodeBase > 0, bytes.count >= 15 + opcodeBase else { return nil }
        lengths = Array(bytes[16..<(15 + opcodeBase)])
    }

    private mutating func byte() -> Int {
        guard at < bytes.count else { return 0 }
        at += 1
        return Int(bytes[at - 1])
    }

    private mutating func leb(signed: Bool) -> Int {
        var value = 0
        var shift = 0
        while true {
            let next = byte()
            if shift < 64 { value |= (next & 0x7F) << shift }
            shift += 7
            if next & 0x80 == 0 {
                if signed, next & 0x40 != 0, shift < 64 { value |= -1 << shift }
                return value
            }
        }
    }

    mutating func methods() -> [LineTableFiller.Method] {
        var out: [LineTableFiller.Method] = []
        var address = 0
        var line = 1
        var start = 0
        var isInMethod = false

        func row() {
            if line >= Self.firstMethod {
                // Optimized code can come back to the line of the method.
                if isInMethod, out.last?.number == line - Self.firstMethod { return }
                if isInMethod { out[out.count - 1].size = address - start }
                out.append(.init(number: line - Self.firstMethod))
                start = address
                isInMethod = true
            } else if isInMethod, line > 0 {
                // Line 0 is code that Clang made, without a call of ours.
                let last = out.count - 1
                if out[last].rows.last?.offset == address - start { out[last].rows.removeLast() }
                if out[last].rows.last?.line != line { out[last].rows.append((address - start, line)) }
            }
        }

        while at < bytes.count {
            let opcode = byte()
            if opcode >= opcodeBase {
                let adjusted = opcode - opcodeBase
                address += adjusted / lineRange * step
                line += lineBase + adjusted % lineRange
                row()
                continue
            }
            switch opcode {
            case 0:
                let length = leb(signed: false)
                let end = at + length
                switch byte() {
                case 1:
                    if isInMethod { out[out.count - 1].size = address - start }
                    isInMethod = false
                    address = 0
                    line = 1
                case 2:
                    address = 0
                    for i in 0..<min(length - 1, 8) { address |= byte() << (8 * i) }
                default: break
                }
                at = end
            case 1: row()
            case 2: address += leb(signed: false) * step
            case 3: line += leb(signed: true)
            case 8: address += (255 - opcodeBase) / lineRange * step
            case 9: address += byte() | byte() << 8
            default:
                for _ in 0..<lengths[opcode - 1] { _ = leb(signed: false) }
            }
        }
        return out
    }
}
