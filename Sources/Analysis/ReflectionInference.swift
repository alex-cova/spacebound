import ClassFile

/// Why reflection inference could not bound a site. Only the first case is
/// known at build time to depend on a name computed at run time.
public enum ReflectionUnresolvedKind: String, Hashable, Sendable {
    case computedClassName
    case other
}

/// A reflection site whose target cannot be proven from bytecode alone.
/// Strict inferred builds reject these; default inferred builds retain a
/// conservative fallback for their declared scope.
public struct ReflectionUnresolvedSite: Hashable, Sendable {
    public let caller: MethodRef
    public let offset: Int
    public let operation: String
    public let reason: String
    public let fallbackScope: String
    public let suggestedHint: String
    public let kind: ReflectionUnresolvedKind

    public init(
        caller: MethodRef, offset: Int, operation: String, reason: String,
        fallbackScope: String, suggestedHint: String, kind: ReflectionUnresolvedKind = .other
    ) {
        self.caller = caller
        self.offset = offset
        self.operation = operation
        self.reason = reason
        self.fallbackScope = fallbackScope
        self.suggestedHint = suggestedHint
        self.kind = kind
    }
}

struct ReflectionInferenceOutcome {
    var requirements: ReflectionRequirements = [:]
    var unresolved: Set<ReflectionUnresolvedSite> = []
    var initialized: Set<String> = []
}

struct ReflectionInferenceDependencies {
    let load: (String) -> ClassFile?
    let resolveMethod: (_ owner: String, _ name: String, _ descriptor: String) -> MethodRef?
    let body: (MethodRef) -> (ClassFile, MethodInfo)?
    let ancestors: (String) -> [String]
    let isPlatform: (String) -> Bool
    let metadataHints: [ReachabilityHint]
}

/// Lightweight bounded abstract interpretation for reflection operands.
/// It tracks strings, class literals, method types, reflected members,
/// constant class arrays and type tokens through locals, stack operations,
/// branches and short same-class helper returns.
enum ReflectionInference {
    static func inspect(
        caller: MethodRef, classFile: ClassFile, method: MethodInfo,
        dependencies: ReflectionInferenceDependencies
    ) -> ReflectionInferenceOutcome {
        guard let code = method.code, !code.instructions.isEmpty else {
            return ReflectionInferenceOutcome()
        }
        let cache = SummaryCache()
        let engine = Engine(
            caller: caller, classFile: classFile, method: method, code: code,
            dependencies: dependencies, cache: cache, depth: 0)
        return engine.run()
    }

    static func mentionsReflection(_ classFile: ClassFile, _ code: CodeAttribute) -> Bool {
        let pool = classFile.pool
        for insn in code.instructions {
            switch insn.opcode {
            case .ldc, .ldcW, .ldc2W:
                guard case .constantPool(let index) = insn.operand,
                    let entry = try? pool.entry(at: index, source: classFile.thisClass)
                else { continue }
                if case .methodType = entry { return true }
            case .invokestatic, .invokespecial, .invokevirtual, .invokeinterface:
                guard let symbol = invokeSymbol(classFile, insn) else { continue }
                if symbol.owner == "java/lang/Class" || symbol.owner == "java/lang/ClassLoader"
                    || symbol.owner.hasPrefix("java/lang/reflect/")
                    || symbol.owner.hasPrefix("java/lang/invoke/MethodHandle")
                    || symbol.owner.hasPrefix("java/lang/invoke/MethodHandles")
                    || symbol.owner == "java/lang/invoke/MethodType"
                    || symbol.owner.hasPrefix("com/fasterxml/jackson/")
                {
                    return true
                }
            default:
                break
            }
        }
        return false
    }
}

// MARK: - Abstract values

private enum RValue: Hashable {
    case string(String)
    case classType(String)
    case primitiveType(String)
    case method(MethodRef)
    case constructor(MethodRef)
    case lookupMethod(owner: String, name: String, declaredOnly: Bool)
    case lookupConstructor(owner: String)
    case field(owner: String, name: String, descriptor: String)
    case lookupField(owner: String)
    case lookup
    case methodType(String)
    case array(Int)
    case jacksonType(String)
    case int(Int)
    case other
}

private struct RState: Equatable {
    var stack: [RValue] = []
    var locals: [Int: RValue] = [:]
    var arrays: [Int: [RValue]] = [:]

    mutating func push(_ value: RValue) { stack.append(value) }

    mutating func pop() -> RValue {
        stack.popLast() ?? .other
    }
}

private func joinValues(_ a: RValue, _ b: RValue) -> RValue {
    a == b ? a : .other
}

private func joinStates(_ a: RState, _ b: RState) -> RState {
    var result = RState()
    if a.stack.count == b.stack.count {
        result.stack = zip(a.stack, b.stack).map(joinValues)
    } else {
        let count = min(a.stack.count, b.stack.count)
        result.stack = (0 ..< count).map { _ in .other }
    }
    let keys = Set(a.locals.keys).union(b.locals.keys)
    for key in keys {
        guard let x = a.locals[key], let y = b.locals[key] else {
            result.locals[key] = .other
            continue
        }
        result.locals[key] = joinValues(x, y)
    }
    let arrayKeys = Set(a.arrays.keys).union(b.arrays.keys)
    for key in arrayKeys {
        guard let x = a.arrays[key], let y = b.arrays[key], x.count == y.count else {
            result.arrays[key] = Array(repeating: .other, count: max(a.arrays[key]?.count ?? 0, b.arrays[key]?.count ?? 0))
            continue
        }
        result.arrays[key] = zip(x, y).map(joinValues)
    }
    return result
}

private final class SummaryCache {
    var values: [MethodRef: RValue] = [:]
    var running = Set<MethodRef>()
}

// MARK: - Engine

private final class Engine {
    let caller: MethodRef
    let classFile: ClassFile
    let method: MethodInfo
    let code: CodeAttribute
    let dependencies: ReflectionInferenceDependencies
    let cache: SummaryCache
    let depth: Int

    var outcome = ReflectionInferenceOutcome()
    var returnValues: [RValue] = []
    var budgetExhausted = false
    var stepCount = 0
    let stepLimit = 60_000
    let blockVisitLimit = 8_192
    let arrayLimit = 64

    init(
        caller: MethodRef, classFile: ClassFile, method: MethodInfo, code: CodeAttribute,
        dependencies: ReflectionInferenceDependencies, cache: SummaryCache, depth: Int
    ) {
        self.caller = caller
        self.classFile = classFile
        self.method = method
        self.code = code
        self.dependencies = dependencies
        self.cache = cache
        self.depth = depth
    }

