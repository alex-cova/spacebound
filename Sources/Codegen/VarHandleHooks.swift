import Analysis
import ClassFile

let varHandleOwner = "java/lang/invoke/VarHandle"

/// What a call on a `VarHandle` does to the memory it names. Every access is
/// at least as strong as its method asks for.
enum VarHandleAccess: Equatable {
    case get, set, compareAndSet, compareAndExchange
    /// An LLVM `atomicrmw` operator that returns the old value.
    case update(String)
}

/// The access a signature-polymorphic method makes, by its name.
func varHandleAccess(_ name: String) -> VarHandleAccess? {
    switch name {
    case "get", "getVolatile", "getOpaque", "getAcquire": return .get
    case "set", "setVolatile", "setOpaque", "setRelease": return .set
    case "compareAndSet", "weakCompareAndSet", "weakCompareAndSetPlain", "weakCompareAndSetAcquire",
        "weakCompareAndSetRelease":
        return .compareAndSet
    case "compareAndExchange", "compareAndExchangeAcquire", "compareAndExchangeRelease":
        return .compareAndExchange
    case "getAndSet", "getAndSetAcquire", "getAndSetRelease": return .update("xchg")
    case "getAndAdd", "getAndAddAcquire", "getAndAddRelease": return .update("add")
    case "getAndBitwiseAnd", "getAndBitwiseAndAcquire", "getAndBitwiseAndRelease": return .update("and")
    case "getAndBitwiseOr", "getAndBitwiseOrAcquire", "getAndBitwiseOrRelease": return .update("or")
    case "getAndBitwiseXor", "getAndBitwiseXorAcquire", "getAndBitwiseXorRelease": return .update("xor")
    default: return nil
    }
}

private let varHandleFences: Set<String> = [
    "fullFence", "acquireFence", "releaseFence", "loadLoadFence", "storeStoreFence",
]

/// They say whether a call may convert its arguments. Every call here has the
/// types that the handle needs, or fails the build.
private let varHandleBehaviors: Set<String> = ["withInvokeBehavior", "withInvokeExactBehavior"]

/// `VarHandle` and the ways to make one that need no method handles.
/// Anything else in `java.lang.invoke` fails the build.
func isVarHandleHook(owner: String, name: String, isStatic: Bool) -> Bool {
    switch owner {
    case varHandleOwner:
        return isStatic ? varHandleFences.contains(name) : varHandleAccess(name) != nil || varHandleBehaviors.contains(name)
    case "java/lang/invoke/MethodHandles":
        return isStatic && ["lookup", "privateLookupIn", "arrayElementVarHandle", "byteArrayViewVarHandle"].contains(name)
    case "java/lang/invoke/MethodHandles$Lookup": return !isStatic && name == "findVarHandle"
    default: return false
    }
}

extension MethodEmitter {
    /// See `isVarHandleHook`.
    mutating func emitVarHandleHook(
        name: String, descriptor: String, parsed: ParsedMethodDescriptor, depth: inout Int, offset: Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        syncLine(at: offset)
        switch name {
        case "lookup", "privateLookupIn":
            for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
            declares.insert("declare ptr @spacebound_method_lookup()")
            let lookup = fresh("%mhl")
            emit("  \(lookup) = call ptr @spacebound_method_lookup()")
            pushPtr(lookup, depth: &depth)
        case "findVarHandle":
            // A field of `Thread`; see `threadStaticFunction`.
            if classFile.thisClass == "java/util/concurrent/atomic/Striped64",
                let pushed = instructions(before: offset, count: 3),
                case .class(let index)? = try loadedConstant(pushed[pushed.startIndex]),
                try utf8(at: index) == threadOwner
            {
                for _ in 0..<4 { _ = try popSlot(depth: &depth) }
                pushPtr("null", depth: &depth)
                return
            }
            let field = try constantField(at: offset, pushed: 3, use: "Lookup.findVarHandle")
            let kind = try accessKind(field.descriptor, offset: offset)
            for _ in 0..<4 { _ = try popSlot(depth: &depth) }
            emitNewVarHandle(kind: Int(kind), byteOffset: field.byteOffset, depth: &depth)
        case "arrayElementVarHandle":
            guard let array = try constantClass(before: offset), array.hasPrefix("[") else {
                throw fail("MethodHandles.arrayElementVarHandle needs a constant array class")
            }
            let kind = try accessKind(String(array.dropFirst()), offset: offset)
            _ = try popSlot(depth: &depth)
            emitNewVarHandle(kind: Int(kind) + 1, byteOffset: arrayHeaderSize, depth: &depth)
        case "byteArrayViewVarHandle":
            let kind = try byteViewKind(offset: offset)
            for _ in 0..<2 { _ = try popSlot(depth: &depth) }
            emitNewVarHandle(kind: kind, byteOffset: 0, depth: &depth)
        case _ where varHandleBehaviors.contains(name):
            break
        case _ where varHandleFences.contains(name):
            emit("  fence seq_cst")
        default:
            guard let access = varHandleAccess(name) else { throw fail("internal error: no VarHandle.\(name)") }
            // An element of a `byte[]` itself has no handle; see `accessKind`.
            if descriptor.hasPrefix("([B") {
                try emitByteViewAccess(access, name: name, descriptor: descriptor, depth: &depth, offset: offset)
                return
            }
            try emitVarHandleAccess(access, name: name, parsed: parsed, depth: &depth, offset: offset)
        }
    }

