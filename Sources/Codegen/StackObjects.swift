import Analysis
import ClassFile

/// Objects that live in the frame of a method instead of the heap.
///
/// An object that no other object, static field or thread can hold is gone when
/// the method that makes it returns. Its memory can be part of the frame. That
/// takes a look at the methods that get it as an argument too, so this reads
/// all methods of the program before their code is written: once each for what
/// they do with their arguments and the objects that they make, and then the
/// results together, since methods call each other.
///
/// A method can also make an object only to return it. Where the caller keeps
/// such an object to itself, it calls a second version of the method, which
/// makes the object in memory of the caller: `intoSuffix`.
///
/// The collector finds what these objects refer to as it does all references
/// on a stack. Nothing in the heap refers to them.
public struct StackObjects: Sendable {
    /// Where one version of a method has its objects, by the offsets of the
    /// instructions that make them.
    struct Places: Sendable, Equatable {
        var new: [Int: Place] = [:]
        var calls: [Int: Call] = [:]
        /// Calls through a table whose receiver was made in the method, so that
        /// only this one can run.
        var targets: [Int: MethodRef] = [:]
        var isEmpty: Bool { new.isEmpty && calls.isEmpty && targets.isEmpty }
    }

    enum Place: Sendable, Equatable {
        /// Memory of the frame.
        case frame
        /// The memory that the caller has for the result.
        case result
    }

    /// A call of the second version of a method.
    struct Call: Sendable, Equatable {
        let size: Int
        let place: Place
        /// Whether an argument can be the object that was in the same memory
        /// before. The new one then moves there after the call.
        let replacesArgument: Bool
        /// The method that makes the object, if the receiver has the class
        /// that the call can only guess. Another receiver gets a normal call.
        var guess: MethodRef?
    }

    var places: [MethodRef: Places] = [:]
    /// The methods that have a second version, and its places.
    var into: [MethodRef: Places] = [:]
    /// Why the objects that stay in the heap do, by a name for the reason.
    /// For build statistics.
    public internal(set) var rejections: [String: Int] = [:]

    static let intoSuffix = ".into"
    /// Larger objects are rare, and a method that calls itself needs all of
    /// its frames at once.
    static let largestObject = 256
    static let largestFrame = 1024

    /// Methods that place at least one object in a frame (or a caller's frame),
    /// for build statistics.
    public var placedMethodCount: Int {
        places.values.filter { !$0.new.isEmpty || !$0.calls.isEmpty }.count + into.count
    }

    /// Objects placed in frames instead of the heap, for build statistics.
    public var placedObjectCount: Int {
        (Array(places.values) + Array(into.values)).reduce(0) { $0 + $1.new.count }
    }

    /// What the code of the module of a class depends on.
    public func signature(ofMethods methods: [MethodInfo], in className: String) -> [String] {
        var parts: [String] = []
        for method in methods {
            let ref = MethodRef(className: className, name: method.name, descriptor: method.descriptor)
            for (kind, table) in [("stack", places), ("into", into)] {
                guard let found = table[ref] else { continue }
                let new = found.new.sorted { $0.key < $1.key }.map { "\($0.key)\($0.value)" }
                let calls = found.calls.sorted { $0.key < $1.key }.map {
                    "\($0.key)\($0.value.place)\($0.value.size)\($0.value.replacesArgument)\($0.value.guess?.className ?? "")"
                }
                let targets = found.targets.sorted { $0.key < $1.key }.map { "\($0.key)\($0.value.className)" }
                parts.append(
                    "\(kind):\(ref.name)\(ref.descriptor):" + [new, calls, targets].map { $0.joined(separator: ",") }.joined(separator: ":"))
            }
        }
        return parts
    }
}

/// A set of origins of a value: arguments of the method, and instructions that
/// make an object. The empty set is null.
private typealias Origins = UInt64
/// Any other object.
private let unknown: Origins = 1 << 63

private let callText = Array(" call ".utf8)
private let firstValue = Array("(ptr %".utf8)
private let nextValue = Array(", ptr %".utf8)

extension Instruction {
    fileprivate var isStaticCall: Bool { opcode == .invokestatic }
}

/// What one method does with its arguments and with the objects that it makes.
struct ObjectUse: Sendable {
    struct New: Sendable {
        let origin: Int
        let offset: Int
        let className: String
        let size: Int
        /// The origins of all values that the method can still use here.
        let live: UInt64
    }

    /// A call through the table of the receiver.
    struct Virtual: Sendable, Hashable {
        let owner: String
        /// The name of the entry in the table.
        let slot: String
        let descriptor: String
        /// Whether something without a summary can get the arguments: a proxy,
        /// a lambda or an object of the runtime. None of them is an object
        /// that this follows, so as a receiver those are safe.
        let argumentsEscape: Bool
        var signature: String { slot + descriptor }
    }

    enum Target: Sendable {
        case method(MethodRef)
        case virtual(Virtual)
        /// A function of the runtime that keeps no argument.
        case reader
    }

    struct Call: Sendable {
        let origin: Int?
        let offset: Int
        let target: Target
        /// For each argument, the receiver included.
        let arguments: [UInt64]
        /// The origins of all values that the method can use after the call.
        let live: UInt64
    }

    let ref: MethodRef
    /// The number of arguments, the receiver included.
    let arguments: Int
    var new: [New] = []
    var calls: [Call] = []
    /// What the heap, a thread or code without a summary can have.
    var escaped: UInt64 = 0
    var returned: UInt64 = 0
    /// For build statistics: every `new` that has an origin, the first thing
    /// in this method that let an origin escape, and the allocations that no
    /// origin stands for.
    var sites: [(origin: Int, offset: Int)] = []
    var reasons: [Int: String] = [:]
    var untracked: [String: Int] = [:]
    /// Nothing here to follow: the solver leaves the method out, as if it had
    /// no record.
    var isOnlyCounted = false