    func run() -> ReflectionInferenceOutcome {
        let context = MethodContext(
            className: classFile.thisClass, methodName: method.name, descriptor: method.descriptor)
        let blocks: [BasicBlock]
        do {
            blocks = try buildBasicBlocks(
                code.instructions, context: context, source: classFile.thisClass,
                handlerPCs: code.exceptionTable.map(\.handlerPC))
        } catch {
            recordUnresolved(
                offset: code.instructions.first?.offset ?? 0, operation: "bytecode analysis",
                reason: "method control flow could not be analyzed",
                fallbackScope: "application",
                hint: "a reachability-metadata reflection entry for the target")
            return outcome
        }
        guard let first = blocks.first else { return outcome }
        let blockByStart = Dictionary(uniqueKeysWithValues: blocks.map { ($0.start, $0) })
        let ranges = blockInstructionRanges(blocks: blocks, instructions: code.instructions)
        var entries: [Int: RState] = [first.start: RState()]
        // Handler blocks can run when any protected instruction throws. Give
        // them an unknown exception value rather than dropping their code.
        for handler in code.exceptionTable {
            if entries[handler.handlerPC] == nil {
                entries[handler.handlerPC] = RState(stack: [.other])
            }
        }
        var queue = blocks.map(\.start).sorted()
        var visited = 0
        while !queue.isEmpty {
            let start = queue.removeFirst()
            guard let block = blockByStart[start], var state = entries[start],
                let range = ranges[start]
            else { continue }
            visited += 1
            if visited > blockVisitLimit || stepCount > stepLimit {
                budgetExhausted = true
                recordUnresolved(
                    offset: block.start, operation: "bytecode analysis",
                    reason: "reflection inference budget exhausted",
                    fallbackScope: "application",
                    hint: "a reachability-metadata reflection entry for the target")
                break
            }
            for index in range {
                let insn = code.instructions[index]
                stepCount += 1
                if stepCount > stepLimit { budgetExhausted = true; break }
                apply(insn, to: &state)
            }
            if budgetExhausted { break }
            for successor in block.successors {
                guard let existing = entries[successor] else {
                    entries[successor] = state
                    queue.append(successor)
                    continue
                }
                let merged = joinStates(existing, state)
                if merged != existing {
                    entries[successor] = merged
                    if !queue.contains(successor) { queue.append(successor) }
                }
            }
        }
        return outcome
    }

    private func record(
        _ target: ReflectionTarget, _ capability: ReflectionCapability,
        offset: Int, detail: String
    ) {
        let origin = ReflectionOrigin(
            "bytecode \(detail)", member: caller, offset: offset)
        outcome.requirements[ReflectionRequirement(target, capability), default: []].insert(origin)
    }

    private func recordUnresolved(
        offset: Int, operation: String, reason: String, fallbackScope: String, hint: String,
        kind: ReflectionUnresolvedKind = .other
    ) {
        let site = ReflectionUnresolvedSite(
            caller: caller, offset: offset, operation: operation, reason: reason,
            fallbackScope: fallbackScope, suggestedHint: hint, kind: kind)
        if explicitHintCloses(site) { return }
        outcome.unresolved.insert(site)
    }

    /// An owner-scoped dynamic lookup is closed when an explicit input hint
    /// fully names the member table it relies on.
    private func explicitHintCloses(_ site: ReflectionUnresolvedSite) -> Bool {
        let explicit = dependencies.metadataHints.filter { $0.source != nil && !$0.type.isEmpty }
        guard !explicit.isEmpty else { return false }
        if let range = site.fallbackScope.range(of: " of ") {
            let kind = site.fallbackScope[..<range.lowerBound]
            let owner = String(site.fallbackScope[range.upperBound...])
            let hints = explicit.filter { $0.type == owner }
            switch kind {
            case "methods", "members":
                if hints.contains(where: { $0.allMethods || $0.publicMethods || $0.queryMethods
                    || $0.queryPublicMethods || !$0.methods.isEmpty })
                {
                    return true
                }
            case "fields":
                if hints.contains(where: { $0.allFields || $0.publicFields || !$0.fields.isEmpty }) {
                    return true
                }
            default:
                break
            }
        }
        guard site.fallbackScope == "application" else { return false }
        if site.operation.contains("forName") || site.operation.contains("loadClass") {
            return true
        }
        if site.operation.contains("getField") || site.operation.contains("Field.") {
            return explicit.contains { $0.allFields || $0.publicFields || !$0.fields.isEmpty }
        }
        if site.operation.contains("newInstance") || site.operation.contains("findConstructor") {
            return explicit.contains { $0.allConstructors || $0.publicConstructors
                || $0.queryConstructors || $0.queryPublicConstructors || !$0.methods.isEmpty }
        }
        if site.operation.contains("Method") || site.operation.contains("Lookup")
            || site.operation.contains("invoke") || site.operation.contains("getMethod")
        {
            return explicit.contains { $0.allMethods || $0.publicMethods || $0.queryMethods
                || $0.queryPublicMethods || !$0.methods.isEmpty }
        }
        return false
    }

    private func addType(_ name: String, capability: ReflectionCapability, offset: Int, detail: String) {
        let normalized = name.replacingOccurrences(of: ".", with: "/")
        guard !normalized.isEmpty, !normalized.hasPrefix("[") else { return }
        record(.type(normalized), capability, offset: offset, detail: detail)
    }

    // MARK: instructions

