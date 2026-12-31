import Analysis
import ClassFile

let varHandleOwner = "java/lang/invoke/VarHandle"

/// What a handle leads to, as in `spacebound_var_handle_new`: the letter of
/// the type, plus one of these for anything but an instance field.
let varHandleOfArray = 256
let varHandleOfStatic = 512
let varHandleOfView = 1024
let varHandleLowestFirst = 2048
let varHandleOfBuffer = 4096

extension MemoryType {
    /// Any reference has the letter L.
    fileprivate var handleKind: UInt8 { kind == "[" ? UInt8(ascii: "L") : kind.asciiValue ?? 0 }

    fileprivate var arrayLoad: Opcode {
        switch kind {
        case "Z", "B": return .baload
        case "C": return .caload
        case "S": return .saload
        case "I": return .iaload
        case "F": return .faload
        case "J": return .laload
        case "D": return .daload
        default: return .aaload
        }
    }
}

/// What a call on a `VarHandle` does to the memory it names. Every access is
/// at least as strong as its method asks for.
enum VarHandleAccess: Equatable {
    case get, set, compareAndSet, compareAndExchange
    /// An LLVM `atomicrmw` operator that returns the old value.
    case update(String)

    /// Its number in the runtime.
    fileprivate var number: Int {
        switch self {
        case .get: 0
        case .set: 1
        case .compareAndSet: 2
        case .compareAndExchange: 3
        case .update(let name): 4 + (["xchg", "add", "and", "or", "xor"].firstIndex(of: name) ?? 0)
        }
    }
}

private func typeLetter(_ type: String) -> Int {
    type == "V" ? Int(UInt8(ascii: "V")) : Int(MemoryType(type).handleKind)
}

private let byteBuffers: Set<String> = ["Ljava/nio/ByteBuffer;", "Ljava/nio/MappedByteBuffer;"]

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
/// `isLoaded` says that the program has the class of method handles too, which
/// makes objects of its own for `lookup`.
func isVarHandleHook(owner: String, name: String, isStatic: Bool, isLoaded: Bool) -> Bool {
    switch owner {
    case varHandleOwner:
        return isStatic ? varHandleFences.contains(name) : varHandleAccess(name) != nil || varHandleBehaviors.contains(name)
    case "java/lang/invoke/MethodHandles":
        return isStatic && (["arrayElementVarHandle", "byteArrayViewVarHandle", "byteBufferViewVarHandle"].contains(name)
            || !isLoaded && ["lookup", "privateLookupIn"].contains(name))
    case "java/lang/invoke/ConstantBootstraps":
        return isStatic && ["fieldVarHandle", "staticFieldVarHandle", "arrayVarHandle"].contains(name)
    case "java/lang/invoke/MethodHandles$Lookup":
        return !isStatic && ["findVarHandle", "findStaticVarHandle", "unreflectVarHandle"].contains(name)
    case "jdk/internal/invoke/MhUtil":
        return isStatic && name == "findVarHandle"
    default: return false
    }
}