    mutating func escape(_ origins: UInt64, _ reason: String) {
        var added = origins & ~escaped & ~(1 << 63)
        while added != 0 {
            reasons[added.trailingZeroBitCount] = reason
            added &= added - 1
        }
        escaped |= origins
    }
}

/// What is known about the calls of one class, by their constants. The methods
/// of a class call the same ones again and again.
struct CallCache {
    struct Name {
        let owner: String
        let name: String
        let descriptor: String
        let parameters: [JvmType]
        let returns: JvmType?
    }

    struct Key: Hashable {
        let opcode: Opcode
        let constant: Int
    }

    fileprivate var names: [Int: Name?] = [:]
    fileprivate var makes: [Key: Bool] = [:]
    fileprivate var targets: [Key: ObjectUse.Target?] = [:]
}

extension MethodEmitter {
    /// See `ObjectUse`. Nil when the method has nothing to tell.
    ///
    /// Whether a call reaches the code of its method depends on many rules, as
    /// the runtime has methods of its own. So this lets the emitter write the
    /// instruction, and looks at what it wrote.
    mutating func objectUse(_ calls: inout CallCache) -> ObjectUse? {
        guard let first = analysis.blocks.first else { return nil }
        let isStatic = method.accessFlags & 0x0008 != 0
        let types: [JvmType] = (isStatic ? [] : [.object(classFile.thisClass)]) + parsed.parameters
        var use = ObjectUse(
            ref: MethodRef(className: classFile.thisClass, name: method.name, descriptor: method.descriptor),
            arguments: types.count)
        var locals = [Origins](repeating: 0, count: maxLocals)
        var local = 0
        // Origin n is argument n, and the instructions come after them.
        guard types.count < 40 else { return nil }
        for (index, type) in types.enumerated() {
            if canLiveInFrame(type) {
                locals[local] = 1 << UInt64(index)
            } else if type.isReference {
                locals[local] = unknown
                use.escaped |= 1 << UInt64(index)
            }
            local += type.isCategory2 ? 2 : 1
        }
        var origins = types.count
        var originAt: [Int: Int] = [:]
        for insn in code.instructions where insn.opcode == .new_ && origins < 63 {
            originAt[insn.offset] = origins
            if let name = newClassName(insn),
                finalizeOverride(of: name, hierarchy: context.hierarchy) != nil
            {
                use.escape(1 << UInt64(origins), "finalizer")
            }
            use.sites.append((origins, insn.offset))
            origins += 1
        }
        for insn in code.instructions {
            switch insn.opcode {
            case .new_ where originAt[insn.offset] == nil: use.untracked["over_origin_limit", default: 0] += 1
            case .newarray, .anewarray, .multianewarray: use.untracked["array", default: 0] += 1
            default: break
            }
        }
        for insn in code.instructions where origins < 63 && insn.opcode != .invokedynamic {
            guard let target = calledMethod(insn, &calls), let returns = target.returns, canLiveInFrame(returns) else { continue }
            originAt[insn.offset] = origins
            origins += 1
        }
        // Arrays alone are nothing to follow, but they are counted.
        if origins == 0 {
            use.isOnlyCounted = true
            return use.untracked.isEmpty ? nil : use
        }
        // A monitor belongs to the threads.
        if !isStatic, method.accessFlags & 0x0020 != 0 { use.escape(1, "monitor") }

        var entry: [Int: (locals: [Origins], stack: [Origins])] = [first.start: (locals, [])]
        let ranges = instructionRanges()
        let handlers = analysis.blocks.map { block in
            code.exceptionTable.filter { $0.startPC < block.end && block.start < $0.endPC }
        }
        let blockIndex = Dictionary(uniqueKeysWithValues: analysis.blocks.enumerated().map { ($1.start, $0) })
        var changed = true
        func merge(_ start: Int, _ locals: [Origins], _ stack: [Origins]) {
            guard var known = entry[start] else {
                entry[start] = (locals, stack)
                changed = true
                return
            }
            var differs = false
            for index in locals.indices where known.locals[index] | locals[index] != known.locals[index] {
                known.locals[index] |= locals[index]
                differs = true
            }
            for index in stack.indices where known.stack[index] | stack[index] != known.stack[index] {
                known.stack[index] |= stack[index]
                differs = true
            }
            if differs {
                entry[start] = known
                changed = true
            }
        }
        while changed {
            changed = false
            for (index, block) in analysis.blocks.enumerated() {
                guard var (locals, stack) = entry[block.start] else { continue }
                for insn in code.instructions[ranges[index]] {
                    guard let frame = analysis.frames[insn.offset] else { return nil }
                    for handler in handlers[index] where handler.startPC <= insn.offset && insn.offset < handler.endPC {
                        merge(handler.handlerPC, locals, [unknown])
                    }
                    step(insn, frame: frame, origin: originAt[insn.offset], locals: &locals, stack: &stack, &calls)
                }
                for next in block.successors {
                    guard let depth = analysis.entryFrames[next]?.stack.count else { continue }
                    if stack.count > depth { stack.removeLast(stack.count - depth) }
                    while stack.count < depth { stack.append(0) }
                    merge(next, locals, stack)
                }
            }
        }
        // Once more, with all origins known, for what happens to the objects.
        let live = liveLocals(ranges: ranges, handlers: handlers, blockIndex: blockIndex)
        var makers: [(insn: Instruction, frame: Frame, stack: [Origins], locals: Origins)] = []
        for (index, block) in analysis.blocks.enumerated() {
            guard var (locals, stack) = entry[block.start] else { continue }
            for insn in code.instructions[ranges[index]] {
                guard let frame = analysis.frames[insn.offset] else { return nil }
                while stack.count < frame.stack.count { stack.append(0) }
                switch insn.opcode {
                case .putfield: use.escape(stack.last ?? 0, "stored_in_field")
                case .putstatic: use.escape(stack.last ?? 0, "stored_in_static")
                case .aastore: use.escape(stack.last ?? 0, "stored_in_array")
                case .athrow: use.escape(stack.last ?? 0, "thrown")
                case .monitorenter, .monitorexit: use.escape(stack.last ?? 0, "monitor")
                case .areturn:
                    use.returned |= stack.last ?? 0
                case .invokedynamic:
                    if onlyReads(insn) { break }
                    let count = calledMethod(insn, &calls)?.parameters.count ?? stack.count
                    use.escape(stack.suffix(count).reduce(0, |), "invokedynamic")
                case .new_, .invokevirtual, .invokespecial, .invokestatic, .invokeinterface:
                    makers.append((insn, frame, stack, liveOrigins(locals, live[insn.offset])))
                default: break
                }
                step(insn, frame: frame, origin: originAt[insn.offset], locals: &locals, stack: &stack, &calls)
            }
        }
        let made: Origins = originAt.reduce(0) { $0 | 1 << UInt64($1.value) }
        // To write a call takes time. Most of them don't matter.
        for (insn, frame, stack, locals) in makers {
            let origin = originAt[insn.offset]
            if insn.opcode == .new_ {
                guard let origin, use.escaped & 1 << UInt64(origin) == 0 else { continue }
                lines.removeAll(keepingCapacity: true)
                newObject = nil
                var pre = frame
                guard (try? emitInsn(insn, frame: &pre)) != nil, let made = newObject else {
                    use.escape(1 << UInt64(origin), "unsupported_type")
                    continue
                }
                use.new.append(ObjectUse.New(
                    origin: origin, offset: insn.offset, className: made.name, size: made.size,
                    live: stack.reduce(locals, |)))
                continue
            }
            guard let target = calledMethod(insn, &calls) else { return nil }
            let count = target.parameters.count + (insn.opcode == .invokestatic ? 0 : 1)
            let arguments = Array(stack.suffix(count))
            let all = arguments.reduce(0, |)
            let isMade = !insn.isStaticCall && (arguments.first ?? 0) & made != 0
            let makes = origin != nil && canMake(insn, target, ofMadeObject: isMade, &calls)
            if all & ~unknown & ~use.escaped == 0, !makes {
                if let origin { use.escaped |= 1 << UInt64(origin) }
                continue
            }
            if target.name == "<init>", target.owner == "java/lang/Object" || target.owner == "java/lang/Record" { continue }
            // Functions of the runtime that read the first word or the address.
            if target.name == "getClass", target.parameters.isEmpty { continue }
            if target.owner == "java/lang/System" && target.name == "identityHashCode"
                || isComparableClassFor(owner: target.owner, name: target.name, descriptor: target.descriptor)
            { continue }
            let key = CallCache.Key(opcode: insn.opcode, constant: calledConstant(insn) ?? 0)
            let found: ObjectUse.Target?
            if let known = calls.targets[key] {
                found = known
            } else {
                found = reachedMethod(insn, frame: frame, arguments: count)
                calls.targets[key] = .some(found)
            }
            guard let reached = found else {
                use.escape(all, "unknown_callee")
                // The object is not one of those that this follows.
                if let origin { use.escaped |= 1 << UInt64(origin) }
                continue
            }
            use.calls.append(ObjectUse.Call(
                origin: origin, offset: insn.offset, target: reached, arguments: arguments,
                live: stack.dropLast(count).reduce(locals, |)))
        }
        return use
    }

