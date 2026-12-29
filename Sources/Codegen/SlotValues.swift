/// What is known about the values in the slots of a method while its code is
/// written: which slots hold the same value, and which values are not null.
///
/// It reads the lines that load and store slots. All it knows starts anew in
/// each basic block. Inside an instruction, code can branch and meet again,
/// so a label drops what the instruction found out, unless `passes` says that
/// nothing else leads to it.
struct SlotValues {
    private var next = 0
    private var slots: [String: Int] = [:]
    private var names: [String: Int] = [:]
    private var nonNull = Set<Int>()
    /// Since the instruction started.
    private var stored: [String] = []
    private var found: [Int] = []
    private var straight: String?

    /// `knownLocal` holds a value that is never null, wherever the block is.
    mutating func startBlock(knownLocal: String?) {
        slots.removeAll(keepingCapacity: true)
        nonNull.removeAll(keepingCapacity: true)
        startInstruction()
        if let knownLocal {
            next += 1
            slots[knownLocal] = next
            nonNull.insert(next)
        }
    }

    mutating func startInstruction() {
        names.removeAll(keepingCapacity: true)
        stored.removeAll(keepingCapacity: true)
        found.removeAll(keepingCapacity: true)
    }

    mutating func passes(_ label: String) { straight = label }

    mutating func setNonNull(_ slot: String) {
        next += 1
        slots[slot] = next
        nonNull.insert(next)
    }

    mutating func setNonNull(value: String) {
        guard let number = names[value] else { return }
        if nonNull.insert(number).inserted { found.append(number) }
    }

    func isNonNull(_ value: String) -> Bool {
        names[value].map(nonNull.contains) ?? false
    }

    func isNonNull(slot: String) -> Bool {
        slots[slot].map(nonNull.contains) ?? false
    }

    mutating func follow(_ line: String) {
        let text = line.utf8
        guard let first = text.first else { return }
        if first != UInt8(ascii: " ") {
            guard text.last == UInt8(ascii: ":") else { return }
            if let label = straight, label.utf8.count == text.count, label.utf8.dropFirst().elementsEqual(text.dropLast()) {
                straight = nil
                return
            }
            for slot in stored { slots[slot] = nil }
            for number in found { nonNull.remove(number) }
            // The values themselves stay what they are.
            return
        }
        guard text.starts(with: "  ".utf8) else { return }
        let code = text.dropFirst(2)
        if code.starts(with: "store i64 ".utf8) {
            // store i64 VALUE, ptr SLOT
            let operands = code.dropFirst("store i64 ".utf8.count)
            guard let comma = operands.firstIndex(of: UInt8(ascii: ",")),
                !operands[..<comma].contains(UInt8(ascii: " ")),
                operands[comma...].starts(with: ", ptr ".utf8),
                let slot = String(operands[comma...].dropFirst(", ptr ".utf8.count)), isSlot(slot[...])
            else { return }
            stored.append(slot)
            slots[slot] = String(operands[..<comma]).flatMap { names[$0] }
        } else if code.first == UInt8(ascii: "%"), let space = code.firstIndex(of: UInt8(ascii: " ")),
            code[space...].starts(with: " = load i64, ptr %".utf8),
            let slot = String(code[space...].dropFirst(" = load i64, ptr ".utf8.count)), isSlot(slot[...]),
            let name = String(code[..<space])
        {
            let number: Int
            if let known = slots[slot] {
                number = known
            } else {
                next += 1
                number = next
                slots[slot] = number
                stored.append(slot)
            }
            names[name] = number
        }
    }

    private func isSlot(_ text: Substring) -> Bool {
        let bytes = text.utf8
        guard bytes.count > 2, bytes.first == UInt8(ascii: "%") else { return false }
        let kind = bytes[bytes.index(after: bytes.startIndex)]
        return (kind == UInt8(ascii: "s") || kind == UInt8(ascii: "l"))
            && bytes.dropFirst(2).allSatisfy { $0 >= 48 && $0 <= 57 }
    }
}