    private func apply(_ insn: Instruction, to state: inout RState) {
        switch insn.opcode {
        case .nop:
            return
        case .aconstNull:
            state.push(.other)
        case .iconstM1:
            state.push(.int(-1))
        case .iconst0:
            state.push(.int(0))
        case .iconst1:
            state.push(.int(1))
        case .iconst2:
            state.push(.int(2))
        case .iconst3:
            state.push(.int(3))
        case .iconst4:
            state.push(.int(4))
        case .iconst5:
            state.push(.int(5))
        case .bipush, .sipush:
            if case .immediate(let value) = insn.operand { state.push(.int(value)) } else { state.push(.other) }
        case .fconst0, .fconst1, .fconst2:
            state.push(.other)
        case .lconst0, .lconst1, .dconst0, .dconst1:
            state.push(.other); state.push(.other)
        case .ldc, .ldcW, .ldc2W:
            pushConstant(insn, to: &state)
        case .iload, .iload0, .iload1, .iload2, .iload3:
            if let slot = localIndex(insn), let value = state.locals[slot], case .int = value {
                state.push(value)
            } else { state.push(.other) }
        case .fload, .fload0, .fload1, .fload2, .fload3:
            state.push(.other)
        case .lload, .lload0, .lload1, .lload2, .lload3,
            .dload, .dload0, .dload1, .dload2, .dload3:
            state.push(.other); state.push(.other)
        case .aload, .aload0, .aload1, .aload2, .aload3:
            let slot = localIndex(insn) ?? 0
            state.push(state.locals[slot] ?? .other)
        case .istore, .istore0, .istore1, .istore2, .istore3:
            let value = state.pop()
            if let slot = localIndex(insn) {
                if case .int = value { state.locals[slot] = value } else { state.locals[slot] = .other }
            }
        case .fstore, .fstore0, .fstore1, .fstore2, .fstore3:
            _ = state.pop()
            if let slot = localIndex(insn) { state.locals[slot] = .other }
        case .lstore, .lstore0, .lstore1, .lstore2, .lstore3,
            .dstore, .dstore0, .dstore1, .dstore2, .dstore3:
            _ = state.pop(); _ = state.pop()
            if let slot = localIndex(insn) {
                state.locals[slot] = .other
                state.locals[slot + 1] = .other
            }
        case .astore, .astore0, .astore1, .astore2, .astore3:
            let value = state.pop()
            if let slot = localIndex(insn) { state.locals[slot] = value }
        case .pop:
            _ = state.pop()
        case .pop2:
            _ = state.pop(); _ = state.pop()
        case .dup:
            let a = state.pop(); state.push(a); state.push(a)
        case .dupX1:
            let a = state.pop(); let b = state.pop()
            state.push(a); state.push(b); state.push(a)
        case .dupX2:
            let a = state.pop(); let b = state.pop(); let c = state.pop()
            state.push(a); state.push(c); state.push(b); state.push(a)
        case .dup2:
            let a = state.pop(); let b = state.pop()
            state.push(b); state.push(a); state.push(b); state.push(a)
        case .dup2X1:
            let a = state.pop(); let b = state.pop(); let c = state.pop()
            state.push(b); state.push(a); state.push(c); state.push(b); state.push(a)
        case .dup2X2:
            let a = state.pop(); let b = state.pop(); let c = state.pop(); let d = state.pop()
            state.push(b); state.push(a); state.push(d); state.push(c); state.push(b); state.push(a)
        case .swap:
            let a = state.pop(); let b = state.pop()
            state.push(a); state.push(b)
        case .iadd, .isub, .imul, .idiv, .irem, .iand, .ior, .ixor, .ishl, .ishr, .iushr:
            _ = state.pop(); _ = state.pop(); state.push(.other)
        case .fadd, .fsub, .fmul, .fdiv, .frem:
            _ = state.pop(); _ = state.pop(); state.push(.other)
        case .ladd, .lsub, .lmul, .ldiv, .lrem, .land, .lor, .lxor,
            .dadd, .dsub, .dmul, .ddiv, .drem:
            _ = state.pop(); _ = state.pop(); _ = state.pop(); _ = state.pop()
            state.push(.other); state.push(.other)
        case .lshl, .lshr, .lushr:
            _ = state.pop(); _ = state.pop(); _ = state.pop()
            state.push(.other); state.push(.other)
        case .ineg, .fneg:
            _ = state.pop(); state.push(.other)
        case .lneg, .dneg:
            _ = state.pop(); _ = state.pop(); state.push(.other); state.push(.other)
        case .iinc:
            if let slot = localIndex(insn) { state.locals[slot] = .other }
        case .i2l, .i2d, .f2l, .f2d:
            _ = state.pop(); state.push(.other); state.push(.other)
        case .l2i, .l2f, .d2i, .d2f:
            _ = state.pop(); _ = state.pop(); state.push(.other)
        case .i2f, .i2b, .i2c, .i2s, .f2i, .l2d, .d2l:
            _ = state.pop(); state.push(.other)
            if insn.opcode == .l2d || insn.opcode == .d2l { state.push(.other) }
        case .lcmp, .dcmpl, .dcmpg:
            _ = state.pop(); _ = state.pop(); _ = state.pop(); _ = state.pop(); state.push(.other)
        case .fcmpl, .fcmpg:
            _ = state.pop(); _ = state.pop(); state.push(.other)
        case .iaload, .faload, .baload, .caload, .saload:
            _ = state.pop(); _ = state.pop(); state.push(.other)
        case .aaload:
            let index = state.pop()
            let array = state.pop()
            if case .array(let id) = array, case .int(let i) = index,
                let values = state.arrays[id], values.indices.contains(i)
            {
                state.push(values[i])
            } else { state.push(.other) }
        case .laload, .daload:
            _ = state.pop(); _ = state.pop(); state.push(.other); state.push(.other)
        case .iastore, .fastore, .bastore, .castore, .sastore:
            _ = state.pop(); _ = state.pop(); _ = state.pop()
        case .aastore:
            let value = state.pop()
            let index = state.pop()
            let array = state.pop()
            if case .array(let id) = array, case .int(let i) = index,
                var values = state.arrays[id], values.indices.contains(i)
            {
                values[i] = value
                state.arrays[id] = values
            }
        case .lastore, .dastore:
            _ = state.pop(); _ = state.pop(); _ = state.pop(); _ = state.pop()
        case .new_:
            var value: RValue = .other
            if case .constantPool(let index) = insn.operand,
                let name = classTarget(classFile, index),
                let file = dependencies.load(name)
            {
                if let token = jacksonTokenType(file) {
                    value = .jacksonType(token)
                } else if isMethodTypeOrHandleType(name) {
                    value = .other
                } else {
                    value = .other
                }
            }
            state.push(value)
        case .newarray:
            let size = state.pop()
            let count = intValue(size) ?? 0
            let id = insn.offset
            state.arrays[id] = Array(repeating: .other, count: min(max(count, 0), arrayLimit))
            state.push(.array(id))
        case .anewarray:
            let size = state.pop()
            let count = intValue(size) ?? 0
            let id = insn.offset
            state.arrays[id] = Array(repeating: .other, count: min(max(count, 0), arrayLimit))
            state.push(.array(id))
        case .arraylength:
            _ = state.pop(); state.push(.int(0))
        case .multianewarray:
            if case .multiArray(_, let dimensions) = insn.operand {
                for _ in 0 ..< dimensions { _ = state.pop() }
            }
            state.push(.other)
        case .checkcast:
            let value = state.pop(); state.push(value)
        case .instanceof:
            _ = state.pop(); state.push(.other)
        case .monitorenter, .monitorexit:
            _ = state.pop()
        case .getstatic, .putstatic, .getfield, .putfield:
            applyFieldAccess(insn, to: &state)
        case .invokestatic, .invokevirtual, .invokespecial, .invokeinterface, .invokedynamic:
            applyInvocation(insn, to: &state)
        case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle,
            .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple,
            .ifAcmpeq, .ifAcmpne, .ifnull, .ifnonnull, .goto_, .gotoW,
            .tableswitch, .lookupswitch:
            return
        case .ireturn, .freturn, .return_, .athrow:
            if insn.opcode == .athrow { _ = state.pop() }
        case .lreturn, .dreturn:
            _ = state.pop(); _ = state.pop()
        case .areturn:
            let value = state.pop()
            returnValues.append(value)
        case .jsr, .ret, .jsrW, .wide:
            budgetExhausted = true
        default:
            break
        }
    }