    /// Whether the code for an `invokedynamic` keeps none of its arguments: the
    /// methods of a record, and a `switch` over types.
    private func onlyReads(_ insn: Instruction) -> Bool {
        guard case .invokeDynamic(let index) = insn.operand,
            case .invokeDynamic(let bootstrap, _)? = try? poolEntry(index), bootstrap < classFile.bootstrapMethods.count,
            case .methodHandle(_, let method)? = try? poolEntry(classFile.bootstrapMethods[bootstrap].methodHandleIndex),
            case .methodref(let owner, _)? = try? poolEntry(method), let name = try? className(at: owner)
        else { return false }
        return name == "java/lang/runtime/ObjectMethods" || name == "java/lang/runtime/SwitchBootstraps"
    }

    /// Whether the method that a call names can return an object that it made,
    /// and the call reaches only that one.
    private func canMake(
        _ insn: Instruction, _ target: CallCache.Name, ofMadeObject: Bool, _ calls: inout CallCache
    ) -> Bool {
        if target.name == "iterator" { return true }
        if insn.opcode == .invokeinterface, !ofMadeObject { return false }
        let key = CallCache.Key(opcode: insn.opcode, constant: ofMadeObject ? -1 - (calledConstant(insn) ?? 0) : calledConstant(insn) ?? 0)
        if let known = calls.makes[key] { return known }
        func find() -> Bool {
            let kind: InvokeKind
            switch insn.opcode {
            case .invokestatic: kind = .static
            case .invokespecial: kind = .special
            case .invokevirtual: kind = .virtual
            default: kind = .interface
            }
            guard case .found(let owner, let method) = context.hierarchy.method(
                in: target.owner, name: target.name, descriptor: target.descriptor, kind: kind)
            else { return false }
            if ofMadeObject { return true }
            if insn.opcode == .invokevirtual, method.accessFlags & 0x0002 == 0,
                !context.onlyTarget(owner: target.owner, declaredBy: owner, method: method)
            { return false }
            // One that only calls another one is short.
            guard let code = method.code else { return false }
            return code.instructions.count < 40 || code.instructions.contains { $0.opcode == .new_ }
        }
        let result = find()
        calls.makes[key] = result
        return result
    }

    /// Whether the emitter can ever put an object of the type into a frame.
    private func canLiveInFrame(_ type: JvmType) -> Bool {
        guard case .object(let name) = type else { return false }
        return name != "java/lang/String" && name != "java/lang/Class" && !isRuntimeBox(name)
    }

    private func calledMethod(
        _ insn: Instruction, _ calls: inout CallCache
    ) -> CallCache.Name? {
        guard let index = calledConstant(insn) else { return nil }
        if let known = calls.names[index] { return known }
        let found = calledMethod(at: index)
        calls.names[index] = .some(found)
        return found
    }

