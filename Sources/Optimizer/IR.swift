/// The IR between bytecode and LLVM: typed values in SSA form.
///
/// Locals and the operand stack are gone. What Java does beyond arithmetic and
/// control flow is a `JavaOperation`, which says what it checks and where its
/// exceptions go. `Codegen` lowers it with the code of the direct emitter.
public struct Function: Equatable, Sendable {
    public var parameters: [Value]
    /// In code order.
    public var blocks: [Block]
}

/// `f32` and `f64` are the bits of a float or double in an integer.
public enum ValueType: Sendable {
    case i32, i64, f32, f64, ptr

    public var isWide: Bool { self == .i64 || self == .f64 }
}

public enum Value: Hashable, Sendable {
    /// As the 64-bit stack slot holds it: a float's bits are zero-extended.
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
    /// The exception that a handler starts with.
    public var caught: Value?
    public var operations: [Operation] = []
    public var terminator: Terminator
}

public struct Phi: Equatable, Sendable {
    public var result: Value
    public var incoming: [Incoming]
}

/// Where control comes from: the start of the method, the end of a block, or
/// the instruction at an offset that throws into a handler.
public enum Edge: Equatable, Sendable {
    case entry
    case block(Int)
    case throwing(Int)
}

public struct Incoming: Equatable, Sendable {
    public var value: Value
    public var from: Edge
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

public enum OperationKind: Sendable {
    case call, dynamicCall
    case fieldRead, fieldWrite, staticRead, staticWrite
    case arrayRead, arrayWrite, arrayLength
    case allocation, arrayAllocation
    case typeCheck, monitorEnter, monitorExit, `throw`
    /// A division, which throws on zero.
    case division
    case floatingPoint
    /// A string, class or other object of the constant pool.
    case constantObject
}

/// What has to be checked before an operation takes effect.
public struct Checks: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// The first operand may be null.
    public static let null = Checks(rawValue: 1)
    /// The class may not be initialized yet.
    public static let classInit = Checks(rawValue: 2)
}

public struct JavaOperation: Equatable, Sendable {
    public var kind: OperationKind
    /// The instruction that it stands for.
    public var offset: Int
    public var operands: [Value]
    public var result: Value?
    public var checks: Checks
    /// The handlers that cover it, by offset, in the order they are tried.
    public var handlers: [Int]
}

public enum Operation: Equatable, Sendable {
    case binary(BinaryOperator, Value, Value, result: Value)
    case convert(Conversion, Value, result: Value)
    /// `lcmp`: -1, 0 or 1.
    case compareLong(Value, Value, result: Value)
    case java(JavaOperation)
}

public struct SwitchCase: Equatable, Sendable {
    public var match: Int32
    public var target: Int
}

public enum Terminator: Equatable, Sendable {
    case jump(Int)
    case branch(Comparison, then: Int, else: Int)
    case select(Value, cases: [SwitchCase], otherwise: Int)
    case `return`(Value?)
    /// The last operation has left the block.
    case thrown

    public var successors: [Int] {
        switch self {
        case .jump(let target): [target]
        case .branch(_, let then, let otherwise): [then, otherwise]
        case .select(_, let cases, let otherwise): cases.map(\.target) + [otherwise]
        case .return, .thrown: []
        }
    }
}
