/// What a method body does to JVM values that LLVM would only undo again.
///
/// The emitter keeps every local and operand in an `i64` alloca, `%lN` or
/// `%sN`, so most of a body stores a value, loads it back and converts it
/// twice. This takes that out of the finished text, before Clang reads it:
///
/// - within a block, a load of a slot is the value last put in it;
/// - a conversion that undoes another is the first one's operand;
/// - an operand-stack store that nothing reads afterwards is dropped, as is
///   every value that nothing uses.
///
/// Locals keep their stores: a handler reads them. So does an operand slot
/// that is cleared after holding a value, for the collector.
func forwardingSlots(_ code: [UInt8]) -> [UInt8] {
    code.withUnsafeBufferPointer { bytes in
        var body = Body(bytes)
        body.forward()
        body.dropDeadStores()
        body.dropDeadValues()
        return body.written()
    }
}

/// A value's name, up to 16 bytes of it. Longer ones are left as they are.
private struct Name: Hashable {
    var low: UInt64 = 0
    var high: UInt64 = 0
}

private let percent = UInt8(ascii: "%")

private func isNameByte(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
        UInt8(ascii: "0") ... UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "."), UInt8(ascii: "$"),
        UInt8(ascii: "-"):
        return true
    default: return false
    }
}

private struct Body {
    private enum Kind {
        /// Anything that stays.
        case other
        case label
        /// `%x = load i64, ptr %sN`
        case load(slot: Int)
        /// `store i64 V, ptr %sN`
        case store(slot: Int)
        /// `%x = OP FROM V to TO`
        case cast
    }

    private struct Line {
        var range: Range<Int>
        var kind: Kind
        var dropped = false
    }

    private struct Cast {
        var op: Range<Int>
        var from: Range<Int>
        var operand: [UInt8]
        var to: Range<Int>
    }