    private func newClassName(_ insn: Instruction) -> String? {
        guard insn.opcode == .new_, case .constantPool(let index) = insn.operand,
            case .class(let nameIndex) = try? poolEntry(index)
        else { return nil }
        return try? utf8(at: nameIndex)
    }

    private func calledConstant(_ insn: Instruction) -> Int? {
        switch (insn.opcode, insn.operand) {
        case (.invokevirtual, .constantPool(let at)), (.invokespecial, .constantPool(let at)),
            (.invokestatic, .constantPool(let at)), (.invokeinterface, .invokeInterface(let at, _)),
            (.invokedynamic, .constantPool(let at)), (.invokedynamic, .invokeDynamic(let at)):
            return at
        default: return nil
        }
    }

    private func calledMethod(at index: Int) -> CallCache.Name? {
        guard let entry = try? poolEntry(index) else { return nil }
        var owner = ""
        let member: Int
        switch entry {
        case .methodref(let at, let n), .interfaceMethodref(let at, let n):
            guard let name = try? className(at: at) else { return nil }
            owner = name
            member = n
        case .invokeDynamic(_, let n): member = n
        default: return nil
        }
        guard let (name, descriptor) = try? nameAndType(at: member),
            let parsed = try? parseMethodDescriptor(descriptor)
        else { return nil }
        return CallCache.Name(
            owner: owner, name: name, descriptor: descriptor, parameters: parsed.parameters, returns: parsed.returns)
    }

    /// The method that gets exactly the arguments of the call, or nil when
    /// anything else sees one of them.
    private mutating func reachedMethod(_ insn: Instruction, frame: Frame, arguments: Int) -> ObjectUse.Target? {
        lines.removeAll(keepingCapacity: true)
        directCalls.removeAll(keepingCapacity: true)
        virtualCalls.removeAll(keepingCapacity: true)
        callsObjectDefault = false
        var pre = frame
        guard (try? emitInsn(insn, frame: &pre)) != nil else { return nil }
        if callsObjectDefault { return .reader }
        guard directCalls.count + virtualCalls.count == 1 else { return nil }
        let symbol: String
        let result: ObjectUse.Target
        if let callee = directCalls.first {
            guard let parsed = try? parseMethodDescriptor(callee.ref.descriptor),
                parsed.parameters.count + (callee.isStatic ? 0 : 1) == arguments,
                context.isCompiled(callee.ref) == true
            else { return nil }
            symbol = "@" + mangleMethod(className: callee.ref.className, name: callee.ref.name, descriptor: callee.ref.descriptor) + "("
            result = .method(callee.ref)
        } else {
            let call = virtualCalls[0]
            guard let parsed = try? parseMethodDescriptor(call.descriptor), parsed.parameters.count + 1 == arguments else { return nil }
            result = .virtual(ObjectUse.Virtual(
                owner: call.owner, slot: call.slot, descriptor: call.descriptor,
                argumentsEscape: call.isObjectMethod || context.needsDispatchFunction(call.owner)))
            // What the runtime does there with other receivers is no matter.
            if call.isObjectMethod { return result }
            symbol = " %typed"
        }
        var found = false
        let wanted = Array(symbol.utf8)
        for line in lines {
            var line = line
            // -1 without a call, 0 for the call, and more for one with a value.
            let kind = line.withUTF8 { bytes -> Int in
                guard Self.contains(bytes, callText) else { return -1 }
                if Self.contains(bytes, wanted) { return 0 }
                return Self.contains(bytes, firstValue) || Self.contains(bytes, nextValue) ? 1 : -1
            }
            if kind == 1 || kind == 0 && found { return nil }
            if kind == 0 { found = true }
        }
        return found ? result : nil
    }

    private static func contains(_ bytes: UnsafeBufferPointer<UInt8>, _ text: [UInt8]) -> Bool {
        guard bytes.count >= text.count, let first = text.first else { return false }
        for start in 0...bytes.count - text.count where bytes[start] == first {
            if text.indices.allSatisfy({ bytes[start + $0] == text[$0] }) { return true }
        }
        return false
    }

    private func instructionRanges() -> [Range<Int>] {
        var next = 0
        return analysis.blocks.map { block in
            while next < code.instructions.count, code.instructions[next].offset < block.start { next += 1 }
            let start = next
            while next < code.instructions.count, code.instructions[next].offset < block.end { next += 1 }
            return start..<next
        }
    }

    /// What an instruction does to the origins of the values in the frame.
    private func step(
        _ insn: Instruction, frame: Frame, origin: Int?, locals: inout [Origins], stack: inout [Origins],
        _ calls: inout CallCache
    ) {
        while stack.count < frame.stack.count { stack.append(0) }
        let made = origin.map { 1 << UInt64($0) } ?? unknown
        func push(_ value: Origins) { stack.append(value) }
        func pop(_ count: Int = 1) { stack.removeLast(min(count, stack.count)) }
        func store(_ value: Origins, at local: Int?) {
            if let local, local < locals.count { locals[local] = value }
        }
        switch insn.opcode {
        case .aload, .aload0, .aload1, .aload2, .aload3:
            push(localLoaded(by: insn).map { locals[$0] } ?? unknown)
        case .astore, .astore0, .astore1, .astore2, .astore3:
            store(stack.last ?? unknown, at: localStored(by: insn))
            pop()
        case .aconstNull: push(0)
        case .dup, .dupX1, .dupX2, .dup2, .dup2X1, .dup2X2:
            guard let copy = StackCopy(insn.opcode, stack: frame.stack) else { return }
            stack.insert(contentsOf: Array(stack.suffix(copy.copied)), at: stack.count - copy.copied - copy.skipped)
        case .swap: stack.swapAt(stack.count - 1, stack.count - 2)
        case .checkcast: break
        case .new_: push(made)
        case .getfield: pop(); push(unknown)
        case .aaload: pop(2); push(unknown)
        case .getstatic, .ldc, .ldcW, .ldc2W: push(unknown)
        case .newarray, .anewarray: pop(); push(unknown)
        case .multianewarray:
            guard let next = analysis.frames[insn.offset + insn.length] else { return }
            while stack.count >= next.stack.count { pop() }
            push(unknown)
        case .invokevirtual, .invokespecial, .invokestatic, .invokeinterface, .invokedynamic:
            guard let target = calledMethod(insn, &calls) else { return }
            pop(target.parameters.count + (insn.opcode == .invokestatic || insn.opcode == .invokedynamic ? 0 : 1))
            if insn.opcode == .invokedynamic || target.returns != nil { push(made) }
        // What follows in the file has another frame.
        case .goto_, .gotoW: break
        default:
            if let slot = numberStored(by: insn) { store(0, at: slot) }
            // It takes and leaves numbers, or takes objects and leaves none.
            // The frame of the next instruction says how many values remain.
            let index = insn.offset + insn.length
            guard let next = analysis.frames[index] else { return }
            // What it took and left may be as many.
            pop(numbersTaken(insn))
            while stack.count > next.stack.count { pop() }
            while stack.count < next.stack.count { push(0) }
        }
    }