extension MethodEmitter {
    /// See `isVarHandleHook`.
    mutating func emitVarHandleHook(
        owner: String, name: String, descriptor: String, parsed: ParsedMethodDescriptor, depth: inout Int,
        offset: Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        if owner == "jdk/internal/invoke/MhUtil" {
            try emitMhUtilFindVarHandle(parsed: parsed, depth: &depth, offset: offset)
            return
        }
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
            guard let field = try? constantField(at: offset, pushed: 3, use: "Lookup.findVarHandle") else {
                try emitFindVarHandle(isStatic: false, depth: &depth, offset: offset)
                return
            }
            for _ in 0..<4 { _ = try popSlot(depth: &depth) }
            emitNewVarHandle(field.descriptor, shape: 0, byteOffset: field.byteOffset, depth: &depth)
        case "findStaticVarHandle":
            try emitFindVarHandle(isStatic: true, depth: &depth, offset: offset)
        case "fieldVarHandle", "staticFieldVarHandle":
            let type = try popRefSlot(depth: &depth)
            let owner = try popRefSlot(depth: &depth)
            // `VarHandle.class`
            _ = try popRefSlot(depth: &depth)
            let field = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            declares.insert("declare ptr @spacebound_var_handle_find(ptr, ptr, ptr, i32)")
            let handle = fresh("%vhb")
            emit("  \(handle) = call ptr @spacebound_var_handle_find(ptr \(owner), ptr \(field), ptr \(type), i32 \(name == "fieldVarHandle" ? 0 : 1))")
            pushPtr(handle, depth: &depth)
            emitPendingCheck(at: offset)
        case "arrayVarHandle":
            let array = try popRefSlot(depth: &depth)
            for _ in 0..<3 { _ = try popRefSlot(depth: &depth) }
            declares.insert("declare ptr @spacebound_var_handle_of_array(ptr)")
            let handle = fresh("%vhe")
            emit("  \(handle) = call ptr @spacebound_var_handle_of_array(ptr \(array))")
            pushPtr(handle, depth: &depth)
            emitPendingCheck(at: offset)
        case "unreflectVarHandle":
            let field = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            declares.insert("declare ptr @spacebound_var_handle_of_field(ptr)")
            let handle = fresh("%vhu")
            emit("  \(handle) = call ptr @spacebound_var_handle_of_field(ptr \(field))")
            pushPtr(handle, depth: &depth)
            emitPendingCheck(at: offset)
        case "arrayElementVarHandle":
            let array = try popRefSlot(depth: &depth)
            declares.insert("declare ptr @spacebound_var_handle_of_array(ptr)")
            let handle = fresh("%vhe")
            emit("  \(handle) = call ptr @spacebound_var_handle_of_array(ptr \(array))")
            pushPtr(handle, depth: &depth)
            emitPendingCheck(at: offset)
        case "byteArrayViewVarHandle", "byteBufferViewVarHandle":
            let shape = varHandleOfView + (name == "byteBufferViewVarHandle" ? varHandleOfBuffer : 0)
            if let kind = try? byteViewKind(offset: offset) {
                for _ in 0..<2 { _ = try popSlot(depth: &depth) }
                emitNewVarHandle(kind: shape + kind, byteOffset: 0, depth: &depth)
            } else {
                let order = try popRefSlot(depth: &depth)
                let view = try popRefSlot(depth: &depth)
                declares.insert("declare ptr @spacebound_var_handle_of_byte_view(ptr, ptr, i32)")
                let handle = fresh("%vhb")
                emit("  \(handle) = call ptr @spacebound_var_handle_of_byte_view(ptr \(view), ptr \(order), i32 \(shape))")
                pushPtr(handle, depth: &depth)
                emitPendingCheck(at: offset)
            }
        case _ where varHandleBehaviors.contains(name):
            break
        case _ where varHandleFences.contains(name):
            emit("  fence seq_cst")
        default:
            guard let access = varHandleAccess(name) else { throw fail("internal error: no VarHandle.\(name)") }
            guard let types = splitRawDescriptor(descriptor) else {
                throw fail("internal error: descriptor of VarHandle.\(name)")
            }
            // javac gives a call whose result is unused no result, so a `get`
            // on a field does not say what it would move. Nothing is read; the
            // handle and the object are still checked.
            if access == .get, types.ret == "V", types.params.count < 2, types.params.first?.hasPrefix("[") != true
            {
                try emitDiscardedFieldGet(hasObject: types.params.count == 1, depth: &depth, offset: offset)
                return
            }
            // Numbers of other types in a `byte[]` are a view of its bytes.
            let moved = access == .get ? types.ret : types.params.last ?? ""
            if types.params.first == "[B" && moved != "B" || types.params.first.map(byteBuffers.contains) == true && types.params.count > 1 {
                try emitViewAccess(access, name: name, types: types, depth: &depth, offset: offset)
                return
            }
            try emitVarHandleAccess(access, name: name, types: types, depth: &depth, offset: offset)
        }
    }

    /// JDK 25's helper around Lookup.findVarHandle. The three-argument form
    /// looks the field up in the lookup's class, which in a static initializer
    /// is the class itself.
    private mutating func emitMhUtilFindVarHandle(
        parsed: ParsedMethodDescriptor, depth: inout Int, offset: Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        let count = parsed.parameters.count
        if count == 4 {
            guard let field = try? constantField(at: offset, pushed: 3, use: "MhUtil.findVarHandle") else {
                throw fail("MhUtil.findVarHandle needs a constant field class and name")
            }
            for _ in 0..<4 { _ = try popSlot(depth: &depth) }
            emitNewVarHandle(field.descriptor, shape: 0, byteOffset: field.byteOffset, depth: &depth)
            return
        }
        guard count == 3,
            let pushed = instructions(before: offset, count: 3),
            case .string(let nameIndex)? = try loadedConstant(pushed[pushed.startIndex + 1])
        else {
            throw fail("MhUtil.findVarHandle needs a constant field name")
        }
        let fieldName = try utf8(at: nameIndex)
        let owner = classFile.thisClass
        consultedLayouts.insert(owner)
        let fields = try layout(of: owner).fields
        guard let entry = fields.first(where: { $0.key.hasPrefix(fieldName + ":") }) else {
            throw fail("MhUtil.findVarHandle: no field \(fieldName) in \(dotted(owner))")
        }
        let descriptor = String(entry.key.dropFirst(fieldName.count + 1))
        for _ in 0..<3 { _ = try popSlot(depth: &depth) }
        emitNewVarHandle(descriptor, shape: 0, byteOffset: entry.value.byteOffset, depth: &depth)
    }

    /// A handle on a field that only the running program knows, from the
    /// data about its class.
    private mutating func emitFindVarHandle(isStatic: Bool, depth: inout Int, offset: Int) throws {
        let type = try popRefSlot(depth: &depth)
        let name = try popRefSlot(depth: &depth)
        let owner = try popRefSlot(depth: &depth)
        _ = try popRefSlot(depth: &depth)
        declares.insert("declare ptr @spacebound_var_handle_find(ptr, ptr, ptr, i32)")
        let handle = fresh("%vhf")
        emit(
            "  \(handle) = call ptr @spacebound_var_handle_find(ptr \(owner), ptr \(name), ptr \(type), i32 \(isStatic ? 1 : 0))")
        pushPtr(handle, depth: &depth)
        emitPendingCheck(at: offset)
    }

    /// See the caller. The handle is the receiver, below the object if any.
    private mutating func emitDiscardedFieldGet(hasObject: Bool, depth: inout Int, offset: Int) throws {
        if hasObject { _ = try popReceiverNonNull(depth: &depth, offset: offset) }
        _ = try emitNullCheck(try popSlot(depth: &depth), offset: offset)
        emit("  fence seq_cst")
    }

    private mutating func emitNewVarHandle(
        _ descriptor: String, shape: Int, byteOffset: Int, depth: inout Int
    ) {
        emitNewVarHandle(
            kind: shape + Int(MemoryType(descriptor).handleKind), byteOffset: byteOffset, depth: &depth)
    }

    private mutating func emitNewVarHandle(kind: Int, byteOffset: Int, depth: inout Int) {
        declares.insert("declare ptr @spacebound_var_handle_new(i32, i64)")
        let handle = fresh("%vh")
        emit("  \(handle) = call ptr @spacebound_var_handle_new(i32 \(kind), i64 \(byteOffset))")
        pushPtr(handle, depth: &depth)
    }

    private mutating func emitVarHandleAccess(
        _ access: VarHandleAccess, name: String, types: (params: [String], ret: String), depth: inout Int, offset: Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        let valueCount =
            switch access {
            case .get: 0
            case .set, .update: 1
            case .compareAndSet, .compareAndExchange: 2
            }
        // A static field, an instance field, or an element of an array.
        let places = types.params.count - valueCount
        let isArray = places == 2 && types.params[0].hasPrefix("[")
        guard places == 0 || places == 1 || isArray else {
            throw fail("VarHandle.\(name) is supported for fields and array elements only")
        }
        // The call site's own types say what it moves. The two values of a
        // comparison can differ when one of them is null. An element that is
        // read and dropped has the type of the array.
        let moved =
            valueCount == 0
            ? (isArray && types.ret == "V" ? String(types.params[0].dropFirst()) : types.ret)
            : types.params.last ?? ""
        guard moved != "V" else { throw fail("VarHandle.\(name) needs a result type") }
        let type = MemoryType(moved)
        let shape = isArray ? varHandleOfArray : places == 0 ? varHandleOfStatic : 0
        let kind = shape + Int(type.handleKind)
        let start = depth
        var done: String?
        if !isArray {
            done = try emitConvertingAccess(
                access, types: types, kind: kind, hasObject: places == 1, depth: start, offset: offset)
        }
        defer {
            if let done {
                emit("  br label %\(done)")
                emit("\(done):")
            }
        }
        var values: [String] = []
        for _ in 0..<valueCount { values.insert(try popMemoryValue(type, depth: &depth), at: 0) }
        let object: String
        switch places {
        case 0: object = "null"
        case 1: object = try popReceiverNonNull(depth: &depth, offset: offset)
        default:
            object = try emitArrayAddress(opcode: type.arrayLoad, depth: &depth, offset: offset).ptr
        }
        let handle = try popRefSlot(depth: &depth)
        declares.insert("declare i64 @spacebound_var_handle_offset(ptr, i32)")
        let fieldOffset = fresh("%vho")
        emit("  \(fieldOffset) = call i64 @spacebound_var_handle_offset(ptr \(handle), i32 \(kind))")
        emitPendingCheck(at: offset)
        var address = object
        if !isArray {
            address = fresh("%vha")
            // The offset of a static field is its address.
            emit(places == 0 ? "  \(address) = inttoptr i64 \(fieldOffset) to ptr"
                : "  \(address) = getelementptr i8, ptr \(object), i64 \(fieldOffset)")
        }
        let result: String
        switch access {
        case .get:
            result = fresh("%vhr")
            type.loadLines(into: result, from: address, isVolatile: true).forEach { emit($0) }
        case .set:
            type.storeLines(values[0], to: address, temporary: fresh("%vhs"), isVolatile: true).forEach { emit($0) }
            if type.stored == "ptr" { emitCard(at: address) }
            return
        case .update(let op):
            if op != "xchg", ["L", "[", "Z"].contains(type.kind) && op == "add" || ["L", "[", "F", "D"].contains(type.kind) && op != "add" {
                throw fail("VarHandle.\(name) needs a number")
            }
            if op == "add", type.kind == "F" || type.kind == "D" {
                result = fresh("%vhr")
                let function = type.kind == "F" ? "spacebound_float_get_and_add" : "spacebound_double_get_and_add"
                declares.insert("declare \(type.stored) @\(function)(ptr, \(type.stored))")
                emit("  \(result) = call \(type.stored) @\(function)(ptr \(address), \(type.stored) \(values[0]))")
            } else {
                result = emitUpdate(op, of: type, at: address, by: values[0])
            }
        case .compareAndSet, .compareAndExchange:
            result = emitCompareAndSwap(
                type, at: address, expected: values[0], new: values[1], answersFound: access == .compareAndExchange)
        }
        // javac gives a call whose result is unused no result.
        guard types.ret != "V" else { return }
        pushMemoryValue(result, access == .compareAndSet ? MemoryType("Z") : type, depth: &depth)
    }

    /// The types of the call can differ from that of the field, as in
    /// `COUNTER.getAndAdd(this, 1)` for a `long`. The runtime converts the
    /// values then. Leaves the emitter where the types are the same; the
    /// code there ends with a jump to the label that this returns.
    private mutating func emitConvertingAccess(
        _ access: VarHandleAccess, types: (params: [String], ret: String), kind: Int, hasObject: Bool, depth: Int,
        offset: Int
    ) throws -> String {
        let operation = access.number
        let bottom = depth - types.params.count - 1
        let same = fresh("vhsame"), other = fresh("vhother"), done = fresh("vhdone")
        let handle = fresh("%vhc"), matches = fresh("%vhm"), isSame = fresh("%vhi")
        declares.insert("declare i32 @spacebound_var_handle_matches(ptr, i32)")
        declares.insert("declare i64 @spacebound_var_handle_convert(ptr, ptr, i32, i32, i64, i64)")
        emit("  \(handle) = load ptr, ptr \(slot(bottom))")
        emit("  \(matches) = call i32 @spacebound_var_handle_matches(ptr \(handle), i32 \(kind))")
        emit("  \(isSame) = icmp ne i32 \(matches), 0")
        emit("  br i1 \(isSame), label %\(same), label %\(other)")
        emit("\(other):")
        var object = "null"
        if hasObject {
            object = fresh("%vhj")
            emit("  \(object) = load ptr, ptr \(slot(bottom + 1))")
        }
        var values = ["0", "0"], letters = operation
        for (index, type) in types.params.dropFirst(hasObject ? 1 : 0).enumerated() {
            values[index] = fresh("%vhw")
            emit("  \(values[index]) = load i64, ptr \(slot(bottom + 1 + (hasObject ? 1 : 0) + index))")
            letters |= typeLetter(type) << (8 * (index + 1))
        }
        letters |= typeLetter(types.ret) << 24
        let result = fresh("%vhx")
        emit(
            "  \(result) = call i64 @spacebound_var_handle_convert(ptr \(handle), ptr \(object), i32 \(kind & ~0xff), i32 \(letters), i64 \(values[0]), i64 \(values[1]))"
        )
        if types.ret != "V" { emit("  store i64 \(result), ptr \(slot(bottom))") }
        emitPendingCheck(at: offset)
        emit("  br label %\(done)")
        emit("\(same):")
        return done
    }

    /// What a handle on numbers in a `byte[]` or `ByteBuffer` holds.
    private func byteViewKind(offset: Int) throws -> Int {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        guard let pushed = instructions(before: offset, count: 2), let order = pushed.last,
            case .class(let index)? = try loadedConstant(pushed[pushed.startIndex]),
            let type = try utf8(at: index).dropFirst().first?.asciiValue
        else { throw fail("a view of bytes needs a constant array class") }
        // The machines that Spacebound compiles for have the lowest byte first.
        switch try memberName(of: order) {
        case "LITTLE_ENDIAN", "nativeOrder": return Int(type) + varHandleLowestFirst
        case "BIG_ENDIAN": return Int(type)
        default: throw fail("a view of bytes needs a constant ByteOrder")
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

    /// Numbers in the bytes of an array or a buffer. The runtime checks the
    /// place, and converts the values if the call has other types.
    private mutating func emitViewAccess(
        _ access: VarHandleAccess, name: String, types: (params: [String], ret: String), depth: inout Int, offset: Int
    ) throws {
        let moved = types.params.dropFirst(2)
        guard types.params.count >= 2, ["I", "S", "B", "C"].contains(types.params[1]), moved.count <= 2 else {
            throw fail("VarHandle.\(name) on a view of bytes needs an index", at: offset)
        }
        // The operation, whether it is more than a plain one, what holds the
        // bytes, and a letter for the type of each value and of the result.
        var letters = access.number + (["get", "set"].contains(name) ? 0 : 16)
        var values = ["0", "0"]
        for (position, type) in moved.enumerated().reversed() {
            values[position] = try popSlot(depth: &depth)
            letters |= typeLetter(type) << (8 * (position + 1))
        }
        letters |= typeLetter(types.ret) << 24
        let index = try popIntSlot(depth: &depth)
        let isBuffer = types.params[0] != "[B"
        let holder = isBuffer ? try emitNullCheck(try popSlot(depth: &depth), offset: offset) : try popRefSlot(depth: &depth)
        var bytes = holder, place = "0", length = "0", isReadOnly = "0"
        if isBuffer {
            letters |= 32
            func load(_ key: String, of owner: String, as type: String, emitter: inout MethodEmitter) throws -> String {
                let address = try emitter.fieldAddress(key, of: owner, in: holder, offset: offset)
                let value = emitter.fresh("%vwf")
                emitter.emit("  \(value) = load \(type), ptr \(address)")
                return value
            }
            bytes = try load("hb:[B", of: "java/nio/ByteBuffer", as: "ptr", emitter: &self)
            place = try load("address:J", of: "java/nio/Buffer", as: "i64", emitter: &self)
            length = try load("limit:I", of: "java/nio/Buffer", as: "i32", emitter: &self)
            let flag = try load("isReadOnly:Z", of: "java/nio/ByteBuffer", as: "i8", emitter: &self)
            isReadOnly = fresh("%vwf")
            emit("  \(isReadOnly) = zext i8 \(flag) to i32")
        }
        let handle = try popRefSlot(depth: &depth)
        declares.insert("declare i64 @spacebound_view_access(ptr, ptr, i64, i32, i32, i32, i32, i64, i64, ptr)")
        let (label, count) = stringConstant(name, prefix: ".vhn")
        let result = fresh("%vwr")
        emit(
            "  \(result) = call i64 @spacebound_view_access(ptr \(handle), ptr \(bytes), i64 \(place), i32 \(length), i32 \(isReadOnly), i32 \(index), i32 \(letters), i64 \(values[0]), i64 \(values[1]), ptr \(constPtr(label, count)))"
        )
        if types.ret != "V" {
            emit("  store i64 \(result), ptr \(slot(depth))")
            depth += 1
        }
        emitPendingCheck(at: offset)
    }
}