    private func pushConstant(_ insn: Instruction, to state: inout RState) {
        guard case .constantPool(let index) = insn.operand,
            let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass)
        else { state.push(.other); return }
        switch entry {
        case .string(let stringIndex):
            if let value = try? classFile.pool.utf8(at: stringIndex, source: classFile.thisClass) {
                state.push(.string(value))
            } else { state.push(.other) }
        case .class(let nameIndex):
            if let name = try? classFile.pool.utf8(at: nameIndex, source: classFile.thisClass) {
                state.push(.classType(name))
            } else { state.push(.other) }
        case .methodType(let descriptorIndex):
            if let descriptor = try? classFile.pool.utf8(at: descriptorIndex, source: classFile.thisClass) {
                state.push(.methodType(descriptor))
            } else { state.push(.other) }
        case .long, .double:
            state.push(.other); state.push(.other)
        default:
            state.push(.other)
        }
    }

    private func applyFieldAccess(_ insn: Instruction, to state: inout RState) {
        guard case .constantPool(let index) = insn.operand,
            let entry = try? classFile.pool.entry(at: index, source: classFile.thisClass)
        else { state.push(.other); return }
        var ownerIndex = 0
        var nat = 0
        switch entry {
        case .fieldref(let o, let n): ownerIndex = o; nat = n
        default: return
        }
        guard let owner = try? classFile.pool.className(at: ownerIndex, source: classFile.thisClass),
            let (name, descriptor) = try? classFile.pool.nameAndType(at: nat, source: classFile.thisClass),
            let parsed = try? parseFieldDescriptor(descriptor)
        else { return }
        let slots = parsed.isCategory2 ? 2 : 1
        switch insn.opcode {
        case .getstatic:
            if (owner, name) == ("java/lang/Integer", "TYPE") { state.push(.classType("I")); return }
            if (owner, name) == ("java/lang/Long", "TYPE") { state.push(.classType("J")); return }
            if (owner, name) == ("java/lang/Boolean", "TYPE") { state.push(.classType("Z")); return }
            if (owner, name) == ("java/lang/Short", "TYPE") { state.push(.classType("S")); return }
            if (owner, name) == ("java/lang/Byte", "TYPE") { state.push(.classType("B")); return }
            if (owner, name) == ("java/lang/Character", "TYPE") { state.push(.classType("C")); return }
            if (owner, name) == ("java/lang/Float", "TYPE") { state.push(.classType("F")); return }
            if (owner, name) == ("java/lang/Double", "TYPE") { state.push(.classType("D")); return }
            if (owner, name) == ("java/lang/Void", "TYPE") { state.push(.classType("V")); return }
            for _ in 0 ..< slots { state.push(.other) }
        case .putstatic:
            for _ in 0 ..< slots { _ = state.pop() }
        case .getfield:
            _ = state.pop()
            for _ in 0 ..< slots { state.push(.other) }
        case .putfield:
            _ = state.pop()
            for _ in 0 ..< slots { _ = state.pop() }
        default:
            break
        }
    }

    private func applyInvocation(_ insn: Instruction, to state: inout RState) {
        guard let symbol = invokeSymbol(classFile, insn),
            let effect = invokeEffect(symbol)
        else {
            state.push(.other)
            return
        }
        var topFirst: [RValue] = []
        for _ in 0 ..< effect.pop { topFirst.append(state.pop()) }
        let operands = Array(topFirst.reversed())
        // determine result values
        var results: [RValue] = Array(repeating: .other, count: effect.push)
        if insn.opcode == .invokedynamic {
            for value in results.indices { results[value] = .other }
        } else if let produced = handleKnownCall(
            symbol: symbol, operands: operands, insn: insn, state: &state, pushCount: effect.push)
        {
            if effect.push == 0 {
                results = []
            } else {
                results = Array(produced.prefix(effect.push))
                while results.count < effect.push { results.append(.other) }
            }
        } else if effect.push > 0, !dependencies.isPlatform(symbol.owner),
            let summary = summarizeCall(symbol)
        {
            if effect.push == 1 { results = [summary] } else { results = Array(repeating: .other, count: effect.push) }
        }
        if effect.push == 2, results.count == 1 {
            results.append(.other)
        }
        for result in results { state.push(result) }
    }

    // MARK: reflection semantics

    private func handleKnownCall(
        symbol: InvokeSymbol, operands: [RValue], insn: Instruction,
        state: inout RState, pushCount: Int
    ) -> [RValue]? {
        let owner = symbol.owner
        let name = symbol.name
        let offset = insn.offset
        let receiver: RValue = symbol.hasReceiver ? (operands.first ?? .other) : .other
        let args: [RValue] = symbol.hasReceiver ? Array(operands.dropFirst()) : operands

        // Generic method invocation through a reflected member.
        if owner == "java/lang/reflect/Method", name == "invoke" {
            if case .method(let ref) = receiver {
                record(.method(ref), .invocation, offset: offset, detail: "Method.invoke")
                return [.other]
            }
            if case .lookupMethod(let ownerName, let memberName, let declaredOnly) = receiver {
                if memberName == "*" { return [.other] }
                let candidates = candidateMethods(
                    owner: ownerName, name: memberName, declaredOnly: declaredOnly)
                for ref in candidates { record(.method(ref), .invocation, offset: offset, detail: name) }
                return [.other]
            }
            unresolved(offset, operation: "Method.invoke", reason: "receiver Method target is unknown", scope: "application",
                hint: "reachability-metadata method entry")
            return [.other]
        }
        if owner == "java/lang/reflect/Constructor", name == "newInstance" {
            if case .constructor(let ref) = receiver {
                record(.method(ref), .construction, offset: offset, detail: "reflective construction")
                return [.other]
            }
            if case .lookupConstructor(let ownerName) = receiver {
                for ref in constructors(of: ownerName) { record(.method(ref), .construction, offset: offset, detail: "reflective construction") }
                return [.other]
            }
            unresolved(offset, operation: "Constructor.newInstance", reason: "receiver Constructor target is unknown", scope: "application",
                hint: "reachability-metadata constructor entry")
            return [.other]
        }
        if owner == "java/lang/reflect/Field",
            ["get", "getBoolean", "getByte", "getChar", "getShort", "getInt", "getLong", "getFloat", "getDouble",
             "set", "setBoolean", "setByte", "setChar", "setShort", "setInt", "setLong", "setFloat", "setDouble"].contains(name)
        {
            if case .field(let ownerName, let fieldName, let descriptor) = receiver {
                record(.field(owner: ownerName, name: fieldName, descriptor: descriptor), .fieldAccess, offset: offset, detail: name)
            } else if case .lookupField = receiver {
                return [.other]
            } else if case .lookupMethod = receiver {
                // not a field
            } else if case .string(let fieldName) = receiver {
                // only a name cannot identify the owner
                unresolved(offset, operation: "Field.\(name)", reason: "field owner is unknown", scope: "application",
                    hint: "reachability-metadata field entry")
            } else {
                unresolved(offset, operation: "Field.\(name)", reason: "field target is unknown", scope: "application",
                    hint: "reachability-metadata field entry")
            }
            return [.other]
        }

        if owner == "java/lang/Class" {
            switch name {
            case "forName":
                if case .string(let text) = args.first, !text.hasPrefix("[") {
                    let type = text.replacingOccurrences(of: ".", with: "/")
                    addType(type, capability: .introspection, offset: offset, detail: name)
                    let initializes: Bool
                    if args.count >= 2, let flag = intValue(args[1]) { initializes = flag != 0 } else { initializes = true }
                    if initializes { outcome.initialized.insert(type) }
                    return [.classType(type)]
                }
                let hintName = stringValue(args.first).map { "{\"type\":\"\($0)\"}" } ?? "a reachability-metadata reflection entry"
                unresolved(offset, operation: "Class.forName", reason: "class name is not a constant", scope: "application",
                    hint: hintName, kind: stringValue(args.first) == nil ? .computedClassName : .other)
                return [.other]
            case "getMethod", "getDeclaredMethod", "getConstructor", "getDeclaredConstructor",
                "getMethods", "getDeclaredMethods", "getConstructors", "getDeclaredConstructors",
                "getField", "getDeclaredField", "getFields", "getDeclaredFields":
                guard case .classType(let ownerName) = receiver, !ownerName.hasPrefix("[") else {
                    unresolved(offset, operation: "Class.\(name)", reason: "receiver class is unknown", scope: "application",
                        hint: "reachability-metadata reflection entry")
                    return [.other]
                }
                addType(ownerName, capability: .introspection, offset: offset, detail: "Class.\(name)")
                switch name {
                case "getDeclaredMethods":
                    addAllDeclaredMethods(ownerName, offset: offset)
                    return [.other]
                case "getMethods":
                    addAllPublicMethods(ownerName, offset: offset)
                    return [.other]
                case "getDeclaredConstructors", "getConstructors":
                    addConstructors(ownerName, publicOnly: name == "getConstructors", offset: offset)
                    return [.other]
                case "getDeclaredFields", "getFields":
                    addFields(ownerName, publicOnly: name == "getFields", offset: offset)
                    return [.other]
                case "getMethod", "getDeclaredMethod":
                    let declaredOnly = name == "getDeclaredMethod"
                    let methodName = stringValue(args.first)
                    let parameters = parameterTypes(args.count > 1 ? args[1] : nil, state: state)
                    guard let methodName else {
                        // A dynamic name on a known class is bounded by that class's methods.
                        for ref in candidateMethods(owner: ownerName, name: nil, publicOnly: !declaredOnly) {
                            record(.method(ref), .introspection, offset: offset, detail: "dynamic method lookup")
                        }
                        unresolved(offset, operation: "Class.\(name)", reason: "method name is not a constant",
                            scope: "methods of \(ownerName)", hint: "add the target method explicitly to reachability metadata")
                        return [.lookupMethod(owner: ownerName, name: "*", declaredOnly: declaredOnly)]
                    }
                    let candidates = candidateMethods(owner: ownerName, name: methodName,
                        publicOnly: !declaredOnly, declaredOnly: declaredOnly)
                    if let parameters {
                        let prefix = "(" + parameters.map { $0 ?? "Ljava/lang/Object;" }.joined() + ")"
                        let unknown = hasUnknown(parameters)
                        let matching = candidates.filter { unknown || $0.descriptor.hasPrefix(prefix) }
                        if matching.count == 1 {
                            record(.method(matching[0]), .introspection, offset: offset, detail: "Class.\(name)")
                            return [.method(matching[0])]
                        }
                        if !matching.isEmpty {
                            for ref in matching {
                                record(.method(ref), .introspection, offset: offset, detail: "Class.\(name) candidate")
                            }
                            return [.lookupMethod(owner: ownerName, name: methodName, declaredOnly: declaredOnly)]
                        }
                        // no match means the JVM throws NoSuchMethodException at runtime
                        return [.other]
                    }
                    for ref in candidates {
                        record(.method(ref), .introspection, offset: offset, detail: "Class.\(name) candidate")
                    }
                    if candidates.count == 1 { return [.method(candidates[0])] }
                    if candidates.isEmpty {
                        unresolved(offset, operation: "Class.\(name)", reason: "no candidate method \(methodName) was found",
                            scope: "methods of \(ownerName)", hint: "add the target method explicitly to reachability metadata")
                        return [.other]
                    }
                    return [.lookupMethod(owner: ownerName, name: methodName, declaredOnly: declaredOnly)]
                case "getDeclaredConstructor", "getConstructor":
                    let parameters = parameterTypes(args.first, state: state)
                    let all = constructors(of: ownerName)
                    if let parameters, !hasUnknown(parameters), parameters.allSatisfy({ $0 != nil }) {
                        let descriptor = "(" + parameters.map { $0! }.joined() + ")V"
                        if let match = all.first(where: { $0.descriptor == descriptor }) {
                            record(.method(match), .introspection, offset: offset, detail: "Class.\(name)")
                            return [.constructor(match)]
                        }
                        return [.other]
                    }
                    for ref in all {
                        record(.method(ref), .introspection, offset: offset, detail: "Class.\(name) candidate")
                    }
                    if all.count == 1 { return [.constructor(all[0])] }
                    return [.lookupConstructor(owner: ownerName)]
                case "getDeclaredField", "getField":
                    let declaredOnly = name == "getDeclaredField"
                    guard let fieldName = stringValue(args.first) else {
                        for (fOwner, fieldName, desc) in allFields(owner: ownerName, publicOnly: !declaredOnly, declaredOnly: declaredOnly) {
                            record(.field(owner: fOwner, name: fieldName, descriptor: desc), .introspection, offset: offset, detail: "dynamic field lookup")
                        }
                        unresolved(offset, operation: "Class.\(name)", reason: "field name is not a constant",
                            scope: "fields of \(ownerName)", hint: "add the target field explicitly to reachability metadata")
                        return [.lookupField(owner: ownerName)]
                    }
                    let matches = allFields(owner: ownerName, publicOnly: !declaredOnly, declaredOnly: declaredOnly)
                        .filter { $0.name == fieldName }
                    guard let match = matches.first else { return [.other] }
                    return [.field(owner: match.0, name: match.1, descriptor: match.2)]
                default:
                    break
                }
            case "getName", "getTypeName", "getCanonicalName":
                if case .classType(let name) = receiver, !name.hasPrefix("[") {
                    return [.string(name.replacingOccurrences(of: "/", with: "."))]
                }
                if case .classType(let name) = receiver {
                    return [.string(name)]
                }
                return [.other]
            case "newInstance":
                if case .classType(let ownerName) = receiver {
                    addType(ownerName, capability: .introspection, offset: offset, detail: name)
                    if let ctor = constructors(of: ownerName).first(where: { $0.descriptor == "()V" }) {
                        record(.method(ctor), .construction, offset: offset, detail: name)
                    }
                } else {
                    unresolved(offset, operation: "Class.newInstance", reason: "receiver class is unknown",
                        scope: "application", hint: "reachability-metadata reflection entry")
                }
                return [.other]
            default:
                return nil
            }
        }
        if owner == "java/lang/ClassLoader" && name == "loadClass" {
            if let text = stringValue(args.first), !text.hasPrefix("[") {
                let type = text.replacingOccurrences(of: ".", with: "/")
                addType(type, capability: .introspection, offset: offset, detail: name)
                return [.classType(type)]
            }
            unresolved(offset, operation: "ClassLoader.loadClass", reason: "class name is not a constant",
                scope: "application", hint: "a reachability-metadata reflection entry",
                kind: stringValue(args.first) == nil ? .computedClassName : .other)
            return [.other]
        }
        if owner == "java/lang/invoke/MethodHandles" && (name == "lookup" || name == "publicLookup") {
            return [.lookup]
        }
        if owner == "java/lang/invoke/MethodHandles$Lookup" {
            switch name {
            case "findVirtual", "findStatic", "findSpecial", "findConstructor", "findGetter", "findSetter", "findStaticGetter", "findStaticSetter":
                guard case .classType(let ownerName) = args.first else {
                    unresolved(offset, operation: "Lookup.\(name)", reason: "lookup class is unknown",
                        scope: "application", hint: "reachability-metadata reflection entry")
                    return [.other]
                }
                if name == "findConstructor" {
                    guard let type = args.dropFirst().first, case .methodType(let descriptor) = type,
                        let parsed = try? parseMethodDescriptor(descriptor)
                    else {
                        return [.lookupConstructor(owner: ownerName)]
                    }
                    let constructorDescriptor = "(" + (parsed.parameters.compactMap(jvmDescriptor).joined()) + ")V"
                    if let ref = constructors(of: ownerName).first(where: { $0.descriptor == constructorDescriptor }) {
                        record(.method(ref), .introspection, offset: offset, detail: name)
                        return [.constructor(ref)]
                    }
                    return [.other]
                }
                guard let memberName = stringValue(args.dropFirst().first) else {
                    unresolved(offset, operation: "Lookup.\(name)", reason: "member name is not a constant",
                        scope: "members of \(ownerName)", hint: "add the target member explicitly to reachability metadata")
                    return [.other]
                }
                if name.hasPrefix("find") && (name.contains("Getter") || name.contains("Setter")) && !name.contains("findVirtual") {
                    let typeArgument = args.dropFirst(2).first
                    var fieldDescriptor: String?
                    if let typeArgument, case .methodType(let descriptor) = typeArgument,
                        let parsed = try? parseMethodDescriptor(descriptor),
                        let fieldType = parsed.returns ?? parsed.parameters.first
                    {
                        fieldDescriptor = jvmDescriptor(fieldType)
                    } else if let typeArgument, let descriptor = descriptorOrUnknown(typeArgument) {
                        fieldDescriptor = descriptor
                    }
                    guard let fieldDescriptor else {
                        unresolved(offset, operation: "Lookup.\(name)", reason: "field type is unknown",
                            scope: "fields of \(ownerName)", hint: "add the target field explicitly to reachability metadata")
                        return [.field(owner: ownerName, name: memberName, descriptor: "Ljava/lang/Object;")]
                    }
                    return [.field(owner: ownerName, name: memberName, descriptor: fieldDescriptor)]
                }
                guard let type = args.dropFirst(2).first, case .methodType(let methodTypeDescriptor) = type else {
                    // fall back to candidate methods by name
                    let candidates = candidateMethods(owner: ownerName, name: memberName)
                    if candidates.count == 1 {
                        return [.method(candidates[0])]
                    }
                    if candidates.isEmpty {
                        unresolved(offset, operation: "Lookup.\(name)", reason: "method type is unknown",
                            scope: "methods of \(ownerName)", hint: "add the target method explicitly to reachability metadata")
                        return [.other]
                    }
                    return [.lookupMethod(owner: ownerName, name: memberName, declaredOnly: false)]
                }
                let descriptor = descriptorFromMethodType(methodTypeDescriptor)
                if let ref = resolveMethod(owner: ownerName, name: memberName, descriptor: descriptor) {
                    record(.method(ref), .introspection, offset: offset, detail: name)
                    return [.method(ref)]
                }
                return [.other]
            case "unreflect":
                if case .method(let ref) = args.first {
                    return [.method(ref)]
                }
                return [.other]
            case "unreflectConstructor":
                if case .constructor(let ref) = args.first {
                    return [.constructor(ref)]
                }
                return [.other]
            case "unreflectGetter", "unreflectSetter":
                if case .field(let fOwner, let fieldName, let descriptor) = args.first {
                    return [.field(owner: fOwner, name: fieldName, descriptor: descriptor)]
                }
                return [.other]
            default:
                return nil
            }
        }
        if owner == "java/lang/invoke/MethodType" && name == "methodType" {
            guard let resultType = args.first.flatMap(descriptorOrUnknown) else { return [.other] }
            var params: [String] = []
            if args.count == 1 {
                params = []
            } else if args.count == 2, case .array(let id) = args[1], let values = state.arrays[id] {
                for value in values {
                    guard let descriptor = descriptorOrUnknown(value) else { return [.other] }
                    params.append(descriptor)
                }
            } else if args.count == 2 {
                let types = args.dropFirst().map { descriptorOrUnknown($0) }
                if types.count == 1, case .array = args[1] { return [.other] }
                guard types.allSatisfy({ $0 != nil }) else { return [.other] }
                params = types.map { $0! }
            } else {
                // Last argument can be the varargs Class[] for the rest.
                var rest = Array(args.dropFirst())
                if let last = rest.last, case .array(let id) = last, let values = state.arrays[id] {
                    rest.removeLast()
                    for value in values {
                        guard let descriptor = descriptorOrUnknown(value) else { return [.other] }
                        params.append(descriptor)
                    }
                } else {
                    return [.other]
                }
                for value in rest {
                    guard let descriptor = descriptorOrUnknown(value) else { return [.other] }
                    params.append(descriptor)
                }
            }
            return [.methodType("(" + params.joined() + ")" + resultType)]
        }
        if (owner == "java/lang/invoke/MethodHandle" || owner.hasPrefix("java/lang/invoke/MethodHandle"))
            && (name == "invoke" || name == "invokeExact" || name == "invokeWithArguments")
        {
            var target: RValue = receiver
            if name == "invokeWithArguments", case .method = receiver { target = receiver }
            if case .method(let ref) = target {
                record(.method(ref), .invocation, offset: offset, detail: name)
            } else if case .constructor(let ref) = target {
                record(.method(ref), .construction, offset: offset, detail: name)
            } else if case .lookupConstructor(let ownerName) = target {
                for ref in constructors(of: ownerName) {
                    record(.method(ref), .construction, offset: offset, detail: name)
                }
            } else if case .lookupMethod(let ownerName, let memberName, let declaredOnly) = target {
                if memberName != "*" {
                    for ref in candidateMethods(owner: ownerName, name: memberName, declaredOnly: declaredOnly) {
                        record(.method(ref), .invocation, offset: offset, detail: name)
                    }
                }
            } else {
                unresolved(offset, operation: "MethodHandle.\(name)", reason: "method handle target is unknown",
                    scope: "application", hint: "a reachability-metadata reflection entry")
            }
            // MethodHandle invocation returns the target's return value. We do
            // not know it from the erased descriptor, so conservatively unknown.
            return nil
        }
        if owner.hasPrefix("com/fasterxml/jackson/") {
            for operand in operands {
                if case .jacksonType(let typeName) = operand {
                    let direction: JacksonDirection
                    if name.lowercased().contains("read") || name.lowercased().contains("convert")
                        || name.lowercased().contains("treeToValue")
                    {
                        direction = .read
                    } else {
                        direction = .write
                    }
                    addJacksonRequirements(typeName, direction: direction, offset: offset)
                }
            }
        }
        // A class given as `X.class` says nothing of what the mapper does with it, its subtypes included.
        if owner.hasPrefix("com/fasterxml/jackson/") || owner.hasPrefix("tools/jackson/"),
            ["read", "convert", "treeTo", "construct"].contains(where: name.hasPrefix)
        {
            for operand in operands {
                guard case .classType(let typeName) = operand, !typeName.hasPrefix("java/"),
                    !typeName.hasPrefix("com/fasterxml/"), !typeName.hasPrefix("tools/jackson/"),
                    dependencies.load(typeName) != nil
                else { continue }
                unresolved(offset, operation: "Jackson.\(name)",
                    reason: "mapping of a class given as a class literal is not analyzed",
                    scope: "members of \(typeName)", hint: "a reachability-metadata reflection entry")
            }
        }
        // Anonymous TypeReference subclasses initialize their generic type token.
        if name == "<init>", let file = dependencies.load(owner), let token = jacksonTokenType(file) {
            addJacksonRequirements(token, direction: .read, offset: offset)
        }
        return nil
    }

    private enum JacksonDirection { case read, write }

    private func addJacksonRequirements(_ type: String, direction: JacksonDirection, offset: Int) {
        var pending = [type]
        var seen = Set<String>()
        var budget = 64
        while let name = pending.popLast(), budget > 0 {
            budget -= 1
            guard seen.insert(name).inserted, !name.hasPrefix("java/"), let file = dependencies.load(name) else { continue }
            addType(name, capability: .introspection, offset: offset, detail: "Jackson binding")
            let constructorRefs = constructors(of: name)
            var preferred = constructorRefs.filter { $0.descriptor == "()V" }
            for method in file.methods where method.name == "<init>"
                && runtimeAnnotationTypes(file, method.attributes).contains("com/fasterxml/jackson/annotation/JsonCreator")
            {
                let ref = MethodRef(className: name, name: "<init>", descriptor: method.descriptor)
                if !preferred.contains(ref) { preferred.append(ref) }
            }
            for method in preferred {
                record(.method(method), .construction, offset: offset, detail: "Jackson binding")
            }
            if file.accessFlags & 0x0200 != 0 || containsRecordAttribute(file) {
                if let canonical = constructors(of: name).first {
                    record(.method(canonical), .construction, offset: offset, detail: "Jackson binding")
                }
            }
            for method in file.methods where method.name != "<clinit>" && method.name != "<init>" {
                let isStatic = method.accessFlags & 0x0008 != 0
                let isPublic = method.accessFlags & 0x0001 != 0
                guard !isStatic else { continue }
                let annotations = runtimeAnnotationTypes(file, method.attributes)
                let isGetter = method.name.hasPrefix("get") || method.name.hasPrefix("is")
                let isSetter = method.name.hasPrefix("set")
                let isJson = annotations.contains("com/fasterxml/jackson/annotation/JsonProperty")
                    || annotations.contains("com/fasterxml/jackson/annotation/JsonGetter")
                    || annotations.contains("com/fasterxml/jackson/annotation/JsonSetter")
                    || annotations.contains("com/fasterxml/jackson/annotation/JsonCreator")
                guard isJson || (isPublic && (isGetter || isSetter || method.name.isEmpty)) else { continue }
                let ref = MethodRef(className: name, name: method.name, descriptor: method.descriptor)
                if !isJson && !isPublic { continue }
                if isJson || (direction == .read && (isSetter || method.name == "<init>"))
                    || (direction == .write && isGetter) || (isGetter && isPublic)
                {
                    record(.method(ref), .invocation, offset: offset, detail: "Jackson binding")
                }
                if isGetter || isSetter || isJson {
                    _ = ref
                }
            }
            for field in file.fields where field.accessFlags & 0x0008 == 0 {
                let annotations = runtimeAnnotationTypes(file, field.attributes)
                let isJson = annotations.contains("com/fasterxml/jackson/annotation/JsonProperty")
                    || annotations.contains("com/fasterxml/jackson/annotation/JsonIgnore")
                if field.accessFlags & 0x0001 != 0 || isJson {
                    record(.field(owner: name, name: field.name, descriptor: field.descriptor),
                        .introspection, offset: offset, detail: "Jackson binding")
                }
                if let signature = file.genericSignature(in: field.attributes, descriptor: field.descriptor)?.types.first {
                    collectNestedTypes(signature, into: &pending)
                }
            }
            for method in file.methods where method.name != "<clinit>" {
                if let signature = file.genericSignature(in: method.attributes, descriptor: method.descriptor) {
                    for value in signature.types { collectNestedTypes(value, into: &pending) }
                    if let result = signature.result { collectNestedTypes(result, into: &pending) }
                }
            }
            if let supertypes = file.genericSupertypes {
                for value in supertypes.types { collectNestedTypes(value, into: &pending) }
            }
        }
    }

    private func collectNestedTypes(_ type: SignatureType, into list: inout [String]) {
        switch type {
        case .named(let name, let args, _):
            if !name.hasPrefix("java/") && !name.hasPrefix("reactor/") { list.append(name) }
            for arg in args { collectNestedTypes(arg, into: &list) }
        case .array(let value), .extends(let value), .supertype(let value):
            collectNestedTypes(value, into: &list)
        case .primitive, .variable, .wildcard:
            break
        }
    }

    private func runtimeAnnotationTypes(_ file: ClassFile, _ attributes: [AttributeInfo]) -> Set<String> {
        let annotations = (try? runtimeAnnotations(of: attributes, pool: file.pool, source: file.thisClass)) ?? []
        return Set(annotations.map(\.type))
    }

    private func containsRecordAttribute(_ file: ClassFile) -> Bool {
        file.attributes.contains { $0.name == "Record" }
    }

    private func jacksonTokenType(_ file: ClassFile) -> String? {
        guard let supertypes = file.genericSupertypes else { return nil }
        for type in supertypes.types {
            if case .named(let name, let args, _) = type,
                name == "com/fasterxml/jackson/core/type/TypeReference", let arg = args.first
            {
                switch arg {
                case .named(let nested, _, _): return nested
                case .extends(let bound), .supertype(let bound):
                    if case .named(let nested, _, _) = bound { return nested }
                    return nil
                default: return nil
                }
            }
        }
        return nil
    }

    private func isMethodTypeOrHandleType(_ name: String) -> Bool {
        name == "java/lang/invoke/MethodType" || name == "java/lang/invoke/MethodHandle"
    }

    private func descriptorOrUnknown(_ value: RValue) -> String? {
        switch value {
        case .classType(let name):
            if name.count == 1, "ZBCSIJFDV".contains(name) { return name }
            if name.hasPrefix("[") { return name }
            return "L\(name);"
        case .primitiveType(let descriptor):
            return descriptor
        case .array:
            return nil
        default:
            return nil
        }
    }

    private func descriptorFromMethodType(_ descriptor: String) -> String {
        descriptor
    }

    private func descriptorForParameters(_ params: RValue?, state: RState) -> [String?]? {
        guard let params else { return [] }
        guard case .array(let id) = params, let values = state.arrays[id] else { return nil }
        return values.map(descriptorOrUnknown)
    }

    private func parameterTypes(_ value: RValue?, state: RState) -> [String?]? {
        guard let value else { return [] }
        guard case .array(let id) = value, let values = state.arrays[id] else { return nil }
        return values.map(descriptorOrUnknown)
    }

    private func hasUnknown(_ list: [String?]?) -> Bool {
        guard let list else { return true }
        return list.contains { $0 == nil }
    }

    private func unresolved(
        _ offset: Int, operation: String, reason: String, scope: String, hint: String,
        kind: ReflectionUnresolvedKind = .other
    ) {
        recordUnresolved(
            offset: offset, operation: operation, reason: reason, fallbackScope: scope, hint: hint,
            kind: kind)
    }

    private func stringValue(_ value: RValue?) -> String? {
        if case .string(let text) = value { return text }
        return nil
    }

    private func intValue(_ value: RValue?) -> Int? {
        if case .int(let number) = value { return number }
        return nil
    }

    // MARK: member lookup helpers

    private func resolveMethod(owner: String, name: String, descriptor: String) -> MethodRef? {
        if let ref = dependencies.resolveMethod(owner, name, descriptor) { return ref }
        return nil
    }

    private func candidateMethods(
        owner: String, name: String?, publicOnly: Bool = false, declaredOnly: Bool = false
    ) -> [MethodRef] {
        let owners = declaredOnly ? [owner] : dependencies.ancestors(owner)
        var result: [MethodRef] = []
        var seen = Set<MethodRef>()
        for className in owners {
            guard let file = dependencies.load(className) else { continue }
            for method in file.methods {
                guard method.name != "<init>", method.name != "<clinit>" else { continue }
                if let name, method.name != name { continue }
                if publicOnly && method.accessFlags & 0x0001 == 0 { continue }
                let ref = MethodRef(className: className, name: method.name, descriptor: method.descriptor)
                if seen.insert(ref).inserted { result.append(ref) }
            }
        }
        return result
    }

    private func addAllDeclaredMethods(_ owner: String, offset: Int) {
        for ref in candidateMethods(owner: owner, name: nil, declaredOnly: true) {
            record(.method(ref), .introspection, offset: offset, detail: "method enumeration")
        }
    }

    private func addAllPublicMethods(_ owner: String, offset: Int) {
        for ref in candidateMethods(owner: owner, name: nil, publicOnly: true) {
            record(.method(ref), .introspection, offset: offset, detail: "method enumeration")
        }
    }

    private func constructors(of owner: String) -> [MethodRef] {
        guard let file = dependencies.load(owner) else { return [] }
        return file.methods.filter { $0.name == "<init>" }.map {
            MethodRef(className: owner, name: "<init>", descriptor: $0.descriptor)
        }
    }

    private func addConstructors(_ owner: String, publicOnly: Bool, offset: Int) {
        guard let file = dependencies.load(owner) else { return }
        for method in file.methods where method.name == "<init>" {
            if publicOnly && method.accessFlags & 0x0001 == 0 { continue }
            record(.method(MethodRef(className: owner, name: method.name, descriptor: method.descriptor)),
                .introspection, offset: offset, detail: "constructor enumeration")
        }
    }

    private func allFields(
        owner: String, publicOnly: Bool = false, declaredOnly: Bool = false
    ) -> [(owner: String, name: String, descriptor: String)] {
        let owners = declaredOnly ? [owner] : dependencies.ancestors(owner)
        var result: [(String, String, String)] = []
        var seen = Set<String>()
        for className in owners {
            guard let file = dependencies.load(className) else { continue }
            for field in file.fields {
                if publicOnly && field.accessFlags & 0x0001 == 0 { continue }
                if seen.insert(field.name).inserted {
                    result.append((className, field.name, field.descriptor))
                }
            }
        }
        return result.map { (owner: $0.0, name: $0.1, descriptor: $0.2) }
    }

    private func addFields(_ owner: String, publicOnly: Bool, offset: Int) {
        for field in allFields(owner: owner, publicOnly: publicOnly) {
            record(.field(owner: field.owner, name: field.name, descriptor: field.descriptor),
                .fieldAccess, offset: offset, detail: "field enumeration")
        }
    }

    // MARK: summaries for simple call chains

    private func summarizeCall(_ symbol: InvokeSymbol) -> RValue? {
        guard depth < 3, let parsed = try? parseMethodDescriptor(symbol.descriptor),
            let result = parsed.returns, !result.isCategory2
        else { return nil }
        var ref = dependencies.resolveMethod(symbol.owner, symbol.name, symbol.descriptor)
        if ref == nil {
            let candidate = MethodRef(className: symbol.owner, name: symbol.name, descriptor: symbol.descriptor)
            if dependencies.body(candidate) != nil { ref = candidate }
        }
        guard let ref else { return nil }
        if let cached = cache.values[ref] { return cached }
        if cache.running.contains(ref) { return nil }
        guard let (file, method) = dependencies.body(ref), let code = method.code,
            code.instructions.count <= 120, !ReflectionInference.mentionsReflection(file, code)
        else { return nil }
        // Only simple value-producing helpers are worth summarizing.
        if code.instructions.allSatisfy({ $0.opcode != .areturn }) { return nil }
        cache.running.insert(ref)
        let child = Engine(
            caller: ref, classFile: file, method: method, code: code,
            dependencies: dependencies, cache: cache, depth: depth + 1)
        _ = child.run()
        cache.running.remove(ref)
        let distinct = Set(child.returnValues.filter { $0 != .other })
        let value: RValue? = distinct.count == 1 ? distinct.first : nil
        if let value = value { cache.values[ref] = value }
        return value
    }
}