    /// How many values an instruction takes at least.
    private func numbersTaken(_ insn: Instruction) -> Int {
        switch insn.opcode {
        case .arraylength, .instanceof: return 1
        case .iaload, .laload, .faload, .daload, .baload, .caload, .saload: return 2
        default: return 0
        }
    }

    private func numberStored(by insn: Instruction) -> Int? {
        switch insn.opcode {
        case .istore, .lstore, .fstore, .dstore:
            if case .localSlot(let local) = insn.operand { return local }
            return nil
        case .istore0, .lstore0, .fstore0, .dstore0: return 0
        case .istore1, .lstore1, .fstore1, .dstore1: return 1
        case .istore2, .lstore2, .fstore2, .dstore2: return 2
        case .istore3, .lstore3, .fstore3, .dstore3: return 3
        default: return nil
        }
    }

    private func liveOrigins(_ locals: [Origins], _ live: UInt64?) -> Origins {
        guard let live else { return locals.reduce(0, |) }
        var all: Origins = 0
        for (index, origins) in locals.enumerated() where index >= 64 || live & 1 << UInt64(index) != 0 { all |= origins }
        return all
    }

    /// For each instruction that makes an object or calls a method, the locals
    /// with a reference that something after it reads. Of more than 64, the
    /// others count as read.
    private func liveLocals(
        ranges: [Range<Int>], handlers: [[ExceptionHandler]], blockIndex: [Int: Int]
    ) -> [Int: UInt64] {
        var atStart = [UInt64](repeating: 0, count: ranges.count)
        var result: [Int: UInt64] = [:]
        func walk(_ index: Int, record: Bool) -> UInt64 {
            // An exception can leave the block anywhere.
            let caught = handlers[index].reduce(0) { $0 | (blockIndex[$1.handlerPC].map { atStart[$0] } ?? 0) }
            var live = analysis.blocks[index].successors.reduce(caught) { $0 | (blockIndex[$1].map { atStart[$0] } ?? 0) }
            for insn in code.instructions[ranges[index]].reversed() {
                switch insn.opcode {
                case .new_, .invokevirtual, .invokespecial, .invokestatic, .invokeinterface:
                    if record { result[insn.offset] = live }
                default:
                    if let local = localLoaded(by: insn), local < 64 {
                        live |= 1 << UInt64(local)
                    } else if let local = localStored(by: insn) ?? numberStored(by: insn), local < 64 {
                        live &= ~(1 << UInt64(local))
                        live |= caught
                    }
                }
            }
            return live
        }
        var changed = true
        while changed {
            changed = false
            for index in ranges.indices.reversed() {
                let live = walk(index, record: false)
                if live != atStart[index] {
                    atStart[index] = live
                    changed = true
                }
            }
        }
        for index in ranges.indices { _ = walk(index, record: true) }
        return result
    }
}

/// The part of `StackObjects` that looks at the methods of one class.
public func objectUses(
    _ classFile: ClassFile, methods: [(method: MethodInfo, analysis: MethodAnalysis)], context: CodegenContext
) -> ObjectUses {
    var calls = CallCache()
    var gen = ModuleGen(classFile: classFile, methods: [], context: context)
    return ObjectUses(uses: methods.compactMap { method, analysis in
        guard method.code != nil,
            var emitter = try? MethodEmitter(
                classFile: classFile, method: method, analysis: analysis, context: context, source: classFile.thisClass,
                nodes: nil)
        else { return nil }
        do {
            guard try gen.replacementBody(of: method) == nil else { return nil }
        } catch {
            return nil
        }
        emitter.prepareForLooking()
        return emitter.objectUse(&calls)
    })
}

public struct ObjectUses: Sendable {
    let uses: [ObjectUse]
}
extension StackObjects {
    /// The part that puts the methods together.
    public init(_ classes: [ObjectUses], context: CodegenContext, countsRejections: Bool = false) {
        let all = classes.flatMap(\.uses)
        var solver = Solver(uses: all.filter { !$0.isOnlyCounted }, context: context)
        solver.solveArguments()
        solver.solveResults()
        (places, into) = solver.place()
        if countsRejections {
            rejections = solver.rejections(places: places, into: into)
            for use in all where use.isOnlyCounted { rejections.merge(use.untracked, uniquingKeysWith: +) }
        }
    }

    /// What becomes of an argument, from best to worst.
    private enum Fate: UInt8, Comparable {
        case stays, returned, escapes
        static func < (left: Fate, right: Fate) -> Bool { left.rawValue < right.rawValue }
    }

    /// What a call runs.
    private enum Callee {
        case method(Int)
        /// One of the methods with this signature, by its number.
        case virtual(Int)
        case reader
        /// Something without a summary.
        case other
    }