    /// Letter of the values a handle holds, as `spacebound_var_handle_new`
    /// takes it. Narrower values have other sizes here than in the JDK.
    private func accessKind(_ descriptor: String, offset: Int) throws -> UInt8 {
        switch descriptor.first {
        case "I": return UInt8(ascii: "I")
        case "J": return UInt8(ascii: "P")
        case "L", "[": return UInt8(ascii: "R")
        default:
            throw UnsupportedDiagnostic(
                context: methodContext, offset: offset,
                message: "a VarHandle for \(descriptor) values is not supported, only for int, long and references")
        }
    }

    private mutating func emitNewVarHandle(kind: Int, byteOffset: Int, depth: inout Int) {
        declares.insert("declare ptr @spacebound_var_handle_new(i32, i64)")
        let handle = fresh("%vh")
        emit("  \(handle) = call ptr @spacebound_var_handle_new(i32 \(kind), i64 \(byteOffset))")
        pushPtr(handle, depth: &depth)
    }

    private mutating func emitVarHandleAccess(
        _ access: VarHandleAccess, name: String, parsed: ParsedMethodDescriptor, depth: inout Int, offset: Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        let isArray: Bool
        if case .array? = parsed.parameters.first { isArray = true } else { isArray = false }
        let valueCount =
            switch access {
            case .get: 0
            case .set, .update: 1
            case .compareAndSet, .compareAndExchange: 2
            }
        guard parsed.parameters.count == valueCount + (isArray ? 2 : 1) else {
            throw fail("VarHandle.\(name) is supported for instance fields and array elements only")
        }
        // The call site's own types say what it moves.
        guard let moved = valueCount == 0 ? parsed.returns : parsed.parameters.last else {
            throw fail("VarHandle.\(name) needs a result type")
        }
        let type: String
        let kind: UInt8
        switch moved {
        case .int: (type, kind) = ("i32", UInt8(ascii: "I"))
        case .long: (type, kind) = ("i64", UInt8(ascii: "P"))
        case .object, .array: (type, kind) = ("ptr", UInt8(ascii: "R"))
        default: throw fail("VarHandle.\(name) is supported for int, long and reference values only")
        }
        if case .update(let op) = access, op != "xchg", type == "ptr" {
            throw fail("VarHandle.\(name) needs a number")
        }
        var values: [String] = []
        for _ in 0..<valueCount {
            let value =
                switch type {
                case "i32": try popIntSlot(depth: &depth)
                case "i64": try popLongSlot(depth: &depth)
                default: try popRefSlot(depth: &depth)
                }
            values.insert(value, at: 0)
        }
        let address: String
        let element = isArray
            ? try emitArrayAddress(
                opcode: type == "i32" ? .iaload : type == "i64" ? .laload : .aaload, depth: &depth, offset: offset).ptr
            : try popReceiverNonNull(depth: &depth, offset: offset)
        let handle = try popRefSlot(depth: &depth)
        declares.insert("declare i64 @spacebound_var_handle_offset(ptr, i32)")
        let fieldOffset = fresh("%vho")
        emit(
            "  \(fieldOffset) = call i64 @spacebound_var_handle_offset(ptr \(handle), i32 \(kind + (isArray ? 1 : 0)))")
        emitPendingCheck(at: offset)
        if isArray {
            address = element
        } else {
            address = fresh("%vha")
            emit("  \(address) = getelementptr i8, ptr \(element), i64 \(fieldOffset)")
        }
        let align = type == "i32" ? 4 : 8
        var result = fresh("%vhr")
        switch access {
        case .get:
            emit(atomicLoadLine(result: result, type: type, address: address))
        case .set:
            emit(atomicStoreLine(type: type, value: values[0], address: address))
        case .update(let op):
            emit("  \(result) = atomicrmw \(op) ptr \(address), \(type) \(values[0]) seq_cst, align \(align)")
        case .compareAndSet, .compareAndExchange:
            emit(
                "  \(result) = cmpxchg ptr \(address), \(type) \(values[0]), \(type) \(values[1]) seq_cst seq_cst, align \(align)"
            )
            let part = fresh("%vhp")
            emit("  \(part) = extractvalue { \(type), i1 } \(result), \(access == .compareAndSet ? 1 : 0)")
            result = part
            if access == .compareAndSet {
                result = fresh("%vhb")
                emit("  \(result) = zext i1 \(part) to i32")
            }
        }
        // javac gives a call whose result is unused no result.
        guard parsed.returns != nil, access != .set else { return }
        switch access == .compareAndSet ? "i32" : type {
        case "i32": pushIntValue(result, depth: &depth)
        case "i64":
            emit("  store i64 \(result), ptr \(slot(depth))")
            depth += 1
        default: pushPtr(result, depth: &depth)
        }
    }

