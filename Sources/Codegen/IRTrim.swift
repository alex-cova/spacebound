/// Bytes that the reflection table on `line` takes: the arrays of the
/// metadata, without their strings.
func reflectionTableBytes(_ line: String) -> Int {
    var total = 0
    for line in line.split(separator: "\n") where line.hasPrefix("@sb_refl") || line.hasPrefix("@sb_rfl") {
        guard let open = line.firstIndex(of: "["), let space = line[open...].firstIndex(of: " "),
            let count = Int(line[line.index(after: open) ..< space])
        else { continue }
        // The type of the array comes right after its length.
        let type = line[space...].prefix { $0 != "]" }
        switch type {
        case " x %sb_reflect_method_t": total += count * 56
        case " x %sb_reflect_field_t", " x %sb_reflect_anno_t": total += count * 48
        case " x %sb_reflect_anno_member_t": total += count * 32
        case " x ptr": total += count * 8
        case " x i32": total += count * 4
        default: break
        }
    }
    return total
}

private let newline = UInt8(ascii: "\n")
private let quote = UInt8(ascii: "\"")
private let at = UInt8(ascii: "@")

/// Symbol names to numbers, by their bytes, with open addressing. The number
/// that a name was first inserted with stays.
private struct SymbolTable {
    private var mask: Int
    private var hashes: [UInt64]
    private var entries: [Int]
    private var bytes: [UInt8] = []
    private var names: [(start: Int, count: Int, value: Int)] = []

    init(capacity: Int) {
        var size = 64
        while size < capacity * 2 { size <<= 1 }
        mask = size - 1
        hashes = [UInt64](repeating: 0, count: size)
        entries = [Int](repeating: -1, count: size)
    }

    private static func hash(_ name: UnsafeBufferPointer<UInt8>) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in name {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return hash
    }

    /// The slot of `name`, or the empty one where it would go.
    private func slot(of name: UnsafeBufferPointer<UInt8>, hash: UInt64) -> Int {
        var slot = Int(truncatingIfNeeded: hash) & mask
        while entries[slot] != -1 {
            let entry = names[entries[slot]]
            if hashes[slot] == hash && entry.count == name.count
                && bytes.withUnsafeBufferPointer({ stored in
                    name.indices.allSatisfy { stored[entry.start + $0] == name[$0] }
                })
            {
                break
            }
            slot = (slot + 1) & mask
        }
        return slot
    }

    mutating func insert(_ name: UnsafeBufferPointer<UInt8>, value: Int) {
        let hash = Self.hash(name)
        let slot = slot(of: name, hash: hash)
        guard entries[slot] == -1 else { return }
        hashes[slot] = hash
        entries[slot] = names.count
        names.append((bytes.count, name.count, value))
        bytes.append(contentsOf: name)
    }

    func value(of name: UnsafeBufferPointer<UInt8>) -> Int? {
        let found = entries[slot(of: name, hash: Self.hash(name))]
        return found == -1 ? nil : names[found].value
    }
}

/// Where the symbol that starts with the `@` at `start` ends.
private func symbolEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
    var i = start + 1
    if i < bytes.count && bytes[i] == quote {
        i += 1
        while i < bytes.count && bytes[i] != quote { i += 1 }
        return min(i + 1, bytes.count)
    }
    while i < bytes.count {
        let b = bytes[i]
        guard (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
            || b == 36 || b == 46 || b == 95 || b == 45
        else { break }
        i += 1
    }
    return i
}

private let declarePrefix = Array("declare ".utf8)
private let candidateLinkage = [" = external ", " = private ", " = internal "].map { Array($0.utf8) }

/// The symbol of a line that can be left out if nothing refers to it: a
/// declaration, or an external, private or internal global.
private func candidateSymbol(_ bytes: UnsafeBufferPointer<UInt8>, line: Range<Int>) -> Range<Int>? {
    func matches(_ pattern: [UInt8], at offset: Int) -> Bool {
        offset + pattern.count <= line.upperBound && pattern.indices.allSatisfy { bytes[offset + $0] == pattern[$0] }
    }
    var start = line.lowerBound
    if matches(declarePrefix, at: start) {
        start += declarePrefix.count
        while start < line.upperBound && bytes[start] != at { start += 1 }
    } else {
        guard !line.isEmpty, bytes[start] == at,
            line.contains(where: { offset in
                bytes[offset] == UInt8(ascii: " ") && candidateLinkage.contains { matches($0, at: offset) }
            })
        else { return nil }
    }
    guard start < line.upperBound && bytes[start] == at else { return nil }
    let end = symbolEnd(bytes, from: start)
    return end > start + 1 ? start ..< end : nil
}