    private struct Signature {
        let slot: String
        let descriptor: String
        /// The methods with a summary that a table can have for it.
        var methods: [Int] = []
        /// Whether there are others.
        var hasOther = false
        /// The worst of the methods, for each argument.
        var fates: [Fate] = []
    }

    /// See `fate(ofArgument:of:_:)`.
    private final class ClassFates {
        struct Key: Hashable {
            let method: Int
            let argument: Int
            let className: String
        }

        /// An object that goes through more methods than this counts as one
        /// that escapes.
        static let most = 200
        var known: [Key: Fate] = [:]
        /// While one is worked out: what is known so far, and in which order
        /// it came up.
        var open: [Key: Fate] = [:]
        var order: [Key] = []
    }

    private struct Solver {
        let uses: [ObjectUse]
        private let classFates = ClassFates()
        let index: [MethodRef: Int]
        let context: CodegenContext
        var signatures: [Signature] = []
        /// For each method, what its calls run.
        var callees: [[Callee]]
        var fates: [[Fate]]
        /// The class and size of the object that a method makes for its caller,
        /// and the origins that it can have.
        var made: [(className: String, size: Int, sites: UInt64)?]
        /// Whether a method returns nothing but its arguments or null.
        var returnsArgument: [Bool]

        init(uses: [ObjectUse], context: CodegenContext) {
            self.uses = uses
            self.context = context
            let index = Dictionary(uses.enumerated().map { ($1.ref, $0) }, uniquingKeysWith: { first, _ in first })
            self.index = index
            fates = uses.map { Array(repeating: .stays, count: $0.arguments) }
            made = Array(repeating: nil, count: uses.count)
            returnsArgument = Array(repeating: false, count: uses.count)
            callees = []
            var numbers: [String: Int] = [:]
            for use in uses {
                let classes = Dictionary(use.new.map { ($0.origin, $0.className) }, uniquingKeysWith: { first, _ in first })
                callees.append(use.calls.map { call in
                    switch call.target {
                    case .reader: return .reader
                    case .method(let ref): return index[ref].map(Callee.method) ?? .other
                    case .virtual(let virtual):
                        if let receiver = call.arguments.first, receiver != 0, let name = Self.only(receiver, classes),
                            let method = Self.implementation(of: virtual.slot, virtual.descriptor, in: name, context, index)
                        {
                            return .method(method)
                        }
                        if let number = numbers[virtual.signature] { return .virtual(number) }
                        numbers[virtual.signature] = signatures.count
                        signatures.append(Signature(
                            slot: virtual.slot, descriptor: virtual.descriptor,
                            // Those that only the classes of a package see are rare.
                            hasOther: packageSlot(virtual.slot) != nil,
                            fates: Array(repeating: .stays, count: call.arguments.count)))
                        return .virtual(signatures.count - 1)
                    }
                })
            }
            for file in context.hierarchy.classes.all.values {
                for method in file.methods where method.accessFlags & 0x000A == 0 {
                    guard let number = numbers[method.name + method.descriptor] else { continue }
                    let ref = MethodRef(className: file.thisClass, name: method.name, descriptor: method.descriptor)
                    if let use = index[ref] {
                        signatures[number].methods.append(use)
                    } else if method.accessFlags & 0x0100 != 0 || context.isCompiled(ref) != false {
                        signatures[number].hasOther = true
                    }
                }
            }
            for number in signatures.indices where signatures[number].hasOther {
                signatures[number].fates = signatures[number].fates.map { _ in .escapes }
            }
        }

        /// The class of all objects with these origins.
        private static func only(_ origins: UInt64, _ classes: [Int: String]) -> String? {
            var result: String?
            var left = origins
            while left != 0 {
                guard let name = classes[left.trailingZeroBitCount], result ?? name == name else { return nil }
                result = name
                left &= left - 1
            }
            return result
        }

        /// The method that an object of exactly this class has.
        private static func implementation(
            of slot: String, _ descriptor: String, in className: String, _ context: CodegenContext, _ index: [MethodRef: Int]
        ) -> Int? {
            guard case .method(let ref) = context.tableMethod(of: className, name: slot, descriptor: descriptor) else { return nil }
            return index[ref]
        }

        /// The fate of argument `argument` of call `call` of method `method`.
        /// `className` is the class of the object, where that is known.
        func fate(_ method: Int, _ call: Int, _ argument: Int, _ className: String?) -> Fate {
            switch callees[method][call] {
            case .method(let callee):
                return argument < fates[callee].count ? fate(ofArgument: argument, of: callee, className) : .escapes
            case .virtual(let number):
                let signature = signatures[number]
                if argument == 0, let className {
                    if let method = Self.implementation(of: signature.slot, signature.descriptor, in: className, context, index) {
                        return fate(ofArgument: 0, of: method, className)
                    }
                    // Otherwise it's a method of Object, which only reads, or
                    // the class has none, and the call throws at most.
                    return context.tableMethod(of: className, name: signature.slot, descriptor: signature.descriptor) == nil
                        ? .stays : .escapes
                }
                if argument > 0, case .virtual(let call) = uses[method].calls[call].target, call.argumentsEscape { return .escapes }
                return signature.fates[argument]
            case .reader: return .stays
            case .other: return .escapes
            }
        }

