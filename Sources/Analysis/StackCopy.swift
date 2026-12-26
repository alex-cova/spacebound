import ClassFile

/// What one of the six `dup` instructions does to a stack where a long or a
/// double is one value: a copy of the top `copied` values goes below the
/// `skipped` values under them.
///
/// JVMS §6.5 lists up to four forms for each instruction. They all follow
/// from one rule: the instruction copies one or two words and skips up to two,
/// and a category-2 value is two words that cannot be split.
public struct StackCopy: Equatable, Sendable {
    public let copied: Int
    public let skipped: Int

    /// Nil when the stack is too small, or the words end inside a value.
    public init?(_ opcode: Opcode, stack: some BidirectionalCollection<JvmType>) {
        let words: (copied: Int, skipped: Int)
        switch opcode {
        case .dup: words = (1, 0)
        case .dupX1: words = (1, 1)
        case .dupX2: words = (1, 2)
        case .dup2: words = (2, 0)
        case .dup2X1: words = (2, 1)
        case .dup2X2: words = (2, 2)
        default: return nil
        }
        var values = stack.reversed().makeIterator()
        func count(_ words: Int) -> Int? {
            var left = words
            var count = 0
            while left > 0 {
                guard let value = values.next() else { return nil }
                left -= value.isCategory2 ? 2 : 1
                count += 1
            }
            return left == 0 ? count : nil
        }
        guard let copied = count(words.copied), let skipped = count(words.skipped) else { return nil }
        self.copied = copied
        self.skipped = skipped
    }
}