    private let bytes: UnsafeBufferPointer<UInt8>
    private var lines: [Line] = []
    /// What stands for a value whose definition is dropped.
    private var replacements: [Name: [UInt8]] = [:]
    private var casts: [Name: Cast] = [:]
    /// Slots whose address goes somewhere else than a load or a store.
    private var escaped = Set<Int>()

    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
        var start = 0
        while start <= bytes.count {
            var end = start
            while end < bytes.count, bytes[end] != UInt8(ascii: "\n") { end += 1 }
            lines.append(Line(range: start ..< end, kind: .other))
            start = end + 1
        }
    }

    // MARK: reading

    private func matches(_ text: StaticString, at: Int, before end: Int) -> Bool {
        let count = text.utf8CodeUnitCount
        guard at >= 0, at + count <= end else { return false }
        for offset in 0 ..< count where bytes[at + offset] != text.utf8Start[offset] { return false }
        return true
    }

    private func find(_ byte: UInt8, from: Int, before end: Int) -> Int? {
        var at = from
        while at < end {
            if bytes[at] == byte { return at }
            at += 1
        }
        return nil
    }

    private func name<C: Collection>(_ text: C) -> Name? where C.Element == UInt8 {
        var name = Name()
        var count = 0
        for byte in text {
            if count < 8 {
                name.low |= UInt64(byte) << (8 * count)
            } else if count < 16 {
                name.high |= UInt64(byte) << (8 * (count - 8))
            } else {
                return nil
            }
            count += 1
        }
        return name
    }

    /// `%sN` or `%lN` alone in `range`, as `2N` or `2N+1`.
    private func slot(_ range: Range<Int>) -> Int? {
        guard range.count > 2, bytes[range.lowerBound] == percent else { return nil }
        let kind = bytes[range.lowerBound + 1]
        guard kind == UInt8(ascii: "s") || kind == UInt8(ascii: "l") else { return nil }
        var number = 0
        for at in range.lowerBound + 2 ..< range.upperBound {
            let digit = bytes[at] &- UInt8(ascii: "0")
            guard digit < 10 else { return nil }
            number = number * 10 + Int(digit)
        }
        return number * 2 + (kind == UInt8(ascii: "l") ? 1 : 0)
    }

    private func isStack(_ slot: Int) -> Bool { slot & 1 == 0 }

    /// Every `%name` in the range, the `%` not included.
    private func names(in range: Range<Int>, _ found: (Range<Int>) -> Void) {
        var at = range.lowerBound
        while at < range.upperBound {
            guard bytes[at] == percent else {
                at += 1
                continue
            }
            var end = at + 1
            while end < range.upperBound, isNameByte(bytes[end]) { end += 1 }
            found(at + 1 ..< end)
            at = end
        }
    }

    /// `value` as it is now to be written.
    private func resolved(_ value: [UInt8]) -> [UInt8] {
        var value = value
        while value.first == percent, let key = name(value.dropFirst()), let next = replacements[key] {
            value = next
        }
        return value
    }

    /// The name that a line defines, and where its instruction starts.
    private func definition(_ range: Range<Int>) -> (name: Name, instruction: Int)? {
        guard matches("  %", at: range.lowerBound, before: range.upperBound),
            let space = find(UInt8(ascii: " "), from: range.lowerBound + 3, before: range.upperBound),
            matches(" = ", at: space, before: range.upperBound),
            let key = name(bytes[range.lowerBound + 3 ..< space])
        else { return nil }
        return (key, space + 3)
    }

    // MARK: forwarding

    mutating func forward() {
        /// What each slot holds, since the block started.
        var held: [Int: [UInt8]] = [:]
        for index in lines.indices {
            let range = lines[index].range
            guard !range.isEmpty else { continue }
            if bytes[range.lowerBound] != UInt8(ascii: " ") {
                if bytes[range.upperBound - 1] == UInt8(ascii: ":") {
                    lines[index].kind = .label
                    held.removeAll(keepingCapacity: true)
                }
                continue
            }
            if let (value, target) = slotStore(range) {
                lines[index].kind = .store(slot: target)
                held[target] = resolved(value)
                continue
            }
            if let (key, at) = definition(range) {
                if matches("load i64, ptr ", at: at, before: range.upperBound), let source = slot(at + 14 ..< range.upperBound) {
                    lines[index].kind = .load(slot: source)
                    if let value = held[source], !escaped.contains(source) {
                        replacements[key] = value
                        lines[index].dropped = true
                    } else {
                        held[source] = [percent] + bytes[range.lowerBound + 3 ..< at - 3]
                    }
                    continue
                }
                if let cast = cast(at ..< range.upperBound) {
                    lines[index].kind = .cast
                    if let original = undone(by: cast) {
                        replacements[key] = original
                        lines[index].dropped = true
                    } else {
                        casts[key] = cast
                    }
                    continue
                }
                if matches("alloca ", at: at, before: range.upperBound) { continue }
            }
            // Any other use of a slot: a typed load leaves it as it is, a typed
            // store changes it, and anything else takes its address.
            names(in: range) { found in
                guard let used = slot(found.lowerBound - 1 ..< found.upperBound) else { return }
                held[used] = nil
                let pointer = found.lowerBound - 5
                let isPointer = found.upperBound == range.upperBound && matches("ptr ", at: pointer, before: found.upperBound)
                let typed = matches("  store ", at: range.lowerBound, before: range.upperBound)
                    || definition(range).map { matches("load ", at: $0.instruction, before: range.upperBound) } == true
                if !(isPointer && typed) { escaped.insert(used) }
            }
        }
    }

    private func slotStore(_ range: Range<Int>) -> (value: [UInt8], slot: Int)? {
        guard matches("  store i64 ", at: range.lowerBound, before: range.upperBound),
            let comma = find(UInt8(ascii: ","), from: range.lowerBound + 12, before: range.upperBound),
            matches(", ptr ", at: comma, before: range.upperBound),
            find(UInt8(ascii: " "), from: range.lowerBound + 12, before: comma) == nil,
            let target = slot(comma + 6 ..< range.upperBound)
        else { return nil }
        return (Array(bytes[range.lowerBound + 12 ..< comma]), target)
    }

    /// `OP FROM V to TO`
    private func cast(_ range: Range<Int>) -> Cast? {
        var words: [Range<Int>] = []
        var start = range.lowerBound
        for at in range.lowerBound ... range.upperBound where at == range.upperBound || bytes[at] == UInt8(ascii: " ") {
            words.append(start ..< at)
            start = at + 1
            if words.count > 5 { return nil }
        }
        guard words.count == 5, matches("to", at: words[3].lowerBound, before: words[3].upperBound) else { return nil }
        let op = words[0]
        guard ["sext", "zext", "trunc", "ptrtoint", "inttoptr", "bitcast"].contains(text(op)) else { return nil }
        return Cast(op: op, from: words[1], operand: resolved(Array(bytes[words[2]])), to: words[4])
    }

    private func text(_ range: Range<Int>) -> String {
        String(decoding: bytes[range], as: UTF8.self)
    }

    /// The value that `cast` gets back, if it undoes how its operand was made.
    private func undone(by cast: Cast) -> [UInt8]? {
        guard cast.operand.first == percent, let key = name(cast.operand.dropFirst()), let made = casts[key],
            text(made.from) == text(cast.to), text(made.to) == text(cast.from)
        else { return nil }
        switch (text(made.op), text(cast.op)) {
        case ("sext", "trunc"), ("zext", "trunc"), ("ptrtoint", "inttoptr"), ("bitcast", "bitcast"):
            return resolved(made.operand)
        default: return nil
        }
    }

    // MARK: dead code

    /// Stack stores that no load reads, on any way from there.
    mutating func dropDeadStores() {
        var starts: [Int] = [0]
        var blocks: [String: Int] = [:]
        for index in lines.indices {
            guard case .label = lines[index].kind else { continue }
            let range = lines[index].range
            blocks[text(range.lowerBound ..< range.upperBound - 1)] = starts.count
            starts.append(index)
        }
        starts.append(lines.count)
        let count = starts.count - 1
        var successors = [[Int]](repeating: [], count: count)
        // Sets of slots as bits: `words` to a block, one block after another.
        var highest = 0
        for index in lines.indices where !lines[index].dropped {
            switch lines[index].kind {
            case .store(let slot), .load(let slot): highest = max(highest, slot)
            default:
                names(in: lines[index].range) { found in
                    if let used = slot(found.lowerBound - 1 ..< found.upperBound) { highest = max(highest, used) }
                }
            }
        }
        let words = highest / 64 + 1
        var uses = [UInt64](repeating: 0, count: count * words)
        var sets = [UInt64](repeating: 0, count: count * words)
        for block in 0 ..< count {
            let base = block * words
            func store(_ slot: Int) { sets[base + slot >> 6] |= 1 << UInt64(slot & 63) }
            func use(_ slot: Int) {
                if sets[base + slot >> 6] & (1 << UInt64(slot & 63)) == 0 { uses[base + slot >> 6] |= 1 << UInt64(slot & 63) }
            }
            for index in starts[block] ..< starts[block + 1] {
                let line = lines[index]
                switch line.kind {
                case .store(let target): store(target)
                case .load(let source):
                    if !line.dropped { use(source) }
                default:
                    if line.dropped { continue }
                    names(in: line.range) { found in
                        if let used = slot(found.lowerBound - 1 ..< found.upperBound) {
                            use(used)
                        } else if matches("label %", at: found.lowerBound - 7, before: found.upperBound),
                            let next = blocks[text(found)]
                        {
                            successors[block].append(next)
                        }
                    }
                }
            }
        }
        var live = uses
        var changed = true
        while changed {
            changed = false
            for block in (0 ..< count).reversed() {
                let base = block * words
                for next in successors[block] {
                    for word in 0 ..< words {
                        let into = live[base + word] | (live[next * words + word] & ~sets[base + word])
                        if into != live[base + word] {
                            live[base + word] = into
                            changed = true
                        }
                    }
                }
            }
        }
        /// Stores of zero that nothing reads either.
        var clears: [(line: Int, slot: Int)] = []
        /// Slots that are still given a value in memory.
        var written = Set<Int>()
        for block in 0 ..< count {
            var after = [UInt64](repeating: 0, count: words)
            for next in successors[block] {
                for word in 0 ..< words { after[word] |= live[next * words + word] }
            }
            func insert(_ slot: Int) { after[slot >> 6] |= 1 << UInt64(slot & 63) }
            for index in (starts[block] ..< starts[block + 1]).reversed() {
                let line = lines[index]
                switch line.kind {
                case .store(let target):
                    guard isStack(target), !escaped.contains(target) else { continue }
                    let zero = matches("  store i64 0, ", at: line.range.lowerBound, before: line.range.upperBound)
                    let bit: UInt64 = 1 << UInt64(target & 63)
                    let read = after[target >> 6] & bit != 0
                    after[target >> 6] &= ~bit
                    if read {
                        if !zero { written.insert(target) }
                    } else {
                        lines[index].dropped = true
                        if zero { clears.append((index, target)) }
                    }
                case .load(let source):
                    if !line.dropped { insert(source) }
                default:
                    if line.dropped { continue }
                    names(in: line.range) { found in
                        if let used = slot(found.lowerBound - 1 ..< found.upperBound) { insert(used) }
                    }
                }
            }
        }
        // The collector reads the whole frame: a slot that has held a value
        // must still be cleared.
        for clear in clears where written.contains(clear.slot) { lines[clear.line].dropped = false }
    }

    /// Loads and conversions whose value nothing uses.
    mutating func dropDeadValues() {
        var count: [Name: Int] = [:]
        var defining: [Name: Int] = [:]
        func operands(_ line: Line, _ found: (Name) -> Void) {
            var range = line.range
            if let (_, instruction) = definition(range) { range = instruction ..< range.upperBound }
            names(in: range) { use in
                let value = resolved([percent] + bytes[use])
                if value.first == percent, let key = name(value.dropFirst()) { found(key) }
            }
        }
        for (index, line) in lines.enumerated() where !line.dropped {
            operands(line) { count[$0, default: 0] += 1 }
            switch line.kind {
            case .load, .cast:
                if let (key, _) = definition(line.range) { defining[key] = index }
            default: break
            }
        }
        var dead = defining.filter { count[$0.key] == nil }.map(\.value)
        while let index = dead.popLast() {
            lines[index].dropped = true
            operands(lines[index]) { key in
                count[key, default: 0] -= 1
                if count[key] == 0, let next = defining[key] { dead.append(next) }
            }
        }
    }

    // MARK: writing

    func written() -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var first = true
        for line in lines where !line.dropped {
            if !first { output.append(UInt8(ascii: "\n")) }
            first = false
            var copied = line.range.lowerBound
            names(in: line.range) { found in
                guard let key = name(bytes[found]), replacements[key] != nil else { return }
                output += bytes[copied ..< found.lowerBound - 1]
                output += resolved([percent] + bytes[found])
                copied = found.upperBound
            }
            output += bytes[copied ..< line.range.upperBound]
        }
        return output
    }
}