        /// The fate of an argument of a method. For an object of a known class,
        /// what counts is how that class implements the methods called on it,
        /// such as `hashCode` of a key. That is worth a look of its own when
        /// the implementations of all classes together let it escape.
        private func fate(ofArgument argument: Int, of method: Int, _ className: String?) -> Fate {
            let common = fates[method][argument]
            guard common == .escapes, let className, uses[method].escaped & 1 << UInt64(argument) == 0 else { return common }
            let key = ClassFates.Key(method: method, argument: argument, className: className)
            if let known = classFates.known[key] { return known }
            if !classFates.open.isEmpty {
                if let open = classFates.open[key] { return open }
                classFates.open[key] = .stays
                classFates.order.append(key)
                return .stays
            }
            // As in `solveArguments`, but only for the methods that it gets to.
            classFates.open[key] = .stays
            classFates.order = [key]
            defer {
                classFates.open.removeAll(keepingCapacity: true)
                classFates.order.removeAll(keepingCapacity: true)
            }
            var changed = true
            while changed {
                changed = false
                var next = 0
                while next < classFates.order.count {
                    let one = classFates.order[next]
                    next += 1
                    let now = fate(one.method, of: aliases(one.method, 1 << UInt64(one.argument), className), className)
                    if now != classFates.open[one] {
                        classFates.open[one] = now
                        changed = true
                    }
                    if classFates.open[key] == .escapes || next > ClassFates.most {
                        classFates.known[key] = .escapes
                        return .escapes
                    }
                }
            }
            classFates.known.merge(classFates.open) { _, new in new }
            return classFates.known[key]!
        }

        /// `origins`, and the results of calls that can be the same objects.
        func aliases(_ method: Int, _ origins: UInt64, _ className: String?) -> UInt64 {
            var all = origins
            var changed = true
            while changed {
                changed = false
                for (number, call) in uses[method].calls.enumerated() {
                    guard let origin = call.origin, all & 1 << UInt64(origin) == 0 else { continue }
                    for (position, values) in call.arguments.enumerated()
                    where values & all != 0 && fate(method, number, position, className) == .returned {
                        all |= 1 << UInt64(origin)
                        changed = true
                        break
                    }
                }
            }
            return all
        }

        /// What becomes of the objects with these origins, `aliases` of one.
        func fate(_ method: Int, of all: UInt64, _ className: String?) -> Fate {
            let use = uses[method]
            if use.escaped & all != 0 { return .escapes }
            for (number, call) in use.calls.enumerated() {
                for (position, values) in call.arguments.enumerated() where values & all != 0 {
                    switch fate(method, number, position, className) {
                    case .stays: break
                    case .returned: if call.origin == nil { return .escapes }
                    case .escapes: return .escapes
                    }
                }
            }
            return use.returned & all != 0 ? .returned : .stays
        }

        /// Starts with no argument that escapes, and adds those that do until
        /// nothing changes.
        mutating func solveArguments() {
            var callers: [Set<Int>] = Array(repeating: [], count: uses.count)
            var signatureCallers: [Set<Int>] = Array(repeating: [], count: signatures.count)
            var signaturesOf: [[Int]] = Array(repeating: [], count: uses.count)
            for (caller, called) in callees.enumerated() {
                for callee in called {
                    switch callee {
                    case .method(let method): callers[method].insert(caller)
                    case .virtual(let number): signatureCallers[number].insert(caller)
                    case .reader, .other: break
                    }
                }
            }
            for (number, signature) in signatures.enumerated() {
                for method in signature.methods { signaturesOf[method].append(number) }
            }
            var waiting = Array(uses.indices)
            var isWaiting = Array(repeating: true, count: uses.count)
            func wake(_ callers: Set<Int>) {
                for caller in callers where !isWaiting[caller] {
                    isWaiting[caller] = true
                    waiting.append(caller)
                }
            }
            while let method = waiting.popLast() {
                isWaiting[method] = false
                var changed = false
                for argument in 0..<uses[method].arguments where fates[method][argument] != .escapes {
                    let now = fate(method, of: aliases(method, 1 << UInt64(argument), nil), nil)
                    if now != fates[method][argument] {
                        fates[method][argument] = now
                        changed = true
                    }
                }
                guard changed else { continue }
                wake(callers[method])
                for number in signaturesOf[method] {
                    let known = signatures[number].fates
                    signatures[number].fates = zip(known, fates[method]).map { max($0, $1) }
                    if signatures[number].fates != known { wake(signatureCallers[number]) }
                }
            }
        }

        private func callee(_ method: Int, _ call: Int) -> Int? {
            if case .method(let callee) = callees[method][call] { return callee }
            return nil
        }

        /// The arguments and the instructions that a value comes from, where a
        /// call that returns its argument is not one of them.
        func sources(_ method: Int, _ origins: UInt64) -> UInt64 {
            var found: UInt64 = 0
            var seen: UInt64 = 0
            var left = origins
            while left != 0 {
                let origin = left.trailingZeroBitCount
                let bit: UInt64 = 1 << UInt64(origin)
                left &= ~bit
                if seen & bit != 0 { continue }
                seen |= bit
                if let number = uses[method].calls.firstIndex(where: { $0.origin == origin }) {
                    guard let callee = callee(method, number) else { return unknown }
                    if returnsArgument[callee] {
                        for (position, values) in uses[method].calls[number].arguments.enumerated()
                        where fates[callee][position] != .stays {
                            left |= values & ~seen
                        }
                        continue
                    }
                    if made[callee] == nil { return unknown }
                }
                found |= bit
            }
            return found
        }

        /// Which methods return an object that they made. A method that calls
        /// another one learns it from that one, so this goes on until nothing
        /// is new.
        mutating func solveResults() {
            // One origin that is not in the summary has escaped.
            var left = uses.indices.filter {
                uses[$0].returned != 0 && uses[$0].returned & unknown == 0 && uses[$0].returned & uses[$0].escaped == 0
            }
            var changed = true
            while changed {
                changed = false
                left.removeAll { method in
                    let use = uses[method]
                    let found = sources(method, use.returned)
                    if found & unknown != 0 || found == 0 { return false }
                    let arguments: UInt64 = (1 << UInt64(use.arguments)) - 1
                    if found & arguments != 0 {
                        guard found & ~arguments == 0 else { return true }
                        returnsArgument[method] = true
                        changed = true
                        return true
                    }
                    if let result = commonObject(method, found) {
                        made[method] = result
                        changed = true
                        return true
                    }
                    return false
                }
            }
        }