// MARK: - pool helpers used by the engine

private func classTarget(_ file: ClassFile, _ index: Int) -> String? {
    guard let entry = try? file.pool.entry(at: index, source: file.thisClass),
        case .class(let nameIndex) = entry,
        let name = try? file.pool.utf8(at: nameIndex, source: file.thisClass)
    else { return nil }
    return name
}


private func jvmDescriptor(_ type: JvmType) -> String? {
    switch type {
    case .int: return "I"
    case .float: return "F"
    case .long: return "J"
    case .double: return "D"
    case .null, .object: return nil
    case .array(let element, let dimensions):
        guard let base: String = {
            if case .object(let name) = element { return "L\(name);" }
            if case .int = element { return "I" }
            if case .float = element { return "F" }
            if case .long = element { return "J" }
            if case .double = element { return "D" }
            return nil
        }() else { return nil }
        return String(repeating: "[", count: dimensions) + base
    }
}

private final class DiagnosticReflectionClasses {
    let initial: [String: ClassFile]
    let loader: (String) -> ClassFile?
    var loaded: [String: ClassFile] = [:]

    init(initial: [String: ClassFile], loader: @escaping (String) -> ClassFile?) {
        self.initial = initial
        self.loader = loader
    }

    func file(_ name: String) -> ClassFile? {
        if let file = initial[name] { return file }
        if let file = loaded[name] { return file }
        guard let file = loader(name) else { return nil }
        loaded[name] = file
        return file
    }

