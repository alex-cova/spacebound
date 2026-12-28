/// The IR between bytecode and LLVM: typed values in SSA form.
///
/// It covers leaf methods so far: no calls, nothing that throws, no loops.
/// Such a method needs no stack check, collector poll or trace tables.
public struct Function: Equatable, Sendable {
    public var parameters: [Value]
    public var returns: ValueType?
    /// In code order. Every edge goes forward, so a block comes after all
    /// those that lead to it.
    public var blocks: [Block]
}

public enum ValueType: String, Sendable {
    case i32, i64, ptr
}

public enum Value: Equatable, Sendable {
    case constant(Int64, ValueType)
    case null
    case parameter(String, ValueType)
    case result(Int, ValueType)

    public var type: ValueType {
        switch self {
        case .constant(_, let type), .parameter(_, let type), .result(_, let type): type
        case .null: .ptr
        }
    }
}

public struct Block: Equatable, Sendable {
    /// The bytecode offset of its first instruction.
    public var id: Int
    public var phis: [Phi] = []
    public var instructions: [Operation] = []
    public var terminator: Terminator
}

public struct Phi: Equatable, Sendable {
    public var result: Value
    /// One entry for each edge into the block.
    public var incoming: [Incoming]
}

public struct Incoming: Equatable, Sendable {
    public var value: Value
    public var from: Int
}

public enum BinaryOperator: String, Sendable {
    case add, sub, mul, and, or, xor, shl, ashr, lshr
}

public enum Conversion: Sendable {
    case signExtend, truncate
}

public enum Predicate: String, Sendable {
    case eq, ne, slt, sge, sgt, sle
}

public struct Comparison: Equatable, Sendable {
    public var predicate: Predicate
    public var left: Value
    public var right: Value
}

public enum Operation: Equatable, Sendable {
    case binary(BinaryOperator, Value, Value, result: Value)
    case convert(Conversion, Value, result: Value)
    /// `lcmp`: -1, 0 or 1.
    case compareLong(Value, Value, result: Value)
}

public enum Terminator: Equatable, Sendable {
    case jump(Int)
    case branch(Comparison, then: Int, else: Int)
    case `return`(Value?)
}