    /// What a handle on numbers in a `byte[]` holds: the letter of their type,
    /// plus 256 when the lowest byte comes first.
    private func byteViewKind(offset: Int) throws -> Int {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        guard let pushed = instructions(before: offset, count: 2), let order = pushed.last,
            case .class(let index)? = try loadedConstant(pushed[pushed.startIndex]),
            let type = try utf8(at: index).dropFirst().first?.asciiValue
        else { throw fail("MethodHandles.byteArrayViewVarHandle needs a constant array class") }
        // The machines that Spacebound compiles for have the lowest byte first.
        switch try memberName(of: order) {
        case "LITTLE_ENDIAN", "nativeOrder": return Int(type) + 256
        case "BIG_ENDIAN": return Int(type)
        default: throw fail("MethodHandles.byteArrayViewVarHandle needs a constant ByteOrder")
        }
    }

    /// The name of the field that an instruction reads or the method that it calls.
    private func memberName(of insn: Instruction) throws -> String? {
        guard case .constantPool(let index) = insn.operand else { return nil }
        switch try poolEntry(index) {
        case .fieldref(_, let nameAndTypeIndex), .methodref(_, let nameAndTypeIndex):
            return try nameAndType(at: nameAndTypeIndex).0
        default: return nil
        }
    }

    private mutating func emitByteViewAccess(
        _ access: VarHandleAccess, name: String, descriptor: String, depth: inout Int, offset: Int
    ) throws {
        let ends = access == .get ? ("([BI)", "") : ("([BI", ")V")
        guard access == .get || access == .set, descriptor.hasPrefix(ends.0), descriptor.hasSuffix(ends.1),
            case let types = descriptor.dropFirst(ends.0.count).dropLast(ends.1.count).utf8, types.count == 1,
            // javac gives a call whose result is unused no result.
            let type = types.first, "SCIJFD".utf8.contains(type) || access == .get && type == UInt8(ascii: "V")
        else {
            throw UnsupportedDiagnostic(
                context: methodContext, offset: offset,
                message: "VarHandle.\(name)\(descriptor) is not supported on a view of a byte[]")
        }
        let value = access == .set ? try popSlot(depth: &depth) : nil
        let index = try popIntSlot(depth: &depth)
        let bytes = try popRefSlot(depth: &depth)
        let handle = try popRefSlot(depth: &depth)
        if let value {
            declares.insert("declare void @spacebound_byte_view_set(ptr, ptr, i32, i32, i64)")
            emit("  call void @spacebound_byte_view_set(ptr \(handle), ptr \(bytes), i32 \(index), i32 \(type), i64 \(value))")
        } else {
            declares.insert("declare i64 @spacebound_byte_view_get(ptr, ptr, i32, i32)")
            let result = fresh("%vhb")
            emit(
                "  \(result) = call i64 @spacebound_byte_view_get(ptr \(handle), ptr \(bytes), i32 \(index), i32 \(type))")
            if type != UInt8(ascii: "V") {
                emit("  store i64 \(result), ptr \(slot(depth))")
                depth += 1
            }
        }
        emitPendingCheck(at: offset)
    }
}