    func method(_ ref: MethodRef) -> (ClassFile, MethodInfo)? {
        guard let file = file(ref.className),
            let method = file.methods.first(where: {
                $0.name == ref.name && $0.descriptor == ref.descriptor
            }), method.code != nil
        else { return nil }
        return (file, method)
    }

    func resolveMethod(owner: String, name: String, descriptor: String) -> MethodRef? {
        var seen = Set<String>()
        var pending = [owner]
        while let current = pending.popLast() {
            guard seen.insert(current).inserted, let file = file(current) else { continue }
            if file.methods.contains(where: { $0.name == name && $0.descriptor == descriptor }) {
                return MethodRef(className: current, name: name, descriptor: descriptor)
            }
            pending += file.interfaces
            if let superClass = file.superClass { pending.append(superClass) }
        }
        return nil
    }

    func ancestors(_ name: String) -> [String] {
        var out: [String] = []
        var seen = Set<String>([name])
        var current = name
        while let file = file(current), let superClass = file.superClass, seen.insert(superClass).inserted {
            out.append(superClass)
            current = superClass
        }
        return out
    }
}

/// Reachable application methods whose `Class.forName` or
/// `ClassLoader.loadClass` argument is computed at run time. This is a
/// diagnostic-only pass in modes that do not otherwise run reflection
/// inference; it does not add roots or requirements.
public func computedClassNameReflectionSites(
    methods: [MethodRef], classes: [String: ClassFile],
    applicationClasses: Set<String>,
    load: @escaping (String) -> ClassFile? = { _ in nil }
) -> [ReflectionUnresolvedSite] {
    let resolver = DiagnosticReflectionClasses(initial: classes, loader: load)
    let dependencies = ReflectionInferenceDependencies(
        load: { resolver.file($0) },
        resolveMethod: { resolver.resolveMethod(owner: $0, name: $1, descriptor: $2) },
        body: { resolver.method($0) },
        ancestors: { resolver.ancestors($0) },
        isPlatform: { isPlatformClassName($0) },
        metadataHints: [])
    var found = Set<ReflectionUnresolvedSite>()
    var seenMethods = Set<MethodRef>()
    // Filtered first: the application is a small part of the methods.
    for ref in methods.filter({ applicationClasses.contains($0.className) }).sorted(by: {
        ($0.className, $0.name, $0.descriptor) < ($1.className, $1.name, $1.descriptor)
    }) {
        guard seenMethods.insert(ref).inserted, let (classFile, method) = resolver.method(ref),
            let code = method.code, ReflectionInference.mentionsReflection(classFile, code)
        else { continue }
        let outcome = ReflectionInference.inspect(
            caller: ref, classFile: classFile, method: method, dependencies: dependencies)
        for site in outcome.unresolved where site.kind == .computedClassName {
            found.insert(site)
        }
    }
    return found.sorted {
        ($0.caller.className, $0.caller.name, $0.caller.descriptor, $0.offset, $0.operation)
            < ($1.caller.className, $1.caller.name, $1.caller.descriptor, $1.offset, $1.operation)
    }
}