/// `runtimeDeclarationLines`, read once for all modules.
private struct Prelude: Sendable {
    /// Each line with its newline, and whether it can be left out.
    let lines: [(bytes: [UInt8], isCandidate: Bool)]
    /// The line that declares each symbol.
    let symbols: SymbolTable

    static let shared = Prelude()

    private init() {
        let text = runtimeDeclarationLines()
        var lines: [(bytes: [UInt8], isCandidate: Bool)] = []
        var symbols = SymbolTable(capacity: text.count)
        for line in text {
            let bytes = Array((line + "\n").utf8)
            let symbol = bytes.withUnsafeBufferPointer { buffer in
                let symbol = candidateSymbol(buffer, line: 0 ..< buffer.count - 1)
                if let symbol { symbols.insert(.init(rebasing: buffer[symbol]), value: lines.count) }
                return symbol
            }
            lines.append((bytes, symbol != nil))
        }
        self.lines = lines
        self.symbols = symbols
    }
}

extension SymbolTable: Sendable {}

/// The module in `bytes`, with the runtime declarations that it uses put
/// at `preludeOffset`, and without the declarations and private globals
/// that nothing refers to. A much smaller module is cheaper to write, hash,
/// read and parse in Clang, and the object is the same because LLVM ignores
/// unreferenced declarations. Unreferenced private constants are dropped
/// too; LLVM would have emitted some of them into the object even though no
/// code could read them.
func trimUnusedIRDeclarations(_ bytes: [UInt8], preludeOffset: Int) -> [UInt8] {
    let prelude = Prelude.shared
    return bytes.withUnsafeBufferPointer { buffer -> [UInt8] in
        let count = buffer.count
        var candidates: [(line: Range<Int>, symbol: Range<Int>)] = []
        var lineStart = 0
        while lineStart < count {
            var lineEnd = lineStart
            while lineEnd < count && buffer[lineEnd] != newline { lineEnd += 1 }
            if let symbol = candidateSymbol(buffer, line: lineStart ..< lineEnd) {
                candidates.append((lineStart ..< min(lineEnd + 1, count), symbol))
            }
            lineStart = lineEnd + 1
        }
        var symbols = SymbolTable(capacity: candidates.count)
        for (index, candidate) in candidates.enumerated() {
            symbols.insert(.init(rebasing: buffer[candidate.symbol]), value: index)
        }

        var live = [Bool](repeating: false, count: candidates.count)
        var used = [Bool](repeating: false, count: prelude.lines.count)
        // The next candidate's own name, which is no reference to it.
        var definition = 0
        var i = 0
        var inString = false
        var inComment = false
        while i < count {
            let byte = buffer[i]
            if inComment {
                if byte == newline { inComment = false }
                i += 1
                continue
            }
            if inString {
                if byte == UInt8(ascii: "\\") { i += 2; continue }
                if byte == quote { inString = false }
                i += 1
                continue
            }
            if byte == quote { inString = true; i += 1; continue }
            if byte == UInt8(ascii: ";") { inComment = true; i += 1; continue }
            if byte != at { i += 1; continue }
            let start = i
            if i + 1 < count && buffer[i + 1] == quote {
                i = symbolEnd(buffer, from: start)
                continue
            }
            i = symbolEnd(buffer, from: start)
            if i <= start + 1 { continue }
            while definition < candidates.count && candidates[definition].symbol.lowerBound < start { definition += 1 }
            if definition < candidates.count && candidates[definition].symbol.lowerBound == start { continue }
            let name = UnsafeBufferPointer(rebasing: buffer[start ..< i])
            if let line = prelude.symbols.value(of: name) {
                used[line] = true
            } else if let candidate = symbols.value(of: name) {
                live[candidate] = true
            }
        }

        var output: [UInt8] = []
        output.reserveCapacity(count)
        var next = 0
        var candidate = 0
        func copy(upTo end: Int) {
            while candidate < candidates.count && candidates[candidate].line.lowerBound < end {
                let line = candidates[candidate].line
                output.append(contentsOf: buffer[next ..< line.lowerBound])
                if live[candidate] { output.append(contentsOf: buffer[line]) }
                next = line.upperBound
                candidate += 1
            }
            output.append(contentsOf: buffer[next ..< end])
            next = end
        }
        copy(upTo: preludeOffset)
        for (index, line) in prelude.lines.enumerated() where !line.isCandidate || used[index] {
            output.append(contentsOf: line.bytes)
        }
        copy(upTo: count)
        return output
    }
}