        /// The one object that a method makes with one of these instructions,
        /// if the same memory can hold all of them.
        private func commonObject(_ method: Int, _ sites: UInt64) -> (className: String, size: Int, sites: UInt64)? {
            let use = uses[method]
            var result: (className: String, size: Int, sites: UInt64)?
            // What the origins can still be used for, once the class is known.
            var usable: UInt64 = 0
            func add(_ className: String, _ size: Int, _ live: UInt64) -> Bool {
                usable |= live
                if let result { return result.className == className }
                result = (className, size, sites)
                return true
            }
            for new in use.new where sites & 1 << UInt64(new.origin) != 0 {
                guard add(new.className, new.size, new.live) else { return nil }
            }
            for (number, call) in use.calls.enumerated() {
                guard let origin = call.origin, sites & 1 << UInt64(origin) != 0 else { continue }
                guard let callee = callee(method, number), let made = made[callee],
                    add(made.className, made.size, call.arguments.reduce(call.live, |))
                else { return nil }
            }
            guard let result else { return nil }
            let all = aliases(method, sites, result.className)
            return usable & all == 0 && fate(method, of: all, result.className) != .escapes ? result : nil
        }

        /// See `StackObjects.rejections`.
        func rejections(places: [MethodRef: Places], into: [MethodRef: Places]) -> [String: Int] {
            var counts: [String: Int] = [:]
            for (method, use) in uses.enumerated() {
                counts.merge(use.untracked, uniquingKeysWith: +)
                for site in use.sites
                where places[use.ref]?.new[site.offset] == nil && into[use.ref]?.new[site.offset] == nil {
                    counts[rejection(of: site.origin, in: method), default: 0] += 1
                }
            }
            return counts
        }

        private func rejection(of origin: Int, in method: Int) -> String {
            let use = uses[method]
            if use.escaped & 1 << UInt64(origin) != 0 { return use.reasons[origin] ?? "other" }
            guard let new = use.new.first(where: { $0.origin == origin }) else { return "other" }
            let all = aliases(method, 1 << UInt64(origin), new.className)
            if use.escaped & all != 0 {
                return use.reasons.filter { all & 1 << UInt64($0.key) != 0 }.min { $0.key < $1.key }?.value ?? "other"
            }
            for (number, call) in use.calls.enumerated() {
                for (position, values) in call.arguments.enumerated() where values & all != 0 {
                    let fate = fate(method, number, position, new.className)
                    guard fate == .escapes || fate == .returned && call.origin == nil else { continue }
                    switch callees[method][number] {
                    case .method: return "escapes_in_callee"
                    case .virtual: return "escapes_in_virtual_callee"
                    case .reader, .other: return "unknown_callee"
                    }
                }
            }
            if use.returned & all != 0 { return "returned" }
            if new.live & all != 0 { return "live_across_loop" }
            return new.size > largestObject ? "too_large" : "frame_full"
        }

        /// The method that the call most likely runs, where it is worth to ask.
        /// Most lists are of one class.
        private func guess(_ method: Int, _ call: ObjectUse.Call) -> Int? {
            guard case .virtual(let virtual) = call.target, virtual.slot == "iterator", virtual.descriptor == "()Ljava/util/Iterator;",
                ["List", "Collection", "Iterable", "SequencedCollection", "AbstractList", "ArrayList"].contains(where: {
                    virtual.owner == ($0 == "Iterable" ? "java/lang/" : "java/util/") + $0
                })
            else { return nil }
            return index[MethodRef(className: "java/util/ArrayList", name: "iterator", descriptor: "()Ljava/util/Iterator;")]
        }

        func place() -> (places: [MethodRef: Places], into: [MethodRef: Places]) {
            var places: [MethodRef: Places] = [:]
            var into: [MethodRef: Places] = [:]
            var wanted: [Int] = []
            func add(_ method: Int, result sites: UInt64) -> Places {
                let use = uses[method]
                var found = Places()
                var room = largestFrame
                func fits(_ size: Int) -> Bool {
                    guard size <= largestObject, size <= room else { return false }
                    room -= size
                    return true
                }
                func staysHere(_ origin: Int, _ className: String, usable: UInt64) -> UInt64? {
                    let all = aliases(method, 1 << UInt64(origin), className)
                    return usable & all == 0 && fate(method, of: all, className) == .stays ? all : nil
                }
                for new in use.new {
                    if sites & 1 << UInt64(new.origin) != 0 {
                        found.new[new.offset] = .result
                    } else if staysHere(new.origin, new.className, usable: new.live) != nil, fits(new.size) {
                        found.new[new.offset] = .frame
                    }
                }
                for (number, call) in use.calls.enumerated() {
                    let known = callee(method, number)
                    if case .virtual = call.target, let known { found.targets[call.offset] = uses[known].ref }
                    guard let origin = call.origin, let callee = known ?? guess(method, call), let made = made[callee] else { continue }
                    if known != nil, sites & 1 << UInt64(origin) != 0 {
                        found.calls[call.offset] = Call(size: made.size, place: .result, replacesArgument: false)
                    } else if let all = staysHere(origin, made.className, usable: call.live) {
                        let replaces = call.arguments.contains { $0 & all != 0 }
                        if replaces, known == nil { continue }
                        guard made.size <= largestObject, fits(replaces ? 2 * made.size : made.size) else { continue }
                        found.calls[call.offset] = Call(
                            size: made.size, place: .frame, replacesArgument: replaces,
                            guess: known == nil ? uses[callee].ref : nil)
                    } else {
                        continue
                    }
                    wanted.append(callee)
                }
                return found
            }
            for method in uses.indices {
                let found = add(method, result: 0)
                if !found.isEmpty { places[uses[method].ref] = found }
            }
            while let method = wanted.popLast() {
                guard into[uses[method].ref] == nil, let sites = made[method]?.sites else { continue }
                into[uses[method].ref] = add(method, result: sites)
            }
            return (places, into)
        }
    }
}
