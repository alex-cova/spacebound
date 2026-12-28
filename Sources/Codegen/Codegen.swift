import ClassFile
import Analysis

/// Labels of the texts of literals. Each has a variable of its own that keeps
/// the String, `@<label>.string`.
private let literalPrefix = ".lit"

// MARK: - Mangling
//
// Every Java entity maps to one flat LLVM symbol: `sb_<class>_<member>_<descriptor>`.
// Each component escapes `_` -> `_u`, `/` -> `_s`, `$` -> `_d`, `<` -> `_l`,
// `>` -> `_g`, `(` -> `_p`, `)` -> `_q`, `[` -> `_a`, `;` -> `_e`; ASCII
// alphanumerics pass through, anything else becomes `_x<hex>`. The encoding
// is injective, so distinct entities never collide; it stays readable for
// `a/b/C.m(I)V` -> `sb_a_sb_C_m__pI_qV`.
//
// Known limitation (accepted): names differing only in ways the escape
// preserves are fine, but two *different* source spellings that escape
// identically would collide. The escape covers every character the JVM
// allows in these positions, so this cannot happen.

public func mangleComponent(_ s: String) -> String {
    // Bytes, because this makes most of the names in a module.
    var out: [UInt8] = []
    out.reserveCapacity(s.utf8.count + 16)
    func escape(_ letter: Unicode.Scalar) {
        out.append(UInt8(ascii: "_"))
        out.append(UInt8(ascii: letter))
    }
    for scalar in s.unicodeScalars {
        switch scalar {
        case "a" ... "z", "A" ... "Z", "0" ... "9": out.append(UInt8(ascii: scalar))
        case "_": escape("u")
        case "/": escape("s")
        case "$": escape("d")
        case "<": escape("l")
        case ">": escape("g")
        case "(": escape("p")
        case ")": escape("q")
        case "[": escape("a")
        case ";": escape("e")
        default: out += "_x\(String(scalar.value, radix: 16))".utf8
        }
    }
    return String(decoding: out, as: UTF8.self)
}

/// `sb_<class>_<method>_<descriptor>`.
public func mangleMethod(className: String, name: String, descriptor: String) -> String {
    "sb_\(mangleComponent(className))_\(mangleComponent(name))_\(mangleComponent(descriptor))"
}

/// `sb_<class>_fld_<field>_<descriptor>`.
public func mangleField(className: String, name: String, descriptor: String) -> String {
    "sb_\(mangleComponent(className))_fld_\(mangleComponent(name))_\(mangleComponent(descriptor))"
}

/// `<clinit>` guard called before any static use of the class.
public func mangleGuard(className: String) -> String {
    "sb_\(mangleComponent(className))_clinit_guard"
}

/// Lazily-set flag the guard checks.
public func mangleClinitDone(className: String) -> String {
    "sb_\(mangleComponent(className))_clinit_done"
}

/// Class metadata global: `%spacebound_class_t` instance for the runtime.
public func mangleClassMeta(className: String) -> String {
    "sb_\(mangleComponent(className))_class"
}

/// Vtable global: `[N x ptr]` of most-specific implementations.
public func mangleVtable(className: String) -> String {
    "sb_\(mangleComponent(className))_vtable"
}

/// Module constructor registering the class (and string statics).
public func mangleRegister(className: String) -> String {
    "sb_\(mangleComponent(className))_register"
}

/// Singleton for a non-capturing metafactory closure.
func mangleLambdaSingleton(className: String) -> String {
    "sb_\(mangleComponent(className))_singleton"
}

func llvmEscape(_ s: String) -> String {
    llvmEscape(Array(s.utf8))
}

func llvmEscape(_ bytes: [UInt8]) -> String {
    let digits = Array("0123456789ABCDEF".utf8)
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count + 16)
    for byte in bytes {
        switch byte {
        case 0x20 ..< 0x7F where byte != 0x22 && byte != 0x5C:
            out.append(byte)
        default:
            out += [0x5C, digits[Int(byte >> 4)], digits[Int(byte & 15)]]
        }
    }
    return String(decoding: out, as: UTF8.self)
}

/// Boxing call for a loaded field value of descriptor kind, or nil
/// for references (already objects).
func reflectBoxCall(kind: Character, value: String) -> String? {
    switch kind {
    case "Z": return "call ptr @spacebound_boolean_valueof(i32 \(value))"
    case "B": return "call ptr @spacebound_byte_valueof(i32 \(value))"
    case "C": return "call ptr @spacebound_character_valueof(i32 \(value))"
    case "S": return "call ptr @spacebound_short_valueof(i32 \(value))"
    case "I": return "call ptr @spacebound_integer_valueof(i32 \(value))"
    case "J": return "call ptr @spacebound_long_valueof(i64 \(value))"
    case "F": return "call ptr @spacebound_float_valueof(i32 \(value))"
    case "D": return "call ptr @spacebound_double_valueof(i64 \(value))"
    default: return nil
    }
}

/// Lines that load the function a virtual call reaches, and its value.
/// A proxy has a function that asks its handler. A built-in receiver has no
/// vtable: a JDK interface it implements can lead here, so those calls use
/// `builtinReceiverFunction` or trap. `tag` is a fresh SSA name that prefixes
/// every name used here. `constant` adds a string to the module, and
/// `define` a definition that modules share.
private func dispatchLines(
    receiver: String, slot: Int, owner: String, name: String, descriptor: String, tag: String,
    constant: (String) -> String, define: (String) -> Void
) -> (lines: [String], function: String) {
    let label = String(tag.dropFirst())
    let proxy = ProxyCall(owner: owner, name: name, descriptor: descriptor)
    define(proxy.definition)
    var targets = ["[ @\(proxy.symbol), \(tag).proxy ]", "[ \(tag).fn, \(tag).loaded ]"]
    // No built-in class implements an interface from outside the JDK.
    let canBeBuiltin = owner.hasPrefix("java/") || owner.hasPrefix("jdk/") || owner.hasPrefix("sun/")
    var lines = [
        "  \(tag).ispx = call i32 @spacebound_object_is_dynamic_proxy(ptr \(receiver))",
        "  \(tag).px = icmp ne i32 \(tag).ispx, 0",
        "  br i1 \(tag).px, label \(tag).proxy, label \(tag).object",
        "\(label).proxy:",
        "  br label \(tag).call",
        "\(label).object:",
        "  \(tag).cls = load ptr, ptr \(receiver)",
        "  \(tag).vtf = getelementptr %spacebound_class_t, ptr \(tag).cls, i32 0, i32 3",
        "  \(tag).vt = load ptr, ptr \(tag).vtf",
    ]
    if canBeBuiltin {
        lines += [
            "  \(tag).none = icmp eq ptr \(tag).vt, null",
            "  br i1 \(tag).none, label \(tag).builtin, label \(tag).loaded",
            "\(label).builtin:",
        ]
        if let builtin = builtinReceiverFunction(name: name, descriptor: descriptor) {
            if name == "run" {
                lines.append("  store i32 \(slot), ptr @spacebound_slot_run")
            }
            lines.append("  br label \(tag).call")
            targets.append("[ @\(builtin), \(tag).builtin ]")
        } else {
            lines.append(
                "  call void @spacebound_trap_builtin_call(ptr \(receiver), ptr \(constant("\(owner).\(name)")))")
            lines.append("  unreachable")
        }
    } else {
        lines.append("  br label \(tag).loaded")
    }
    lines += [
        "\(label).loaded:",
        "  \(tag).slot = getelementptr ptr, ptr \(tag).vt, i32 \(slot)",
        "  \(tag).fn = load ptr, ptr \(tag).slot",
        "  br label \(tag).call",
        "\(label).call:",
        "  \(tag).target = phi ptr \(targets.joined(separator: ", "))",
    ]
    return (lines, "\(tag).target")
}

/// The card table of the collector: `SB_GC_CARD_SHIFT` and `SB_GC_CARDS` in
/// sb_gc.h.
let gcCardShift = 10
let gcCardCount = 1 << 21

/// How a value of a type is kept in fields and arrays, and what a method
/// computes with. The sizes are those of the JVM, which `Unsafe` and
/// `VarHandle` callers count on.
struct MemoryType: Equatable {
    /// First letter of the descriptor.
    let kind: Character

    init(_ descriptor: String) { kind = descriptor.first ?? "L" }

    var bytes: Int {
        switch kind {
        case "Z", "B": return 1
        case "C", "S": return 2
        case "I", "F": return 4
        default: return 8
        }
    }

    /// The LLVM type in memory.
    var stored: String {
        switch kind {
        case "J", "D": return "i64"
        case "L", "[": return "ptr"
        default: return "i\(bytes * 8)"
        }
    }

    /// The LLVM type that a method computes with.
    var computed: String { bytes < 4 ? "i32" : stored }

    /// Lines that turn a stored value into one that a method computes with.
    func widened(_ value: String, as result: String) -> String {
        "  \(result) = \(kind == "Z" || kind == "C" ? "zext" : "sext") \(stored) \(value) to i32"
    }

    /// Lines that read memory. A volatile read is a sequentially consistent
    /// atomic (JLS 17.4). Fields and elements are naturally aligned.
    func loadLines(into result: String, from address: String, isVolatile: Bool = false) -> [String] {
        let value = bytes < 4 ? "\(result).s" : result
        let load =
            isVolatile
            ? "  \(value) = load atomic \(stored), ptr \(address) seq_cst, align \(bytes)"
            : "  \(value) = load \(stored), ptr \(address)"
        return bytes < 4 ? [load, widened(value, as: result)] : [load]
    }

    /// Lines that write memory. `temporary` is an unused name.
    func storeLines(_ value: String, to address: String, temporary: String, isVolatile: Bool = false) -> [String] {
        let narrow = bytes < 4 ? ["  \(temporary) = trunc i32 \(value) to \(stored)"] : []
        let kept = bytes < 4 ? temporary : value
        return narrow + [
            isVolatile
                ? "  store atomic \(stored) \(kept), ptr \(address) seq_cst, align \(bytes)"
                : "  store \(stored) \(kept), ptr \(address)"
        ]
    }
}

// MARK: - Context

/// Everything the emitter needs beyond one class: hierarchy for field
/// resolution, the set of loaded classes that define `<clinit>`, and the
/// LLVM target triple recorded in every module.
public struct CodegenContext: Sendable {
    public let hierarchy: ClassHierarchy
    public let clinits: Set<String>
    /// For classes of this unit, the interfaces whose initializers run before
    /// their own; see `initializedInterfaces`. A class that has some and no
    /// initializer is in `clinits` as well.
    let interfaceClinits: [String: [String]]
    public let targetTriple: String
    /// The sorted (name, descriptor) of every non-static, non-private
    /// instance method in loaded code.
    public let vtableSlots: [(name: String, descriptor: String)]
    /// `name\ndescriptor` → slot. Built once so virtual calls do not scan
    /// the slot table linearly (a full JDK probe would otherwise be quadratic).
    let vtableIndex: [String: Int]
    /// Whether signatures that no class has both of share a number.
    let sharesVtableNumbers: Bool
    /// Classes implemented by precompiled archives. Direct calls to their
    /// methods resolve to archive symbols; their bodies are never compiled
    /// here, so `code == nil` is expected, not missing.
    public let libs: Set<String>
    /// Invokes a constant-format proof excluded. A taken edge throws.
    /// Inventory passes an empty set so a probe still reports the real blocker.
    public let deadInvokes: Set<DeadInvoke>
    /// Enum types compiled into the image (closed-image enum registration).
    public let enumClasses: Set<String>
    /// Bodies compiled in this unit. Nil means every loaded method with
    /// code is compiled. Vtables only reference compiled bodies.
    public let compiledMethods: Set<MethodRef>?
    /// Methods of the JDK without code that calls through a table reach.
    public let hookedTargets: Set<MethodRef>
    /// The methods that the program reaches without its expressions. Another
    /// one that Spacebound cannot compile throws when it is called. Nil if
    /// that fails the build for all of them.
    public let requiredMethods: Set<MethodRef>?
    /// Whether reflection can call a method without looking for one that
    /// overrides it.
    var callsExactly: Bool { compiledMethods?.contains(exactCallMethod) ?? true }
    /// Whether the program asks for the classes of a nest.
    var nestNames: Bool {
        compiledMethods?.contains { $0.className == "java/lang/ClassMethods" && $0.name == "getNestMembers" } ?? true
    }
    /// Whether the program has a `CallClass`.
    public var hasCallClasses: Bool { compiledMethods?.contains { CallClass.contains($0.className) } == true }

    /// Whether the program has a `MemberClass`.
    public var hasMemberClasses: Bool { hierarchy.classes.keys.contains(where: MemberClass.contains) }
    /// Admitted OpenJDK classes, and those of AspectJ, whose `assert`
    /// statements compile as disabled (`-ea` is never honored, matching the JVM default). Every
    /// other class with assert statements is still rejected, because a
    /// silent pass would contradict `-ea` expectations. The driver only
    /// lists classes whose `<clinit>` it also enqueues, so
    /// `$assertionsDisabled` is guaranteed true at run time.
    public let assertionsAsDisabled: Set<String>
    /// Every OpenJDK class admitted into this build (default slice,
    /// `--admit`, and hierarchy shells). Class-level sweeps that exist to
    /// fail fast on unreached members skip these: reached members still hit
    /// the method-level diagnostics.
    public let admittedClasses: Set<String>
    /// Whether reflection reaches the members of a class: emit accessors for
    /// them. Minimal mode has none, and leaves images unchanged.
    public let isReflected: @Sendable (String) -> Bool
    /// The methods that expressions may call, on these classes of the JDK.
    public let expressionMethods: Set<String>
    /// Classes whose objects the program can write to an object stream.
    public let serialClasses: Set<String>
    public let writesLambdas: Bool
    public let expressionClasses: Set<String>
    /// Whether the program makes dynamic proxies.
    public let makesProxies: Bool
    /// Classes nothing provides, when the build lowers them to run-time errors.
    public let missingClasses: MissingClasses
    /// Contents of the `jdkDataFiles` that classes of this build read, by path.
    public let jdkData: [String: [UInt8]]
    /// Whether the program records which methods ran; see `emitCoverage`.
    public let recordsCoverage: Bool
    /// Whether the inputs supply a `java.net.spi.InetAddressResolverProvider`.
    /// Then `InetAddress.resolver()` runs the JDK's ServiceLoader path instead
    /// of the built-in resolver hook.
    public let hasHostResolverProvider: Bool
    /// Whether reflection tables are kept only for classes reflection can
    /// reach (`--reflection=app`). Other classes still register their class
    /// modifiers and nesting but carry no member or annotation tables.
    public let reflectionTablesForReflectedOnly: Bool

    public init(
        hierarchy: ClassHierarchy, clinits: Set<String>, targetTriple: String,
        vtableSlots: [(name: String, descriptor: String)] = [],
        sharedVtableNumbers: [String: Int]? = nil,
        libs: Set<String> = [],
        deadInvokes: Set<DeadInvoke> = [],
        enumClasses: Set<String> = [],
        compiledMethods: Set<MethodRef>? = nil,
        hookedTargets: Set<MethodRef> = [],
        requiredMethods: Set<MethodRef>? = nil,
        assertionsAsDisabled: Set<String> = [],
        admittedClasses: Set<String> = [],
        isReflected: @escaping @Sendable (String) -> Bool = { _ in false },
        expressionMethods: Set<String> = [],
        expressionClasses: Set<String> = [],
        serialClasses: Set<String> = [],
        writesLambdas: Bool = false,
        makesProxies: Bool = false,
        missingClasses: MissingClasses = .none,
        jdkData: [String: [UInt8]] = [:],
        recordsCoverage: Bool = false,
        hasHostResolverProvider: Bool = false,
        reflectionTablesForReflectedOnly: Bool = false
    ) {
        self.recordsCoverage = recordsCoverage
        self.hasHostResolverProvider = hasHostResolverProvider
        self.reflectionTablesForReflectedOnly = reflectionTablesForReflectedOnly
        self.jdkData = jdkData
        self.missingClasses = missingClasses
        self.hierarchy = hierarchy
        var interfaceClinits: [String: [String]] = [:]
        // Few interfaces have constants to compute and methods with a body.
        if clinits.contains(where: { hierarchy.isInterface($0) }) {
            for name in hierarchy.classes.keys where !libs.contains(name) {
                let interfaces = hierarchy.initializedInterfaces(of: name).filter(clinits.contains)
                if !interfaces.isEmpty { interfaceClinits[name] = interfaces }
            }
        }
        self.interfaceClinits = interfaceClinits
        self.clinits = clinits.union(interfaceClinits.keys)
        self.targetTriple = targetTriple
        self.vtableSlots = vtableSlots
        self.enumClasses = enumClasses
        self.compiledMethods = compiledMethods
        self.hookedTargets = hookedTargets
        self.requiredMethods = requiredMethods
        self.assertionsAsDisabled = assertionsAsDisabled
        self.admittedClasses = admittedClasses
        self.isReflected = isReflected
        self.expressionMethods = expressionMethods
        self.serialClasses = serialClasses
        self.writesLambdas = writesLambdas
        self.expressionClasses = expressionClasses
        self.makesProxies = makesProxies
        sharesVtableNumbers = sharedVtableNumbers != nil
        if let sharedVtableNumbers {
            self.vtableIndex = sharedVtableNumbers
        } else {
            var index: [String: Int] = [:]
            index.reserveCapacity(vtableSlots.count)
            for (i, slot) in vtableSlots.enumerated() {
                index["\(slot.name)\n\(slot.descriptor)"] = i
            }
            self.vtableIndex = index
        }
        self.libs = libs
        self.deadInvokes = deadInvokes
    }
}

public func vtableIndex(of name: String, descriptor: String, in context: CodegenContext) -> Int? {
    context.vtableIndex["\(name)\n\(descriptor)"]
}

/// Runtime function that answers a call on a built-in receiver. Built-in
/// classes have no vtable. It takes the same arguments as the Java method.
func builtinReceiverFunction(name: String, descriptor: String) -> String? {
    switch (name, descriptor) {
    case ("toString", "()Ljava/lang/String;"): return "spacebound_builtin_to_string"
    case ("equals", "(Ljava/lang/Object;)Z"): return "spacebound_builtin_equals"
    case ("hashCode", "()I"): return "spacebound_builtin_hash_code"
    case ("compareTo", "(Ljava/lang/Object;)I"): return "spacebound_builtin_compare_to"
    case ("intValue", "()I"): return "spacebound_builtin_int_value"
    case ("shortValue", "()S"): return "spacebound_builtin_short_value"
    case ("byteValue", "()B"): return "spacebound_builtin_byte_value"
    case ("longValue", "()J"): return "spacebound_builtin_long_value"
    case ("doubleValue", "()D"): return "spacebound_builtin_double_value"
    case ("floatValue", "()F"): return "spacebound_builtin_float_value"
    case ("isEmpty", "()Z"): return "spacebound_builtin_is_empty"
    case ("getTypeName", "()Ljava/lang/String;"): return "spacebound_builtin_get_type_name"
    case ("typeName", "()Ljava/lang/String;"): return "spacebound_builtin_type_name"
    case ("run", "()V"): return "spacebound_builtin_run"
    case ("length", "()I"): return "spacebound_builtin_length"
    case ("charAt", "(I)C"): return "spacebound_builtin_char_at"
    case ("subSequence", "(II)Ljava/lang/CharSequence;"): return "spacebound_builtin_sub_sequence"
    case ("append", "(Ljava/lang/CharSequence;)Ljava/lang/Appendable;"): return "spacebound_builtin_append"
    case ("append", "(Ljava/lang/CharSequence;II)Ljava/lang/Appendable;"):
        return "spacebound_builtin_append_range"
    case ("append", "(C)Ljava/lang/Appendable;"): return "spacebound_builtin_append_char"
    // The streams of a socket.
    case ("read", "()I"): return "spacebound_builtin_read"
    case ("write", "(I)V"): return "spacebound_builtin_write"
    case ("flush", "()V"): return "spacebound_builtin_flush"
    case ("close", "()V"): return "spacebound_builtin_close"
    // The group of a thread without its own handler.
    case ("uncaughtException", "(Ljava/lang/Thread;Ljava/lang/Throwable;)V"): return "spacebound_builtin_uncaught"
    default: return reflectionSupertypeFunction(name: name, descriptor: descriptor)
    }
}

/// Codegen one method and discard the IR. Returns the first diagnostic,
/// or nil when the body compiles. Metadata and vtables are not emitted;
/// slot lookup still uses `context.vtableIndex`.
public func firstCodegenDiagnostic(
    _ classFile: ClassFile,
    method: MethodInfo,
    analysis: MethodAnalysis,
    context: CodegenContext
) -> UnsupportedDiagnostic? {
    var stops = false
    return codegenProbe(classFile, method: method, analysis: analysis, context: context, stops: &stops)
}

/// `firstCodegenDiagnostic`. `stops` tells whether the code has a call that
/// ends the program, because the method called exists by name only.
public func codegenProbe(
    _ classFile: ClassFile, method: MethodInfo, analysis: MethodAnalysis, context: CodegenContext, stops: inout Bool
) -> UnsupportedDiagnostic? {
    let source = classFile.thisClass
    do {
        var emitter = try MethodEmitter(
            classFile: classFile, method: method, analysis: analysis,
            context: context, source: source)
        var declares = Set<String>()
        var fieldGlobals: [String: String] = [:]
        var stringConstants: [(label: String, value: [UInt8])] = []
        var stringStaticInits: [(global: String, value: [UInt8])] = []
        let text = try emitter.run(
            declares: &declares, fieldGlobals: &fieldGlobals,
            stringConstants: &stringConstants, stringStaticInits: &stringStaticInits)
        stops = text.contains("@spacebound_trap_unimplemented_jdk")
        return nil
    } catch let error as UnsupportedDiagnostic {
        return methodReferenceDiagnostic(error, in: classFile)
    } catch {
        return UnsupportedDiagnostic(
            context: MethodContext(
                className: classFile.thisClass, methodName: method.name,
                descriptor: method.descriptor),
            offset: nil, message: "codegen failed: \(error)")
    }
}

/// Whether a codeless method is implemented after all: concrete methods of
/// precompiled libraries live in the archive. Abstract and native methods
/// never have bodies, so they still trap or fail precisely.
/// The class whose guard initializes `cls`: itself when it has a
/// `<clinit>`, else the nearest superclass that does.
public func initGuardClass(for cls: String, context: CodegenContext) -> String? {
    var current: String? = cls
    // The runtime has `Thread`, which needs no initializer.
    while let name = current, name != threadOwner {
        if context.clinits.contains(name) { return name }
        current = context.hierarchy.classes[name]?.superClass
    }
    return nil
}

func libImplements(className: String, accessFlags: UInt16, libs: Set<String>) -> Bool {
    libs.contains(className) && accessFlags & 0x0400 == 0 && accessFlags & 0x0100 == 0
}

/// Whether an instance of `start` has a real body for this virtual slot:
/// bytecode compiled in this unit, a concrete library method, a single
/// maximally specific interface default, or a runtime default (`toString`,
/// `hashCode`, `equals`). An abstract declaration on the class chain
/// overrides a default and does not count. Matches the vtable: anything
/// else is `spacebound_trap_abstract`.
func concreteSlotProvided(
    hierarchy: ClassHierarchy, start: String, name: String, descriptor: String, libs: Set<String>
) -> Bool {
    if vtableDefault(name: name, descriptor: descriptor) != nil {
        return true
    }
    var current: String? = start
    while let cls = current {
        guard let classFile = hierarchy.classes[cls] else { break }
        if let method = classFile.methods.first(where: {
            $0.name == name && $0.descriptor == descriptor
                && $0.accessFlags & 0x0008 == 0 && $0.accessFlags & 0x0002 == 0
        }) {
            return method.code != nil
                || libImplements(className: cls, accessFlags: method.accessFlags, libs: libs)
        }
        current = classFile.superClass
    }
    return interfaceDefaultProvider(
        hierarchy: hierarchy, start: start, name: name, descriptor: descriptor, libs: libs) != nil
}

/// The unique maximally specific interface default for this slot.
/// Two unrelated defaults are ambiguous, so the slot stays a trap.
/// A declaration on the class chain is handled by the caller and wins.
func interfaceDefaultProvider(
    hierarchy: ClassHierarchy, start: String, name: String, descriptor: String, libs: Set<String>
) -> (className: String, method: MethodInfo)? {
    guard let found = hierarchy.maximallySpecificInterfaceMethod(
        of: start, name: name, descriptor: descriptor
    ) else { return nil }
    let method = found.1
    if method.accessFlags & 0x0400 != 0 || method.accessFlags & 0x0100 != 0 { return nil }
    guard method.code != nil || libImplements(
        className: found.0, accessFlags: method.accessFlags, libs: libs
    ) else { return nil }
    return (found.0, method)
}

/// One metafactory closure emitted into the caller's module.
struct EmittedLambda {
    let className: String
    let interfaceName: String
    /// See `LambdaSite.markers`.
    let markers: [String]
    let samName: String
    /// The function for each descriptor of the method.
    let trampolines: [String: String]
    let captureDescriptors: [String]
    let functionIR: String
    /// See `serialForm(of:)`.
    let serialForm: String?
    var captureCount: Int { captureDescriptors.count }
    var interfaces: [String] { [interfaceName] + markers }
}

/// SSA names for a trampoline. Separate from the caller's `fresh` counter
/// because the trampoline is its own LLVM function.
struct LambdaIR {
    var lines: [String] = []
    var n = 0

    mutating func emit(_ line: String) {
        lines.append(line)
    }

    mutating func fresh(_ prefix: String) -> String {
        n += 1
        return "\(prefix)\(n)"
    }

    func text() -> String {
        lines.joined(separator: "\n")
    }
}

func lambdaNativeType(_ descriptor: String) -> String {
    switch descriptor {
    case "B", "C", "S", "Z", "I", "F": return "i32"
    case "J", "D": return "i64"
    default: return "ptr"
    }
}

// MARK: - Module generation

/// Emit one LLVM module (textual IR) for a class. `methods` carries the
/// reachable methods of this class with their dataflow analyses; methods
/// outside the phase-4 subset throw `UnsupportedDiagnostic`.
func betaSubsetInvokeRejection(owner: String, name: String) -> String? {
    // Thread.start/join/interrupt lower to joinable pthreads with a sticky
    // interrupt flag; interruption during wait/notify stays out (wait/notify
    // do), as do the ThreadDeath and stop/suspend/resume relics.
    if owner == "java/lang/Thread",
        name == "stop" || name == "suspend" || name == "resume"
    {
        return "Thread.\(name) is outside the Beta subset"
    }
    return nil
}

/// Preview shapes stay outside the subset. Records lower field-by-field
/// through the ObjectMethods bootstrap; sealed classes load normally (the
/// permits list needs no runtime behavior beyond hierarchy queries).
func betaSubsetClassRejection(
    _ classFile: ClassFile, assertionsAsDisabled: Set<String> = [], admittedClasses: Set<String> = []
) -> String? {
    // javac lowers `assert` to `$assertionsDisabled` plus `AssertionError`.
    // The disabled-status hook alone stays available: AssertHook matched the JVM.
    // `-ea` cannot be honored, so a class that contains assert statements is
    // rejected, unless the driver takes them as disabled, as the JVM does
    // without `-ea`. It guarantees that their `<clinit>` runs, so that
    // `$assertionsDisabled` is true.
    if classUsesAssertStatements(classFile), !assertionsAsDisabled.contains(classFile.thisClass) {
        return "assertions are outside the Beta subset"
    }
    // Unreachable methods are not compiled. Synchronized methods lower to
    // runtime monitors at emission (entry enter, exit on every return and
    // unwind), so no class-level sweep remains here.
    return nil
}

func classUsesAssertStatements(_ classFile: ClassFile) -> Bool {
    var sawDisabled = classFile.fields.contains { $0.name == "$assertionsDisabled" }
    var sawAssertionError = false
    for item in classFile.pool.allEntries(source: classFile.thisClass) {
        switch item.entry {
        case .utf8(let value) where value == "$assertionsDisabled":
            sawDisabled = true
        case .class:
            if (try? classFile.pool.className(at: item.index, source: classFile.thisClass))
                == "java/lang/AssertionError"
            {
                sawAssertionError = true
            }
        default:
            break
        }
    }
    return sawDisabled && sawAssertionError
}

public func generateModule(
    _ classFile: ClassFile,
    methods: [(method: MethodInfo, analysis: MethodAnalysis)],
    context: CodegenContext
) throws -> String {
    let (module, diagnostics) = generateModuleLenient(classFile, methods: methods, context: context)
    if let first = diagnostics.first {
        throw first
    }
    return module
}

/// Emit one LLVM module, collecting a diagnostic per failing method instead
/// of stopping at the first. Failing methods are omitted from the module, so
/// it is only compilable when `diagnostics` is empty; the driver enforces
/// that by throwing before invoking Clang whenever any diagnostic exists.
public func generateModuleLenient(
    _ classFile: ClassFile,
    methods: [(method: MethodInfo, analysis: MethodAnalysis)], unsupported: [MethodInfo] = [],
    context: CodegenContext
) -> (module: String, diagnostics: [UnsupportedDiagnostic]) {
    var gen = ModuleGen(classFile: classFile, methods: methods, context: context)
    gen.unsupported = unsupported
    return gen.runLenient()
}

/// Emit a metadata-only module for a loaded superclass with no reachable
/// methods of its own: class metadata, vtable, and registration, so that
/// subclass metadata links and dynamic dispatch keep working.
public func generateMetadataModule(_ classFile: ClassFile, context: CodegenContext) throws -> String {
    var gen = ModuleGen(classFile: classFile, methods: [], context: context)
    return try gen.runMetadataOnly()
}

struct ModuleGen {
    let classFile: ClassFile
    let methods: [(method: MethodInfo, analysis: MethodAnalysis)]
    /// Methods that throw. See `CodegenContext.requiredMethods`.
    var unsupported: [MethodInfo] = []
    /// Why, for those that code generation found.
    var reasons: [String: String] = [:]
    let context: CodegenContext
    let source: String
    var lines: [String] = []
    var declares: Set<String> = []
    var stringConstants: [(label: String, value: [UInt8])] = []
    /// By their names, the functions of `hookCallerReference` and what they call.
    var hookCallers: [String: (owner: String, method: MethodInfo, exactly: Bool)] = [:]

    init(classFile: ClassFile, methods: [(method: MethodInfo, analysis: MethodAnalysis)], context: CodegenContext) {
        self.classFile = classFile
        self.methods = methods
        self.context = context
        self.source = classFile.thisClass
    }

    mutating func runLenient() -> (module: String, diagnostics: [UnsupportedDiagnostic]) {
        if let message = betaSubsetClassRejection(
            classFile, assertionsAsDisabled: context.assertionsAsDisabled,
            admittedClasses: context.admittedClasses)
        {
            return ("", [UnsupportedDiagnostic(
                context: MethodContext(
                    className: classFile.thisClass, methodName: "", descriptor: ""),
                offset: nil, message: message)])
        }
        emit("; Module \(classFile.thisClass)")
        emit("target triple = \"\(context.targetTriple)\"")
        emit("")
        emitRuntimeDeclares()
        // Declares for every reachable method first (recursion-safe),
        // then field globals, guard, metadata, and bodies.
        for (method, _) in methods {
            guard let parsed = try? parseMethodDescriptor(method.descriptor) else { continue }
            declares.insert(llvmDeclare(
                mangled: mangleMethod(
                    className: classFile.thisClass, name: method.name, descriptor: method.descriptor),
                returns: parsed.returns, params: parsed.parameters,
                isStatic: method.accessFlags & 0x0008 != 0))
        }
        // Cross-module references are collected during body emission;
        // declares go out before defines, so buffer bodies separately.
        // A failing method contributes one diagnostic and is omitted.
        var bodies: [String] = []
        var emitted: [String] = []
        var diagnostics: [UnsupportedDiagnostic] = []
        var fieldGlobals: [String: String] = [:] // mangled -> declare/define line
        var stringStaticInits: [(global: String, value: [UInt8])] = []
        var lambdas: [EmittedLambda] = []
        for (method, analysis) in methods {
            do {
                if let body = try replacementBody(of: method) {
                    bodies.append(body)
                    emitted.append(mangleMethod(
                        className: classFile.thisClass, name: method.name, descriptor: method.descriptor))
                    continue
                }
                var emitter = try MethodEmitter(
                    classFile: classFile, method: method, analysis: analysis,
                    context: context, source: source)
                bodies.append(try emitter.run(
                    declares: &declares,
                    fieldGlobals: &fieldGlobals,
                    stringConstants: &stringConstants,
                    stringStaticInits: &stringStaticInits))
                lambdas.append(contentsOf: emitter.emittedLambdas)
                emitted.append(mangleMethod(
                    className: classFile.thisClass, name: method.name,
                    descriptor: method.descriptor))
            } catch let error as UnsupportedDiagnostic {
                if context.requiredMethods?.contains(MethodRef(
                    className: classFile.thisClass, name: method.name, descriptor: method.descriptor)) == false
                {
                    unsupported.append(method)
                    reasons[method.name + method.descriptor] = error.message
                } else {
                    diagnostics.append(methodReferenceDiagnostic(error, in: classFile))
                }
            } catch {
                diagnostics.append(UnsupportedDiagnostic(
                    context: MethodContext(
                        className: classFile.thisClass, methodName: method.name,
                        descriptor: method.descriptor),
                    offset: nil, message: "codegen failed: \(error)"))
            }
        }
        for method in unsupported {
            guard let parsed = try? parseMethodDescriptor(method.descriptor) else { continue }
            let mangled = mangleMethod(
                className: classFile.thisClass, name: method.name, descriptor: method.descriptor)
            let (exception, exceptionLength) = stringConstant(
                "java/lang/UnsupportedOperationException", prefix: ".unsupported")
            let name = classFile.thisClass.replacingOccurrences(of: "/", with: ".")
            let reason = reasons[method.name + method.descriptor].map { ": \($0)" } ?? ""
            let (message, messageLength) = stringConstant(
                "Spacebound cannot compile \(name).\(method.name)\(reason)", prefix: ".unsupported")
            let localLinkage = isModuleLocalMethod(method, in: classFile) ? "internal " : ""
            bodies.append(
                llvmDeclare(
                    mangled: mangled, returns: parsed.returns, params: parsed.parameters,
                    isStatic: method.accessFlags & 0x0008 != 0
                ).replacingOccurrences(of: "declare ", with: "define " + localLinkage) + " nounwind {")
            bodies.append(
                "  call void @spacebound_throw_builtin(ptr \(constPtr(exception, exceptionLength)), ptr \(constPtr(message, messageLength)))"
            )
            bodies.append("  ret \(parsed.returns == nil ? "void" : "\(llvmReturn(parsed.returns)) zeroinitializer")")
            bodies.append("}")
            emitted.append(mangled)
        }
        let callers = nativeCallers(fieldGlobals: &fieldGlobals, stringStaticInits: &stringStaticInits)
        bodies += callers
        defineReflectedStatics(fieldGlobals: &fieldGlobals, stringStaticInits: &stringStaticInits)
        // Full-reflection invocation helpers.
        let emittedSet = Set(emitted)
        bodies.append(contentsOf: emitReflectInvoke(emittedBodies: emittedSet))
        bodies.append(contentsOf: emitReflectConstruct(emittedBodies: emittedSet))
        defineRemainingStatics(fieldGlobals: &fieldGlobals)
        emitMetaGlobals(fieldGlobals: &fieldGlobals)
        // LLVM refuses a declaration of a function that the module defines.
        var defined = Set(emitted).union(callers.map(functionName))
        let hookBodies = hookCallerBodies(besides: defined, fieldGlobals: &fieldGlobals)
        bodies += hookBodies
        defined.formUnion(hookBodies.map(functionName))
        for label in declares.sorted() where !defined.contains(functionName(label)) {
            emit(label)
        }
        for (_, line) in fieldGlobals.sorted(by: { $0.key < $1.key }) {
            emit(line)
        }
        let reflectPrep = prepareReflectionRegistry(emittedBodies: Set(emitted), statics: Set(fieldGlobals.keys))
        for line in reflectPrep.tableLines {
            emit(line)
        }
        if context.clinits.contains(classFile.thisClass) {
            emitGuard()
        }
        emitLambdaArtifacts(lambdas)
        let callSyms = reflectInvokeNeeded ? reflectInvokeSymbols : (nil, nil)
        let accSyms: (invoke: String?, construct: String?) = (callSyms.0, callSyms.1)
        emitRegistration(
            fieldGlobals: fieldGlobals, stringStaticInits: stringStaticInits, lambdas: lambdas, reflect: reflectPrep.info,
            reflectAccessors: accSyms, classModifiers: effectiveClassModifiers())
        // String definitions flush after registration: the register body
        // interns static String initializers while emitting, so flushing
        // earlier leaves those labels undefined.
        emitStringConstants(stringConstants)
        emit("")
        for body in bodies {
            emit(body)
        }
        for lam in lambdas {
            emit(lam.functionIR)
        }
        return (trimUnusedIRDeclarations(lines), diagnostics)
    }

    private var isJDKClass: Bool {
        ["java/", "jdk/", "sun/"].contains { classFile.thisClass.hasPrefix($0) }
    }

    /// Metadata-only module: no methods, just registration material.
    mutating func runMetadataOnly() throws -> String {
        // No bodies are emitted here, so body-guarding sweeps (asserts,
        // synchronized/monitors, records/sealed layout) cannot miscompile
        // anything. JDK hierarchy classes pulled in for assignability still
        // skip them; application classes stay strict.
        if !isJDKClass,
            let message = betaSubsetClassRejection(
                classFile, assertionsAsDisabled: context.assertionsAsDisabled,
                admittedClasses: context.admittedClasses)
        {
            throw UnsupportedDiagnostic(
                context: MethodContext(
                    className: classFile.thisClass, methodName: "", descriptor: ""),
                offset: nil, message: message)
        }
        emit("; Module \(classFile.thisClass) (metadata only)")
        emit("target triple = \"\(context.targetTriple)\"")
        emit("")
        emitRuntimeDeclares()
        var fieldGlobals: [String: String] = [:]
        defineRemainingStatics(fieldGlobals: &fieldGlobals)
        emitMetaGlobals(fieldGlobals: &fieldGlobals)
        var metaStringStaticInits: [(global: String, value: [UInt8])] = []
        // The guard lives in no other module for a metadata-only class, so
        // define it here when one exists; its clinit traps as omitted.
        let metaDefinesGuard = context.clinits.contains(classFile.thisClass)
        defineReflectedStatics(fieldGlobals: &fieldGlobals, stringStaticInits: &metaStringStaticInits)
        // Interfaces and body-less classes still dispatch virtually: with no
        // bodies every direct arm traps, but slot arms resolve overrides and
        // proxy handlers through the receiver vtable. Constructors stay on
        // the loud C fallback (allocation without an init body is useless).
        let metaInvokeBodies = emitReflectInvoke(emittedBodies: [])
        var metaCallers = nativeCallers(fieldGlobals: &fieldGlobals, stringStaticInits: &metaStringStaticInits)
        metaCallers += hookCallerBodies(besides: Set(metaCallers.map(functionName)), fieldGlobals: &fieldGlobals)
        let metaDefined = Set(metaCallers.map(functionName))
        for label in declares.sorted() where !metaDefined.contains(functionName(label)) {
            emit(label)
        }
        for (_, line) in fieldGlobals.sorted(by: { $0.key < $1.key }) {
            emit(line)
        }
        let reflectPrep = prepareReflectionRegistry(emittedBodies: [], statics: Set(fieldGlobals.keys))
        for line in reflectPrep.tableLines {
            emit(line)
        }
        let metaCallSyms = reflectInvokeNeeded ? reflectInvokeSymbols : (nil, nil)
        let metaAccSyms: (invoke: String?, construct: String?) = (metaCallSyms.0, nil)
        if metaDefinesGuard {
            emitGuard()
        }
        emitRegistration(
            fieldGlobals: fieldGlobals, stringStaticInits: metaStringStaticInits, lambdas: [], reflect: reflectPrep.info,
            reflectAccessors: metaAccSyms, classModifiers: effectiveClassModifiers())
        // Same late flush as the full path: static String initializers
        // are interned while the register body emits.
        emitStringConstants(stringConstants)
        for body in metaInvokeBodies + metaCallers {
            emit(body)
        }
        return trimUnusedIRDeclarations(lines)
    }

    mutating func emit(_ s: String) {
        lines.append(s)
    }

    mutating func emitStringConstants(_ constants: [(label: String, value: [UInt8])]) {
        for (label, value) in constants {
            // `spacebound_cover` marks the places that it has seen.
            let kind = label.hasPrefix(".cover") ? "global" : "unnamed_addr constant"
            emit("@\(label) = private \(kind) [\(value.count + 1) x i8] c\"\(llvmEscape(value))\\00\"")
            if label.hasPrefix(literalPrefix) { emit("@\(label).string = internal global ptr null") }
        }
    }

    mutating func emitRuntimeDeclares() {
        emit("declare void @spacebound_push_frame(ptr, ptr, ptr)")
        emit("declare void @spacebound_cover(ptr)")
        emit("declare void @spacebound_pop_frame()")
        emit("declare void @spacebound_set_line(i32)")
        emit("declare void @spacebound_throw_arith(ptr)")
        emit("declare ptr @spacebound_throw_obj(ptr)")
        emit("declare void @spacebound_throw_builtin(ptr, ptr)")
        emit("declare void @spacebound_throw_missing_class(ptr)")
        emit("declare void @spacebound_throw_aioobe(i32, i32)")
        emit("declare ptr @spacebound_new_builtin_exception(ptr)")
        emit("declare void @spacebound_exception_init_msg(ptr, ptr)")
        emit("declare ptr @spacebound_catch_value()")
        emit("declare i32 @spacebound_catch_matches(ptr)")
        emit("declare ptr @spacebound_recorded_message()")
        emit("declare ptr @spacebound_exception_get_message(ptr)")
        emit("declare void @spacebound_exception_set_cause(ptr, ptr)")
        emit("declare ptr @spacebound_exception_get_cause(ptr)")
        emit("declare ptr @spacebound_exception_get_localized_message(ptr)")
        emit("declare ptr @spacebound_virtual_get_message(ptr)")
        emit("declare ptr @spacebound_virtual_get_localized_message(ptr)")
        emit("declare ptr @spacebound_virtual_get_cause(ptr)")
        emit("declare ptr @spacebound_virtual_tostring(ptr)")
        emit("declare void @spacebound_add_suppressed(ptr, ptr)")
        emit("declare ptr @spacebound_get_suppressed(ptr)")
        emit("declare void @spacebound_abstract_error()")
        emit("declare void @spacebound_trap_unimplemented_jdk(ptr)")
        emit("declare void @spacebound_trap_builtin_call(ptr, ptr)")
        emit("@spacebound_slot_run = external global i32")
        emit("declare ptr @spacebound_builtin_to_string(ptr)")
        emit("declare i32 @spacebound_builtin_equals(ptr, ptr)")
        emit("declare i32 @spacebound_builtin_hash_code(ptr)")
        for name in ["int", "short", "byte", "float"] { emit("declare i32 @spacebound_builtin_\(name)_value(ptr)") }
        for name in ["long", "double"] { emit("declare i64 @spacebound_builtin_\(name)_value(ptr)") }
        emit("declare i32 @spacebound_builtin_compare_to(ptr, ptr)")
        emit("declare i32 @spacebound_builtin_is_empty(ptr)")
        emit("declare ptr @spacebound_builtin_get_type_name(ptr)")
        emit("declare ptr @spacebound_builtin_type_name(ptr)")
        emit("declare void @spacebound_builtin_run(ptr)")
        emit("declare i32 @spacebound_builtin_length(ptr)")
        emit("declare i32 @spacebound_builtin_char_at(ptr, i32)")
        emit("declare ptr @spacebound_builtin_sub_sequence(ptr, i32, i32)")
        emit("declare ptr @spacebound_builtin_append(ptr, ptr)")
        emit("declare ptr @spacebound_builtin_append_range(ptr, ptr, i32, i32)")
        emit("declare ptr @spacebound_builtin_append_char(ptr, i32)")
        emit("declare i32 @spacebound_builtin_read(ptr)")
        emit("declare void @spacebound_builtin_write(ptr, i32)")
        emit("declare void @spacebound_builtin_flush(ptr)")
        emit("declare void @spacebound_builtin_close(ptr)")
        emit("declare void @spacebound_builtin_uncaught(ptr, ptr, ptr)")
        for declaration in reflectionSupertypeDeclarations { emit(declaration) }
        emit("declare i32 @spacebound_is_big_endian()")
        emit("declare ptr @spacebound_object_tostring(ptr)")
        emit("declare i32 @spacebound_object_hash(ptr)")
        emit("declare i32 @spacebound_identity_hash_code(ptr)")
        emit("declare i32 @spacebound_virtual_hash(ptr)")
        emit("declare ptr @spacebound_current_thread()")
        emit("declare ptr @spacebound_get_caller_class()")
        emit("declare i32 @spacebound_object_equals(ptr, ptr)")
        emit("declare ptr @spacebound_exception_tostring(ptr)")
        emit("declare ptr @spacebound_new_string(ptr, i32)")
        emit("declare ptr @spacebound_literal(ptr, ptr, i32)")
        emit("declare i32 @spacebound_string_length(ptr)")
        emit("declare i32 @spacebound_string_charat(ptr, i32)")
        emit("declare ptr @spacebound_string_concat(ptr, ptr)")
        emit("declare i32 @spacebound_string_equals(ptr, ptr)")
        emit("declare i32 @spacebound_string_hash(ptr)")
        emit("declare i32 @spacebound_string_isblank(ptr)")
        emit("declare ptr @spacebound_string_valueof_int(i32)")
        emit("declare ptr @spacebound_string_valueof_long(i64)")
        emit("declare ptr @spacebound_string_valueof_float(i32)")
        emit("declare ptr @spacebound_string_valueof_double(i64)")
        emit("declare ptr @spacebound_string_repeat(ptr, i32)")
        emit("declare ptr @spacebound_string_valueof_bool(i32)")
        emit("declare ptr @spacebound_string_valueof_char(i32)")
        emit("declare ptr @spacebound_string_null()")
        emit("declare i32 @spacebound_string_indexof(ptr, i32, i32)")
        emit("declare ptr @spacebound_string_substring(ptr, i32, i32)")
        emit("declare ptr @spacebound_string_from_latin1_bytes(ptr)")
        emit("declare ptr @spacebound_string_from_bytes_and_coder(ptr, i32)")
        emit("declare ptr @spacebound_primitive_class(ptr)")
        emit("declare i64 @spacebound_nano_time()")
        emit("declare i64 @spacebound_current_time_millis()")
        emit("declare void @spacebound_exception_fill_trace(ptr)")
        emit("declare ptr @spacebound_exception_init_cause(ptr, ptr)")
        emit("declare void @spacebound_exception_print_stack(ptr, i32)")
        emit("declare i32 @spacebound_string_starts_with(ptr, ptr, i32)")
        emit("declare i32 @spacebound_string_ends_with(ptr, ptr)")
        emit("declare i32 @spacebound_string_contains(ptr, ptr)")
        emit("declare i32 @spacebound_string_compare(ptr, ptr)")
        emit("declare i32 @spacebound_string_equals_ignore_case(ptr, ptr)")
        emit("declare i32 @spacebound_string_compare_ignore_case(ptr, ptr)")
        emit("declare ptr @spacebound_string_trim(ptr)")
        emit("declare ptr @spacebound_string_strip(ptr)")
        emit("declare ptr @spacebound_string_lower(ptr)")
        emit("declare ptr @spacebound_string_upper(ptr)")
        emit("declare i32 @spacebound_string_indexof_str(ptr, ptr, i32)")
        emit("declare i32 @spacebound_string_last_indexof_str(ptr, ptr)")
        emit("declare ptr @spacebound_string_replace_char(ptr, i32, i32)")
        emit("declare ptr @spacebound_string_replace_seq(ptr, ptr, ptr)")
        emit("declare void @spacebound_sb_insert_string(ptr, i32, ptr)")
        emit("declare void @spacebound_sb_delete_char(ptr, i32)")
        emit("declare void @spacebound_sb_reverse(ptr)")
        emit("declare i32 @spacebound_math_abs_i(i32)")
        emit("declare i64 @spacebound_math_abs_l(i64)")
        emit("declare i32 @spacebound_math_abs_f(i32)")
        emit("declare i64 @spacebound_math_abs_d(i64)")
        emit("declare i32 @spacebound_math_min_i(i32, i32)")
        emit("declare i32 @spacebound_math_max_i(i32, i32)")
        emit("declare i64 @spacebound_math_min_l(i64, i64)")
        emit("declare i64 @spacebound_math_max_l(i64, i64)")
        emit("declare i64 @spacebound_math_min_d(i64, i64)")
        emit("declare i64 @spacebound_math_max_d(i64, i64)")
        emit("declare i64 @spacebound_math_sqrt(i64)")
        emit("declare i64 @spacebound_math_round_d(i64)")
        emit("declare i64 @spacebound_math_pow(i64, i64)")
        emit("declare i32 @spacebound_integer_parse(ptr)")
        emit("declare i64 @spacebound_long_parse(ptr)")
        emit("declare ptr @spacebound_integer_tostring(i32)")
        emit("declare ptr @spacebound_integer_tohex(i32)")
        emit("declare i32 @spacebound_boolean_parse(ptr)")
        emit("declare i32 @spacebound_float_to_int_bits(i32)")
        emit("declare i64 @spacebound_double_to_long_bits(i64)")
        emit("declare i32 @spacebound_float_is_nan(i32)")
        emit("declare i32 @spacebound_double_is_nan(i64)")
        emit("declare i32 @spacebound_double_is_infinite(i64)")
        emit("declare i32 @spacebound_objects_hash(ptr)")
        emit("declare ptr @spacebound_objects_tostring(ptr, ptr, i32)")
        emit("declare ptr @spacebound_object_require_nonnull_msg(ptr, ptr)")
        emit("declare ptr @spacebound_thread_name(ptr)")
        emit("declare i32 @spacebound_thread_is_alive(ptr)")
        emit("declare ptr @spacebound_optional_of(ptr, i32)")
        emit("declare i32 @spacebound_optional_is_present(ptr)")
        emit("declare i32 @spacebound_optional_is_empty(ptr)")
        emit("declare ptr @spacebound_optional_get(ptr)")
        emit("declare ptr @spacebound_string_split(ptr, ptr, i32)")
        emit("declare ptr @spacebound_string_get_bytes(ptr)")
        emit("declare i32 @spacebound_string_content_equals(ptr, ptr)")
        emit("declare i32 @spacebound_string_region_matches(ptr, i32, ptr, i32, i32)")
        emit("declare ptr @spacebound_string_strip_leading(ptr)")
        emit("declare ptr @spacebound_string_strip_trailing(ptr)")
        emit("declare i32 @spacebound_string_code_point_at(ptr, i32)")
        emit("declare ptr @spacebound_string_join_seq(ptr, ptr)")
        emit("declare ptr @spacebound_sb_substring(ptr, i32, i32)")
        emit("declare i32 @spacebound_sb_indexof(ptr, ptr)")
        emit("declare void @spacebound_sb_delete(ptr, i32, i32)")
        emit("declare void @spacebound_sb_replace(ptr, i32, i32, ptr)")
        emit("declare void @spacebound_sb_insert_int(ptr, i32, i32)")
        emit("declare i32 @spacebound_sb_capacity(ptr)")
        emit("declare i64 @spacebound_math_unary(i64, i32)")
        emit("declare i64 @spacebound_math_binary(i64, i64, i32)")
        emit("declare i32 @spacebound_math_round_f(i32)")
        emit("declare ptr @spacebound_arrays_tostring(ptr)")
        emit("declare i32 @spacebound_arrays_equals(ptr, ptr)")
        emit("declare ptr @spacebound_arrays_copyof(ptr, i32)")
        emit("declare void @spacebound_arrays_fill_int(ptr, i32)")
        emit("declare void @spacebound_arrays_sort_int(ptr)")
        emit("declare i32 @spacebound_arrays_binary_search_int(ptr, i32)")
        emit("declare ptr @spacebound_integer_valueof_str(ptr)")
        emit("declare ptr @spacebound_long_tostring(i64)")
        emit("declare double @spacebound_double_parse(ptr)")
        emit("declare float @spacebound_float_parse(ptr)")
        emit("declare i32 @spacebound_integer_bitcount(i32)")
        emit("declare i32 @spacebound_character_is_digit(i32)")
        emit("declare i32 @spacebound_character_is_letter(i32)")
        emit("declare i32 @spacebound_character_is_whitespace(i32)")
        emit("declare i32 @spacebound_character_upper(i32)")
        emit("declare i32 @spacebound_character_lower(i32)")
        emit("declare ptr @spacebound_boolean_tostring(i32)")
        emit("declare void @spacebound_system_gc()")
        emit("declare void @spacebound_thread_sleep(i64)")
        emit("declare ptr @spacebound_string_valueof_chars(ptr)")
        emit("declare i32 @spacebound_integer_parse_radix(ptr, i32)")
        emit("declare i64 @spacebound_long_parse_radix(ptr, i32)")
        emit("declare ptr @spacebound_integer_to_radix(i32, i32)")
        emit("declare i32 @spacebound_integer_highest_one(i32)")
        emit("declare i32 @spacebound_integer_nlz(i32)")
        emit("declare i32 @spacebound_integer_signum(i32)")
        emit("declare i32 @spacebound_integer_compare(i32, i32)")
        emit("declare ptr @spacebound_double_tostring(i64)")
        emit("declare ptr @spacebound_float_tostring(i32)")
        emit("declare i32 @spacebound_double_is_finite(i64)")
        emit("declare i32 @spacebound_boolean_logic(i32, i32, i32)")
        emit("declare i32 @spacebound_objects_isnull(ptr)")
        emit("declare i32 @spacebound_objects_nonnull(ptr)")
        emit("declare i32 @spacebound_objects_check_index(i32, i32)")
        emit("declare i32 @spacebound_sb_last_indexof(ptr, ptr)")
        emit("declare i32 @spacebound_sb_indexof_from(ptr, ptr, i32)")
        emit("declare i32 @spacebound_sb_compare(ptr, ptr)")
        emit("declare void @spacebound_arrays_sort_long(ptr)")
        emit("declare i32 @spacebound_arrays_equals_double(ptr, ptr)")
        emit("declare ptr @spacebound_arrays_copy_range_int(ptr, i32, i32)")
        emit("declare ptr @spacebound_optional_or_else_throw(ptr)")
        emit("declare i32 @spacebound_character_is_upper(i32)")
        emit("declare i32 @spacebound_character_is_lower(i32)")
        emit("declare i32 @spacebound_character_digit(i32, i32)")
        emit("declare i32 @spacebound_character_numeric(i32)")
        emit("declare i32 @spacebound_math_signum_f(i32)")
        emit("declare i64 @spacebound_math_copysign(i64, i64)")
        emit("declare i64 @spacebound_math_scalb(i64, i32)")
        emit("declare i32 @spacebound_string_last_indexof_char(ptr, i32, i32)")
        emit("declare i32 @spacebound_string_region_matches_fold(ptr, i32, i32, ptr, i32, i32)")
        emit("declare ptr @spacebound_string_valueof_chars_range(ptr, i32, i32)")
        emit("declare ptr @spacebound_string_indent(ptr, i32)")
        emit("declare i32 @spacebound_math_floor_div_i(i32, i32)")
        emit("declare i32 @spacebound_math_floor_mod_i(i32, i32)")
        emit("declare i64 @spacebound_math_floor_div_l(i64, i64)")
        emit("declare i64 @spacebound_math_floor_mod_l(i64, i64)")
        emit("declare i32 @spacebound_math_mul_exact_i(i32, i32)")
        emit("declare ptr @spacebound_long_to_hex(i64)")
        emit("declare ptr @spacebound_boolean_valueof_str(ptr)")
        emit("declare ptr @spacebound_character_tostring(i32)")
        emit("declare i32 @spacebound_arrays_hash_int(ptr)")
        emit("declare i32 @spacebound_objects_hash_array(ptr)")
        emit("declare i32 @spacebound_double_compare(i64, i64)")
        emit("declare i32 @spacebound_integer_parse_unsigned(ptr)")
        emit("declare ptr @spacebound_string_intern(ptr)")
        emit("declare i32 @spacebound_string_code_point_before(ptr, i32)")
        emit("declare i32 @spacebound_string_code_point_count(ptr, i32, i32)")
        emit("declare i32 @spacebound_string_offset_by_cp(ptr, i32, i32)")
        emit("declare void @spacebound_sb_insert_char(ptr, i32, i32)")
        emit("declare void @spacebound_sb_append_code_point(ptr, i32)")
        emit("declare i32 @spacebound_math_add_exact_i(i32, i32)")
        emit("declare i64 @spacebound_math_add_exact_l(i64, i64)")
        emit("declare i32 @spacebound_math_sub_exact_i(i32, i32)")
        emit("declare i64 @spacebound_math_sub_exact_l(i64, i64)")
        emit("declare i64 @spacebound_math_mul_exact_l(i64, i64)")
        emit("declare i32 @spacebound_math_to_int_exact(i64)")
        emit("declare i32 @spacebound_math_abs_exact_i(i32)")
        emit("declare i64 @spacebound_math_abs_exact_l(i64)")
        emit("declare i32 @spacebound_math_inc_exact_i(i32)")
        emit("declare i64 @spacebound_math_inc_exact_l(i64)")
        emit("declare i32 @spacebound_math_dec_exact_i(i32)")
        emit("declare i64 @spacebound_math_dec_exact_l(i64)")
        emit("declare i32 @spacebound_math_neg_exact_i(i32)")
        emit("declare i64 @spacebound_math_neg_exact_l(i64)")
        emit("declare i32 @spacebound_math_ceil_div_i(i32, i32)")
        emit("declare i32 @spacebound_math_ceil_mod_i(i32, i32)")
        emit("declare i32 @spacebound_math_clamp_lii(i64, i32, i32)")
        emit("declare i32 @spacebound_math_copysign_f(i32, i32)")
        emit("declare i64 @spacebound_math_rint(i64)")
        emit("declare i64 @spacebound_math_ulp(i64)")
        emit("declare i32 @spacebound_math_get_exponent(i64)")
        emit("declare i64 @spacebound_math_next_up(i64)")
        emit("declare i64 @spacebound_math_next_down(i64)")
        emit("declare i64 @spacebound_math_next_after(i64, i64)")
        emit("declare i64 @spacebound_math_fma(i64, i64, i64)")
        emit("declare i64 @spacebound_math_ieee_rem(i64, i64)")
        emit("declare ptr @spacebound_integer_to_unsigned(i32, i32)")
        emit("declare ptr @spacebound_long_to_unsigned(i64, i32)")
        emit("declare i32 @spacebound_integer_compare_unsigned(i32, i32)")
        emit("declare i64 @spacebound_integer_to_unsigned_long(i32)")
        emit("declare i32 @spacebound_integer_div_unsigned(i32, i32)")
        emit("declare i32 @spacebound_integer_rem_unsigned(i32, i32)")
        emit("declare i32 @spacebound_integer_reverse(i32)")
        emit("declare i32 @spacebound_integer_reverse_bytes(i32)")
        emit("declare i32 @spacebound_integer_rotate_left(i32, i32)")
        emit("declare i32 @spacebound_integer_rotate_right(i32, i32)")
        emit("declare i32 @spacebound_long_compare_unsigned(i64, i64)")
        emit("declare i32 @spacebound_long_bitcount(i64)")
        emit("declare i64 @spacebound_long_reverse(i64)")
        emit("declare i32 @spacebound_integer_decode(ptr)")
        emit("declare i32 @spacebound_integer_parse_unsigned_radix(ptr, i32)")
        emit("declare i64 @spacebound_long_parse_unsigned(ptr)")
        emit("declare i32 @spacebound_float_is_infinite(i32)")
        emit("declare i32 @spacebound_float_is_finite(i32)")
        emit("declare i32 @spacebound_boolean_compare(i32, i32)")
        emit("declare ptr @spacebound_character_tostring_cp(i32)")
        emit("declare i32 @spacebound_character_char_count(i32)")
        emit("declare i32 @spacebound_character_is_bmp(i32)")
        emit("declare i32 @spacebound_character_is_supp(i32)")
        emit("declare i32 @spacebound_character_is_surrogate(i32)")
        emit("declare i32 @spacebound_character_is_letter_or_digit(i32)")
        emit("declare i32 @spacebound_character_compare(i32, i32)")
        emit("declare ptr @spacebound_character_to_chars(i32)")
        emit("declare i32 @spacebound_arrays_hash(ptr)")
        emit("declare void @spacebound_arrays_sort_byte(ptr)")
        emit("declare i32 @spacebound_arrays_binary_search_long(ptr, i64)")
        emit("declare ptr @spacebound_objects_require_else(ptr, ptr)")
        emit("declare i32 @spacebound_objects_check_from_to(i32, i32, i32)")
        emit("declare i32 @spacebound_objects_check_from_size(i32, i32, i32)")
        emit("declare ptr @spacebound_system_getenv(ptr)")
        emit("declare i32 @spacebound_character_get_type(i32)")
        emit("declare i32 @spacebound_character_is_defined(i32)")
        emit("declare i32 @spacebound_character_for_digit(i32, i32)")
        emit("declare i32 @spacebound_character_is_id_start(i32)")
        emit("declare i32 @spacebound_character_is_id_part(i32)")
        emit("declare i32 @spacebound_character_is_space_char(i32)")
        emit("declare i32 @spacebound_character_is_title(i32)")
        emit("declare i32 @spacebound_character_to_title(i32)")
        emit("declare ptr @spacebound_runtime_get()")
        emit("declare ptr @spacebound_optional_map(ptr, ptr, i32)")
        emit("declare ptr @spacebound_optional_filter(ptr, ptr, i32)")
        emit("declare void @spacebound_optional_if_present(ptr, ptr, i32)")
        emit("declare ptr @spacebound_string_transform(ptr, ptr, i32)")
        emit("declare ptr @spacebound_string_strip_indent(ptr)")
        emit("declare ptr @spacebound_string_translate_escapes(ptr)")
        emit("declare ptr @spacebound_string_get_bytes_charset(ptr, ptr)")
        emit("declare ptr @spacebound_string_get_bytes_cs(ptr, ptr)")
        emit("declare i32 @spacebound_runtime_available_processors(ptr)")
        emit("declare i32 @spacebound_string_matches(ptr, ptr)")
        emit("declare ptr @spacebound_pattern_compile(ptr)")
        emit("declare ptr @spacebound_pattern_matcher(ptr, ptr)")
        emit("declare i32 @spacebound_matcher_find(ptr)")
        emit("declare i32 @spacebound_matcher_matches(ptr)")
        emit("declare i32 @spacebound_matcher_start(ptr)")
        emit("declare i32 @spacebound_matcher_end(ptr)")
        emit("declare ptr @spacebound_matcher_group(ptr)")
        emit("declare i32 @spacebound_pattern_matches(ptr, ptr)")
        emit("declare ptr @spacebound_string_replace_all(ptr, ptr, ptr)")
        emit("declare ptr @spacebound_string_replace_first(ptr, ptr, ptr)")
        emit("declare i32 @spacebound_arrays_compare_int(ptr, ptr)")
        emit("declare i32 @spacebound_arrays_mismatch_int(ptr, ptr)")
        emit("declare i32 @spacebound_arrays_compare(ptr, ptr)")
        emit("declare i32 @spacebound_arrays_mismatch(ptr, ptr)")
        emit("declare void @spacebound_arrays_fill_range_int(ptr, i32, i32, i32)")
        emit("declare i32 @spacebound_arrays_deep_equals(ptr, ptr)")
        emit("declare i32 @spacebound_arrays_deep_hash(ptr)")
        emit("declare ptr @spacebound_arrays_deep_tostring(ptr)")
        emit("declare ptr @spacebound_concat(ptr, ptr, i32, ptr, i32)")
        emit("declare ptr @spacebound_sb_new()")
        emit("declare void @spacebound_sb_init_capacity(ptr, i32)")
        emit("declare void @spacebound_sb_init_string(ptr, ptr)")
        emit("declare void @spacebound_sb_append_chars(ptr, ptr)")
        emit("declare void @spacebound_sb_append_chars_range(ptr, ptr, i32, i32)")
        emit("declare void @spacebound_sb_append_subsequence(ptr, ptr, i32, i32)")
        emit("declare void @spacebound_sb_append_string(ptr, ptr)")
        emit("declare void @spacebound_sb_append_int(ptr, i32)")
        emit("declare void @spacebound_sb_append_long(ptr, i64)")
        emit("declare void @spacebound_sb_append_bool(ptr, i32)")
        emit("declare void @spacebound_sb_append_char(ptr, i32)")
        emit("declare void @spacebound_sb_append_object(ptr, ptr)")
        emit("declare ptr @spacebound_sb_tostring(ptr)")
        emit("declare i32 @spacebound_sb_length(ptr)")
        emit("declare void @spacebound_sb_set_length(ptr, i32)")
        emit("declare i32 @spacebound_sb_charat(ptr, i32)")
        emit("declare void @spacebound_sb_set_charat(ptr, i32, i32)")
        emit("declare void @spacebound_sb_repeat(ptr, i32, i32)")
        emit("declare i32 @spacebound_cs_length(ptr)")
        emit("declare i32 @spacebound_cs_charat(ptr, i32)")
        emit("declare ptr @spacebound_cs_subsequence(ptr, i32, i32)")
        emit("declare ptr @spacebound_cs_tostring(ptr)")
        emit("declare void @spacebound_reject_utf16()")
        emit("declare ptr @spacebound_string_join(ptr, ptr, ptr, ptr, i32)")
        emit("declare ptr @spacebound_array_clone(ptr)")
        emit("declare void @spacebound_index_exception_init(ptr, i64)")
        emit("declare void @spacebound_sb_append_charsequence(ptr, ptr)")
        emit("declare void @spacebound_sb_append_appendable_char(ptr, i32)")
        emit("declare ptr @spacebound_line_separator()")
        emit("declare ptr @spacebound_system_get_property(ptr, ptr)")
        emit("declare ptr @spacebound_system_get_property0(ptr)")
        emit("declare ptr @spacebound_system_set_property(ptr, ptr)")
        emit("declare ptr @spacebound_stackwalker_new()")
        emit("declare ptr @spacebound_optional_empty_ref()")
        emit("declare ptr @spacebound_stackwalker_walk_empty(ptr, ptr)")
        emit("declare ptr @spacebound_optional_or_else(ptr, ptr)")
        emit("declare ptr @spacebound_string_format0(ptr, ptr)")
        emit("declare ptr @spacebound_new_array(i32, i32)")
        emit("declare ptr @spacebound_new_primitive_array(i32, i32)")
        emit("declare ptr @spacebound_string_to_chars(ptr)")
        emit("declare void @spacebound_digits_put_latin1(ptr, i32, i32)")
        emit("declare ptr @spacebound_default_tostring(ptr)")
        emit("declare ptr @spacebound_new_objarray(ptr, i32)")
        emit("declare i32 @spacebound_instanceof(ptr, ptr)")
        emit("declare i32 @spacebound_class_is_instance(ptr, ptr)")
        emit("declare i32 @spacebound_is_array_class(ptr)")
        emit("declare i32 @spacebound_class_is_assignable_from(ptr, ptr)")
        emit("declare i32 @spacebound_class_is_interface(ptr)")
        emit("declare i32 @spacebound_class_is_annotation(ptr)")
        emit("declare i32 @spacebound_class_is_primitive(ptr)")
        emit("declare i32 @spacebound_class_get_modifiers(ptr)")
        emit("declare ptr @spacebound_class_superclass(ptr)")
        emit("declare ptr @spacebound_class_array_type(ptr)")
        emit("declare ptr @spacebound_class_get_package_name(ptr)")
        emit("declare ptr @spacebound_class_get_type_name(ptr)")
        emit("declare ptr @spacebound_class_get_canonical_name(ptr)")
        emit("declare ptr @spacebound_class_get_interfaces(ptr)")
        emit("declare ptr @spacebound_class_get_type_parameters(ptr)")
        emit("declare ptr @spacebound_class_cast(ptr, ptr)")
        emit("declare void @spacebound_register_direct_interfaces(ptr, ptr, i32)")
        emit("declare void @spacebound_register_self_comparable(ptr)")
        emit("declare void @spacebound_register_class_signature(ptr, ptr)")
        emit("declare void @spacebound_register_nesting(ptr, ptr, i32, ptr, ptr)")
        emit("declare void @spacebound_register_member_classes(ptr, ptr)")
        emit("declare void @spacebound_register_permitted_classes(ptr, ptr)")
        emit("declare void @spacebound_register_nest_members(ptr, ptr)")
        emit("declare ptr @spacebound_comparable_class_for(ptr)")
        emit("declare void @spacebound_check_cast(ptr, ptr)")
        emit("declare void @spacebound_check_astore(ptr, ptr)")
        emit("declare ptr @spacebound_object_getclass(ptr)")
        emit("declare ptr @spacebound_array_class(ptr)")
        emit("declare ptr @spacebound_class_component(ptr)")
        emit("declare ptr @spacebound_class_simple_name(ptr)")
        emit("declare ptr @spacebound_wrapper_type_class(ptr)")
        emit("declare ptr @spacebound_class_for_name(ptr)")
        emit("declare ptr @spacebound_class_for_name_initialized(ptr)")
        emit("declare ptr @spacebound_class_to_string(ptr)")
        emit("declare ptr @spacebound_class_as_subclass(ptr, ptr)")
        emit("declare ptr @spacebound_class_get_name(ptr)")
        emit("declare void @spacebound_reflect_register(ptr, ptr, i32, ptr, i32, ptr, i32, ptr, ptr, i32, ptr, ptr, i32)")
        emit("declare void @spacebound_register_serial_form(ptr, ptr, i32, i32)")
        emit("declare void @spacebound_register_lambda_form(ptr, ptr, ptr)")
        if context.writesLambdas, classFile.thisClass != lambdaWriter.className { emit("declare ptr @\(describeLambda)(ptr)") }
        emit("declare ptr @spacebound_class_get_annotation(ptr, ptr)")
        emit("declare ptr @spacebound_class_get_annotations(ptr)")
        emit("declare ptr @spacebound_class_get_declared_annotation(ptr, ptr)")
        emit("declare ptr @spacebound_class_get_declared_annotations(ptr)")
        emit("declare i32 @spacebound_class_is_annotation_present(ptr, ptr)")
        emit("declare ptr @spacebound_method_get_annotation(ptr, ptr)")
        emit("declare ptr @spacebound_method_get_annotations(ptr)")
        emit("declare i32 @spacebound_method_is_annotation_present(ptr, ptr)")
        emit("declare ptr @spacebound_ctor_get_annotation(ptr, ptr)")
        emit("declare ptr @spacebound_ctor_get_annotations(ptr)")
        emit("declare i32 @spacebound_ctor_is_annotation_present(ptr, ptr)")
        emit("declare ptr @spacebound_field_get_annotation(ptr, ptr)")
        emit("declare ptr @spacebound_field_get_annotations(ptr)")
        emit("declare i32 @spacebound_field_is_annotation_present(ptr, ptr)")
        emit("declare void @spacebound_reflect_wrap_target()")
        emit("declare ptr @spacebound_class_get_declared_methods(ptr)")
        emit("declare ptr @spacebound_class_get_declared_method(ptr, ptr, ptr, i32)")
        emit("declare ptr @spacebound_class_get_declared_constructors(ptr)")
        emit("declare ptr @spacebound_class_get_declared_constructor(ptr, ptr, i32)")
        emit("declare ptr @spacebound_class_get_method(ptr, ptr, ptr, i32)")
        emit("declare i32 @spacebound_array_length_or_zero(ptr)")
        emit("declare ptr @spacebound_class_get_methods(ptr)")
        emit("declare ptr @spacebound_class_get_constructor(ptr, ptr, i32)")
        emit("declare ptr @spacebound_class_get_constructors(ptr)")
        emit("declare i32 @spacebound_method_get_modifiers(ptr)")
        emit("declare i32 @spacebound_method_is_varargs(ptr)")
        emit("declare ptr @spacebound_method_get_return_type(ptr)")
        emit("declare ptr @spacebound_method_get_parameter_types(ptr)")
        emit("declare ptr @spacebound_method_get_exception_types(ptr)")
        emit("declare i32 @spacebound_method_get_parameter_count(ptr)")
        emit("declare i32 @spacebound_method_is_bridge(ptr)")
        emit("declare i32 @spacebound_method_is_synthetic(ptr)")
        emit("declare i32 @spacebound_method_is_default(ptr)")
        emit("declare i32 @spacebound_method_equals(ptr, ptr)")
        emit("declare i32 @spacebound_method_hash(ptr)")
        emit("declare ptr @spacebound_method_to_string(ptr)")
        emit("declare ptr @spacebound_ctor_get_name(ptr)")
        emit("declare ptr @spacebound_ctor_get_declaring_class(ptr)")
        emit("declare i32 @spacebound_ctor_get_modifiers(ptr)")
        emit("declare ptr @spacebound_ctor_get_parameter_types(ptr)")
        emit("declare i32 @spacebound_ctor_get_parameter_count(ptr)")
        emit("declare ptr @spacebound_ctor_get_exception_types(ptr)")
        emit("declare i32 @spacebound_ctor_is_varargs(ptr)")
        emit("declare i32 @spacebound_ctor_is_synthetic(ptr)")
        emit("declare ptr @spacebound_class_get_declared_fields(ptr)")
        emit("declare ptr @spacebound_reflect_method_invoke(ptr, ptr, ptr)")
        emit("declare ptr @spacebound_reflect_ctor_newInstance(ptr, ptr)")
        emit("declare ptr @spacebound_class_new_instance(ptr)")
        emit("declare i32 @spacebound_reflect_args_len(ptr)")
        emit("declare ptr @spacebound_reflect_args_elem(ptr, i32)")
        emit("declare ptr @spacebound_method_get_name(ptr)")
        emit("declare ptr @spacebound_method_get_declaring_class(ptr)")
        emit("declare i32 @spacebound_object_is_dynamic_proxy(ptr)")
        emit("declare ptr @spacebound_proxy_new_instance(ptr, ptr, ptr)")
        emit("declare ptr @spacebound_class_get_class_loader(ptr)")
        emit("declare ptr @spacebound_proxy_invoke(ptr, ptr, ptr, ptr, ptr)")
        emit("declare ptr @spacebound_proxy_result(ptr, ptr)")
        emit("declare i64 @spacebound_proxy_primitive(ptr, i32)")
        emit("declare void @spacebound_register_proxy_calls(ptr, ptr, i32)")
        emit("@spacebound_slot_invocation_handler_invoke = external global i32")
        emit("declare ptr @spacebound_array_new_instance(ptr, i32)")
        emit("declare i32 @spacebound_reflect_array_length(ptr)")
        emit("declare ptr @spacebound_reflect_array_get(ptr, i32)")
        emit("declare void @spacebound_reflect_array_set(ptr, i32, ptr)")
        emit("declare ptr @spacebound_reflect_array_new(ptr, i32)")
        emit("declare ptr @spacebound_reflect_array_new_dims(ptr, ptr)")
        emit("declare ptr @spacebound_string_case_locale(ptr, ptr, i32)")
        emit("declare void @spacebound_thread_yield()")
        emit("declare void @spacebound_park(i64)")
        emit("declare void @spacebound_park_nanos(i64)")
        emit("declare void @spacebound_unsafe_park(i32, i64)")
        emit("declare void @spacebound_park_until(i64)")
        emit("declare void @spacebound_unpark(ptr)")
        emit("declare ptr @spacebound_class_descriptor(ptr)")
        emit("declare i32 @spacebound_thread_probe()")
        emit("declare void @spacebound_thread_probe_init()")
        emit("declare i32 @spacebound_thread_probe_advance(i32)")
        emit("declare ptr @spacebound_multianewarray(ptr, i32, ptr)")
        emit("declare i32 @spacebound_type_switch(ptr, i32, ptr, ptr)")
        emit("declare ptr @spacebound_integer_valueof(i32)")
        emit("declare i32 @spacebound_integer_intvalue(ptr)")
        emit("declare i32 @spacebound_integer_equals(ptr, ptr)")
        emit("declare ptr @spacebound_long_valueof(i64)")
        emit("declare i64 @spacebound_long_longvalue(ptr)")
        emit("declare ptr @spacebound_byte_valueof(i32)")
        emit("declare i32 @spacebound_byte_bytevalue(ptr)")
        emit("declare ptr @spacebound_short_valueof(i32)")
        emit("declare i32 @spacebound_short_shortvalue(ptr)")
        emit("declare ptr @spacebound_character_valueof(i32)")
        emit("declare i32 @spacebound_character_charvalue(ptr)")
        emit("declare ptr @spacebound_float_valueof(i32)")
        emit("declare i32 @spacebound_float_floatvalue(ptr)")
        emit("declare ptr @spacebound_double_valueof(i64)")
        emit("declare i64 @spacebound_double_doublevalue(ptr)")
        emit("declare i32 @spacebound_wrapper_getstatic_int(ptr, ptr)")
        emit("declare i64 @spacebound_wrapper_getstatic_long(ptr, ptr)")
        emit("declare ptr @spacebound_collections_empty(ptr)")
        emit("declare ptr @spacebound_level_constant(ptr)")
        emit("declare i32 @spacebound_level_intvalue(ptr)")
        emit("declare ptr @spacebound_level_get_name(ptr)")
        emit("declare ptr @spacebound_log_get_log(ptr)")
        emit("declare ptr @spacebound_locale_constant(ptr)")
        emit("declare ptr @spacebound_locale_get_default()")
        emit("declare i32 @spacebound_locale_static_char(ptr)")
        emit("declare ptr @spacebound_locale_get_language(ptr)")
        emit("declare ptr @spacebound_locale_get_country(ptr)")
        emit("declare ptr @spacebound_locale_get_variant(ptr)")
        emit("declare ptr @spacebound_locale_to_string(ptr)")
        emit("declare ptr @spacebound_object_require_nonnull(ptr)")
        emit("declare void @spacebound_enum_init(ptr, ptr, i32)")
        emit("declare i32 @spacebound_enum_ordinal(ptr)")
        emit("declare ptr @spacebound_enum_name(ptr)")
        emit("declare void @spacebound_enum_bind_constant(ptr, ptr, i32, ptr)")
        emit("declare void @spacebound_enum_bind_init(ptr, ptr)")
        emit("declare void @spacebound_register_instance_size(ptr, i64)")
        emit("declare ptr @spacebound_enum_constant_str(ptr, ptr)")
        emit("declare ptr @spacebound_enum_value_of(ptr, ptr)")
        emit("declare ptr @spacebound_boolean_constant(ptr)")
        emit("declare ptr @spacebound_boolean_valueof(i32)")
        emit("declare i32 @spacebound_boolean_boolean_value(ptr)")
        emit("declare i32 @spacebound_reflect_to_boolean(ptr)")
        emit("declare i32 @spacebound_reflect_to_byte(ptr)")
        emit("declare i32 @spacebound_reflect_to_char(ptr)")
        emit("declare i32 @spacebound_reflect_to_short(ptr)")
        emit("declare i32 @spacebound_reflect_to_int(ptr)")
        emit("declare i64 @spacebound_reflect_to_long(ptr)")
        emit("declare i32 @spacebound_reflect_to_float_bits(ptr)")
        emit("declare i64 @spacebound_reflect_to_double_bits(ptr)")
        emit("declare ptr @spacebound_reflect_check_ref(ptr, ptr)")
        emit("declare ptr @spacebound_class_get_declared_field(ptr, ptr)")
        emit("declare ptr @spacebound_class_get_field(ptr, ptr)")
        emit("declare ptr @spacebound_class_get_fields(ptr)")
        emit("declare i32 @spacebound_accessible_set_accessible(ptr, i32, ptr, i32)")
        emit("declare i32 @spacebound_accessible_can_access(ptr, ptr)")
        emit("declare i32 @spacebound_accessible_is_accessible(ptr)")
        emit("declare ptr @spacebound_reflect_field_get(ptr, ptr)")
        emit("declare void @spacebound_reflect_field_set(ptr, ptr, ptr)")
        emit("declare i32 @spacebound_reflect_field_get_boolean(ptr, ptr)")
        emit("declare i32 @spacebound_reflect_field_get_byte(ptr, ptr)")
        emit("declare i32 @spacebound_reflect_field_get_char(ptr, ptr)")
        emit("declare i32 @spacebound_reflect_field_get_short(ptr, ptr)")
        emit("declare i32 @spacebound_reflect_field_get_int(ptr, ptr)")
        emit("declare i64 @spacebound_reflect_field_get_long(ptr, ptr)")
        emit("declare i32 @spacebound_reflect_field_get_float_bits(ptr, ptr)")
        emit("declare i64 @spacebound_reflect_field_get_double_bits(ptr, ptr)")
        emit("declare void @spacebound_reflect_field_set_boolean(ptr, ptr, i32)")
        emit("declare void @spacebound_reflect_field_set_byte(ptr, ptr, i32)")
        emit("declare void @spacebound_reflect_field_set_char(ptr, ptr, i32)")
        emit("declare void @spacebound_reflect_field_set_short(ptr, ptr, i32)")
        emit("declare void @spacebound_reflect_field_set_int(ptr, ptr, i32)")
        emit("declare void @spacebound_reflect_field_set_long(ptr, ptr, i64)")
        emit("declare void @spacebound_reflect_field_set_float_bits(ptr, ptr, i32)")
        emit("declare void @spacebound_reflect_field_set_double_bits(ptr, ptr, i64)")
        emit("declare ptr @spacebound_field_get_name(ptr)")
        emit("declare ptr @spacebound_field_get_type(ptr)")
        emit("declare i32 @spacebound_field_get_modifiers(ptr)")
        emit("declare ptr @spacebound_field_get_declaring_class(ptr)")
        emit("declare i32 @spacebound_field_is_synthetic(ptr)")
        emit("declare i32 @spacebound_field_is_enum_constant(ptr)")
        emit("declare i32 @spacebound_record_equals(ptr, ptr, ptr, ptr, ptr, i32)")
        emit("declare void @spacebound_thread_join(ptr)")
        emit("declare i32 @spacebound_thread_interrupted()")
        emit("declare void @spacebound_monitor_wait(ptr, i64, i32)")
        emit("declare void @spacebound_monitor_notify(ptr, i32)")
        emit("declare void @spacebound_monitor_enter(ptr)")
        emit("declare void @spacebound_monitor_exit(ptr)")
        emit("declare void @spacebound_atomic_int_init(ptr, i32)")
        emit("declare i32 @spacebound_atomic_int_get(ptr)")
        emit("declare i32 @spacebound_atomic_int_inc(ptr)")
        emit("declare i32 @spacebound_atomic_int_cas(ptr, i32, i32)")
        emit("declare void @spacebound_atomic_long_init(ptr, i64)")
        emit("declare i64 @spacebound_atomic_long_get(ptr)")
        emit("declare i64 @spacebound_atomic_long_add(ptr, i64)")
        emit("declare i32 @spacebound_atomic_long_cas(ptr, i64, i64)")
        emit("declare void @spacebound_atomic_ref_init(ptr, ptr)")
        emit("declare ptr @spacebound_atomic_ref_get(ptr)")
        emit("declare i32 @spacebound_atomic_ref_cas(ptr, ptr, ptr)")
        emit("declare void @spacebound_server_socket_init(ptr, i32)")
        emit("declare void @spacebound_server_socket_timeout(ptr, i32)")
        emit("declare i32 @spacebound_server_socket_local_port(ptr)")
        emit("declare ptr @spacebound_server_socket_accept(ptr)")
        emit("declare void @spacebound_socket_connect(ptr, ptr, i32)")
        emit("declare void @spacebound_socket_init_host(ptr, ptr, i32)")
        emit("declare i32 @spacebound_socket_is_connected(ptr)")
        emit("declare i32 @spacebound_socket_remote_port(ptr)")
        emit("declare void @spacebound_socket_close(ptr)")
        emit("declare ptr @spacebound_socket_output_stream(ptr)")
        emit("declare ptr @spacebound_socket_input_stream(ptr)")
        emit("declare void @spacebound_inet_socket_address_init(ptr, ptr, i32)")
        emit("declare ptr @spacebound_atomic_int_new()")
        emit("declare ptr @spacebound_atomic_boolean_new()")
        emit("declare ptr @spacebound_atomic_long_new()")
        emit("declare ptr @spacebound_atomic_ref_new()")
        emit("declare ptr @spacebound_locale_new()")
        emit("declare ptr @spacebound_string_buffer_new()")
        emit("declare ptr @spacebound_server_socket_new()")
        emit("declare ptr @spacebound_socket_new()")
        emit("declare ptr @spacebound_inet_socket_address_new()")
        emit("declare ptr @spacebound_thread_new_empty()")
        emit("declare void @spacebound_arraycopy(ptr, i32, ptr, i32, i32)")
        emit("declare void @spacebound_trap_abstract()")
        emit("declare void @spacebound_trap_omitted()")
        emit("declare i32 @spacebound_clinit_begin(ptr)")
        emit("declare void @spacebound_clinit_end(ptr, i32)")
        emit("declare void @spacebound_clinit_failed(ptr, i32)")
        emit("declare void @spacebound_clinit_erroneous(ptr)")
        emit("declare void @spacebound_register_class(ptr)")
        emit("declare void @spacebound_register_interfaces(ptr, ptr, i32)")
        emit("declare ptr @spacebound_alloc(i64)")
        emit("declare void @spacebound_println_void(i32)")
        emit("declare void @spacebound_println_int(i32, i32)")
        emit("declare void @spacebound_println_long(i32, i64)")
        emit("declare void @spacebound_println_float(i32, i32)")
        emit("declare void @spacebound_println_double(i32, i64)")
        emit("declare void @spacebound_print_int(i32, i32)")
        emit("declare void @spacebound_print_long(i32, i64)")
        emit("declare void @spacebound_print_float(i32, i32)")
        emit("declare void @spacebound_print_double(i32, i64)")
        emit("declare i32 @spacebound_f2i(i32)")
        emit("declare i64 @spacebound_f2l(i32)")
        emit("declare i32 @spacebound_d2i(i64)")
        emit("declare i64 @spacebound_d2l(i64)")
        emit("declare double @floor(double)")
        emit("declare double @ceil(double)")
        emit("declare double @log(double)")
        emit("declare void @spacebound_println_bool(i32, i32)")
        emit("declare void @spacebound_println_char(i32, i32)")
        emit("declare void @spacebound_println_string(i32, ptr)")
        emit("declare void @spacebound_println_object(i32, ptr)")
        emit("declare void @spacebound_print_bool(i32, i32)")
        emit("declare void @spacebound_print_char(i32, i32)")
        emit("declare void @spacebound_print_string(i32, ptr)")
        emit("@spacebound_pending = external thread_local global i32")
        emit("@spacebound_Object_class = external global %spacebound_class_t")
        emit("@spacebound_Enum_class = external global %spacebound_class_t")
        emit("@spacebound_String_class = external global %spacebound_class_t")
        emit("@spacebound_StringBuilder_class = external global %spacebound_class_t")
        emit("@spacebound_boolean_array_class = external global %spacebound_class_t")
        emit("@spacebound_StringBuffer_class = external global %spacebound_class_t")
        emit("declare i32 @spacebound_is_builder_class(ptr)")
        emit("@spacebound_Thread_class = external global %spacebound_class_t")
        emit("@spacebound_StackWalker_class = external global %spacebound_class_t")
        emit("@spacebound_Optional_class = external global %spacebound_class_t")
        emit("@spacebound_Integer_class = external global %spacebound_class_t")
        emit("@spacebound_Long_class = external global %spacebound_class_t")
        emit("@spacebound_Byte_class = external global %spacebound_class_t")
        emit("@spacebound_Short_class = external global %spacebound_class_t")
        emit("@spacebound_Character_class = external global %spacebound_class_t")
        emit("@spacebound_Float_class = external global %spacebound_class_t")
        emit("@spacebound_Double_class = external global %spacebound_class_t")
        emit("@spacebound_Boolean_class = external global %spacebound_class_t")
        emit("@spacebound_Number_class = external global %spacebound_class_t")
        emit("@spacebound_Throwable_class = external global %spacebound_class_t")
        emit("@spacebound_Exception_class = external global %spacebound_class_t")
        emit("@spacebound_RuntimeException_class = external global %spacebound_class_t")
        emit("@spacebound_Error_class = external global %spacebound_class_t")
        emit("@spacebound_Class_class = external global %spacebound_class_t")
        emit("@spacebound_Void_class = external global %spacebound_class_t")
        emit("@spacebound_List_class = external global %spacebound_class_t")
        emit("@spacebound_Set_class = external global %spacebound_class_t")
        emit("@spacebound_Map_class = external global %spacebound_class_t")
        emit("@spacebound_LoggingLevel_class = external global %spacebound_class_t")
        emit("@spacebound_Locale_class = external global %spacebound_class_t")
        emit("@spacebound_Pattern_class = external global %spacebound_class_t")
        emit("@spacebound_Method_class = external global %spacebound_class_t")
        emit("@spacebound_Field_class = external global %spacebound_class_t")
        emit("@spacebound_Constructor_class = external global %spacebound_class_t")
        emit("@spacebound_AtomicBoolean_class = external global %spacebound_class_t")
        for name in reflectionClasses {
            emit("@spacebound_\(name)_class = external global %spacebound_class_t")
        }
        emit("@spacebound_Annotation_class = external global %spacebound_class_t")
        emit("@spacebound_GenericDeclaration_class = external global %spacebound_class_t")
        emit("@spacebound_Type_class = external global %spacebound_class_t")
        emit("@spacebound_CharSequence_class = external global %spacebound_class_t")
        emit("@spacebound_Comparable_class = external global %spacebound_class_t")
        emit("declare void @spacebound_string_get_chars(ptr, i32, i32, ptr, i32)")
        emit("declare i32 @spacebound_string_last_indexof_from(ptr, ptr, i32)")
        emit("declare i32 @spacebound_string_indexof_range(ptr, ptr, i32, i32)")
        emit("declare i32 @spacebound_string_indexof_cp_range(ptr, i32, i32, i32)")
        emit("declare ptr @spacebound_string_split_delims(ptr, ptr, i32)")
        emit("declare void @spacebound_sb_ensure_capacity(ptr, i32)")
        emit("declare void @spacebound_sb_trim(ptr)")
        emit("declare void @spacebound_sb_get_chars(ptr, i32, i32, ptr, i32)")
        emit("declare void @spacebound_sb_init_cs(ptr, ptr)")
        emit("declare void @spacebound_sb_repeat_cs(ptr, ptr, i32)")
        emit("declare i32 @spacebound_sb_code_point_at(ptr, i32)")
        emit("declare i32 @spacebound_sb_code_point_before(ptr, i32)")
        emit("declare i32 @spacebound_sb_code_point_count(ptr, i32, i32)")
        emit("declare i32 @spacebound_sb_offset_by_cp(ptr, i32, i32)")
        emit("declare i32 @spacebound_sb_last_indexof_from(ptr, ptr, i32)")
        emit("declare void @spacebound_sb_insert_text(ptr, i32, ptr)")
        emit("declare void @spacebound_sb_insert_chars(ptr, i32, ptr, i32, i32, i32)")
        emit("declare void @spacebound_sb_insert_cs_range(ptr, i32, ptr, i32, i32)")
        emit("declare void @spacebound_arrays_sort(ptr)")
        emit("declare void @spacebound_arrays_sort_range_int(ptr, i32, i32)")
        emit("declare i32 @spacebound_arrays_binary_search(ptr, i64, i32)")
        emit("declare i32 @spacebound_arrays_binary_search_obj(ptr, ptr)")
        emit("declare ptr @spacebound_arrays_copy_range(ptr, i32, i32)")
        emit("declare void @spacebound_arrays_fill(ptr, i64, ptr, i32)")
        emit("declare i32 @spacebound_arrays_equals_range_int(ptr, i32, i32, ptr, i32, i32)")
        emit("declare ptr @spacebound_long_to_radix(i64, i32)")
        emit("declare i64 @spacebound_long_parse_unsigned_radix(ptr, i32)")
        emit("declare ptr @spacebound_long_valueof_str(ptr, i32, i32)")
        emit("declare i64 @spacebound_long_decode(ptr)")
        emit("declare i32 @spacebound_long_compare(i64, i64)")
        emit("declare i64 @spacebound_long_highest_one(i64)")
        emit("declare i64 @spacebound_long_lowest_one(i64)")
        emit("declare i32 @spacebound_long_nlz(i64)")
        emit("declare i32 @spacebound_long_ntz(i64)")
        emit("declare i64 @spacebound_long_rotate_left(i64, i32)")
        emit("declare i64 @spacebound_long_rotate_right(i64, i32)")
        emit("declare i64 @spacebound_long_reverse_bytes(i64)")
        emit("declare i32 @spacebound_long_signum(i64)")
        emit("declare i64 @spacebound_long_div_unsigned(i64, i64)")
        emit("declare i64 @spacebound_long_rem_unsigned(i64, i64)")
        emit("declare i32 @spacebound_long_hash(i64)")
        emit("declare i32 @spacebound_integer_lowest_one(i32)")
        emit("declare i32 @spacebound_integer_ntz(i32)")
        emit("declare ptr @spacebound_integer_valueof_radix(ptr, i32)")
        emit("declare i32 @spacebound_integer_compare_to(ptr, ptr)")
        emit("declare i32 @spacebound_byte_parse(ptr)")
        emit("declare i32 @spacebound_short_parse(ptr)")
        emit("declare i32 @spacebound_float_compare(i32, i32)")
        emit("declare i32 @spacebound_boolean_get(ptr)")
        emit("declare i32 @spacebound_math_min_f(i32, i32)")
        emit("declare i32 @spacebound_math_max_f(i32, i32)")
        emit("declare i64 @spacebound_math_clamp_lll(i64, i64, i64)")
        emit("declare i64 @spacebound_math_clamp_ddd(i64, i64, i64)")
        emit("declare i32 @spacebound_math_clamp_fff(i32, i32, i32)")
        emit("declare i64 @spacebound_math_ceil_div_l(i64, i64)")
        emit("declare i64 @spacebound_math_ceil_mod_l(i64, i64)")
        emit("declare i64 @spacebound_math_mul_exact_li(i64, i32)")
        emit("declare i64 @spacebound_math_mul_full(i32, i32)")
        emit("declare i64 @spacebound_math_mul_high(i64, i64)")
        emit("declare i32 @spacebound_math_div_exact_i(i32, i32)")
        emit("declare i64 @spacebound_math_div_exact_l(i64, i64)")
        emit("declare i32 @spacebound_math_floor_div_exact_i(i32, i32)")
        emit("declare i32 @spacebound_math_ceil_div_exact_i(i32, i32)")
        emit("declare i32 @spacebound_math_fma_f(i32, i32, i32)")
        emit("declare i32 @spacebound_math_ulp_f(i32)")
        emit("declare ptr @spacebound_optional_or_else_get(ptr, ptr, i32)")
        emit("declare ptr @spacebound_optional_flat_map(ptr, ptr, i32)")
        emit("declare ptr @spacebound_optional_or(ptr, ptr, i32)")
        emit("declare void @spacebound_optional_if_else(ptr, ptr, i32, ptr, i32)")
        emit("declare i32 @spacebound_optional_equals(ptr, ptr)")
        emit("declare i32 @spacebound_optional_hash(ptr)")
        emit("declare ptr @spacebound_optional_tostring(ptr)")
        emit("declare ptr @spacebound_optional_or_else_throw_sup(ptr, ptr, i32)")
        emit("declare i32 @spacebound_objects_deep_equals(ptr, ptr)")
        emit("declare ptr @spacebound_objects_require_else_get(ptr, ptr, i32)")
        emit("declare ptr @spacebound_objects_require_msg_sup(ptr, ptr, i32)")
        emit("declare i64 @spacebound_objects_check_index_l(i64, i64)")
        emit("declare ptr @spacebound_throwable_fill(ptr)")
        emit("declare i32 @spacebound_enum_compare(ptr, ptr)")
        emit("declare ptr @spacebound_enum_declaring_class(ptr)")
        emit("declare void @spacebound_print_chars(i32, ptr, i32)")
        emit("declare void @spacebound_print_flush(i32)")
        emit("@spacebound_system_out = external global %spacebound_print_stream_t")
        emit("@spacebound_system_err = external global %spacebound_print_stream_t")
        emit("@spacebound_system_out_now = external global ptr")
        emit("@spacebound_system_err_now = external global ptr")
        emit("%sb_reflect_method_t = type { ptr, ptr, i8, i8, ptr, i32, ptr, i32, ptr }")
        emit("%sb_reflect_field_t = type { ptr, ptr, i8, i32, i32, ptr, ptr }")
        emit("%sb_reflect_anno_member_t = type { ptr, i8, ptr, i64 }")
        emit("%sb_reflect_anno_t = type { i8, ptr, ptr, ptr, ptr, i32 }")
        emit("%spacebound_class_t = type { ptr, ptr, ptr, ptr, i32, ptr }")
        emit("%spacebound_print_stream_t = type { ptr, i32 }")
        emit("@spacebound_gc_stop = external global i32")
        emit("@spacebound_gc_cards = external global [\(gcCardCount) x i8]")
        emit("declare void @spacebound_gc_poll()")
        emit("declare void @spacebound_gc_register_statics(ptr, i32)")
        if classFile.thisClass == classLoader {
            emit("declare void @spacebound_adopt_loaders(ptr, i64, i64, i64, i64, i32)")
        }
        if classFile.thisClass == localeOwner {
            emit("declare void @spacebound_adopt_locale(ptr, i64, i64, i64, i64, i64, i64, i64, ptr)")
        }
        if classFile.thisClass == patternErrorConstructor.className {
            emit("declare void @spacebound_adopt_pattern_error(ptr, ptr, i64)")
        }
        emit("")
    }

    /// Class name constant (binary name, for metadata and traces).
    mutating func stringConstant(_ value: String, prefix: String) -> (label: String, length: Int) {
        stringConstant(Array(value.utf8), prefix: prefix)
    }

    mutating func stringConstant(_ value: [UInt8], prefix: String) -> (label: String, length: Int) {
        let label = "\(prefix)\(stringConstants.count)"
        stringConstants.append((label, value))
        return (label, value.count + 1)
    }

    func constPtr(_ label: String, _ length: Int) -> String {
        "getelementptr ([\(length) x i8], ptr @\(label), i32 0, i32 0)"
    }

    /// Class metadata global, vtable, and super references.
    mutating func emitMetaGlobals(fieldGlobals: inout [String: String]) {
        let cls = classFile.thisClass
        let context = context
        // Vtable entries: most-specific implementation per signature.
        var threadFunctions: [String: String] = [:]
        let entries = context.vtableEntries(
            signatures: dispatchedSignatures(of: cls, hierarchy: context.hierarchy)
        ) { name, descriptor in
            if let impl = vtableImpl(name: name, descriptor: descriptor) { return impl }
            // The other runtime defaults are declared once in every module already.
            if let function = threadDefault(
                of: cls, name: name, descriptor: descriptor, hierarchy: context.hierarchy)
            {
                threadFunctions[function] = descriptor
                return mangledReference(to: function)
            }
            return (throwableDefault(of: cls, name: name, descriptor: descriptor, hierarchy: context.hierarchy)
                ?? vtableDefault(name: name, descriptor: descriptor)).map(mangledReference(to:))
                ?? inheritedCallerReference(name: name, descriptor: descriptor)
        }
        declareAdoptedAddresses(fieldGlobals: &fieldGlobals)
        declareJDKDataFiles(fieldGlobals: &fieldGlobals)
        for (function, descriptor) in threadFunctions where !isDeclaredInEveryModule(function) {
            if let parsed = try? parseMethodDescriptor(descriptor) {
                // As `emitPlatformHook` writes it, so that a module has one.
                declares.insert(
                    "declare \(llvmReturn(parsed.returns)) @\(function)(\(llvmArgTypes(parsed.parameters, isStatic: false)))")
            }
        }
        emit("@\(mangleVtable(className: cls)) = private constant [\(entries.count) x ptr] [\(entries.joined(separator: ", "))]")
        // Class name constant.
        let (nameLabel, nameLen) = stringConstant(cls, prefix: ".cls")
        // Super metadata reference (loaded super, builtin Object, or null).
        let superRef: String
        if let superName = classFile.superClass ?? (cls == "java/lang/Object" ? nil : "java/lang/Object") {
            if let builtin = builtinClassMetaGlobal(superName, in: context.hierarchy) {
                // The one that a class literal gives, also if the program has
                // a version of its own.
                superRef = "ptr \(builtin)"
            } else if context.hierarchy.isLoaded(superName) {
                let global = mangleClassMeta(className: superName)
                if superName != cls {
                    fieldGlobals[global] = "@\(global) = external global %spacebound_class_t"
                }
                superRef = "ptr @\(global)"
            } else if let builtin = builtinUnloadedSuperMeta(superName) {
                // Builtin JDK superclass on --no-default-jdk. The super link
                // is what makes catch, instanceof, and throwable toString work.
                // These metadata symbols are already declared for every module.
                let declared = [
                    "spacebound_Object_class", "spacebound_Enum_class",
                    "spacebound_Throwable_class", "spacebound_Exception_class",
                    "spacebound_RuntimeException_class", "spacebound_Error_class",
                ]
                if !declared.contains(builtin) {
                    fieldGlobals[builtin] = "@\(builtin) = external global %spacebound_class_t"
                }
                superRef = "ptr @\(builtin)"
            } else {
                // Unloaded non-Object superclass: no metadata available.
                // (Phase-5 fixtures only rely on loaded supers plus Object.)
                superRef = "ptr null"
            }
        } else {
            superRef = "ptr null"
        }
        let vtableRef = entries.isEmpty
            ? "ptr null"
            : "ptr @\(mangleVtable(className: cls))"
        let refsRef = emitReferenceMap(
            referenceOffsets(of: cls, hierarchy: context.hierarchy),
            weak: weakReferenceOffsets(of: cls, hierarchy: context.hierarchy), className: cls)
        emit("@\(mangleClassMeta(className: cls)) = global %spacebound_class_t { ptr @spacebound_Class_class, ptr \(constPtr(nameLabel, nameLen)), \(superRef), \(vtableRef), i32 \(entries.count), \(refsRef) }")
    }

    /// Where instances hold references, for the collector: a count, then
    /// byte offsets. Null makes it treat every word as a possible reference.
    /// A weak reference negates the count, leaves the referent out, and adds
    /// the offsets of its referent and its queue at the end.
    mutating func emitReferenceMap(
        _ offsets: [Int]?, weak: (referent: Int, queue: Int)?, className: String
    ) -> String {
        guard let offsets else { return "ptr null" }
        let label = "sb_gcrefs_\(mangleComponent(className))"
        var map = [offsets.count] + offsets
        if let weak {
            let strong = offsets.filter { $0 != weak.referent }
            map = [-strong.count] + strong + [weak.referent, weak.queue]
        }
        let values = map.map { "i32 \($0)" }.joined(separator: ", ")
        emit("@\(label) = private constant [\(map.count) x i32] [\(values)]")
        return "ptr @\(label)"
    }

    /// The mangled reference to a runtime function (declared at module top).
    func mangledReference(to runtimeName: String) -> String {
        "@\(runtimeName)"
    }

    /// Find the most specific loaded implementation for a vtable slot:
    /// first match walking the class chain, skipping statics, privates,
    /// and bodies that don't exist. A codeless library method counts when
    /// it is concrete: its body lives in the archive (abstract library
    /// methods still trap, matching JVM semantics). A body that exists but
    /// was left out of this image traps as omitted rather than falling back
    /// to a default. Returns an IR value reference.
    mutating func vtableImpl(name: String, descriptor: String) -> String? {
        if let slot = packageSlot(name) {
            guard let target = context.hierarchy.packageMethod(
                in: classFile.thisClass, package: slot.package, name: slot.method, descriptor: descriptor),
                target.className != threadOwner,
                target.method.code != nil || libImplements(
                    className: target.className, accessFlags: target.method.accessFlags, libs: context.libs)
            else { return nil }
            return compiledReference(toMethodOn: target.className, name: slot.method, descriptor: descriptor)
        }
        var current: String? = classFile.thisClass
        // The runtime has the methods of `Object` and `Thread`.
        while let cls = current, cls != "java/lang/Object", cls != threadOwner {
            guard let superFile = context.hierarchy.classes[cls] else { break }
            if let method = superFile.methods.first(where: {
                $0.name == name && $0.descriptor == descriptor
                    && $0.accessFlags & 0x0008 == 0 && $0.accessFlags & 0x0002 == 0
            }) {
                if needsNativeCaller(method, of: cls) { return nativeCallerReference(to: method, of: cls) }
                // An abstract or native declaration overrides any default.
                guard method.code != nil || libImplements(
                    className: cls, accessFlags: method.accessFlags, libs: context.libs
                ) else { return nil }
                if isThrowableBody(owner: cls, name: name, descriptor: descriptor) { return nil }
                if let caller = hookCallerReference(to: method, of: cls) { return caller }
                return compiledReference(toMethodOn: cls, name: name, descriptor: descriptor)
            }
            current = superFile.superClass
        }
        if let provider = interfaceDefaultProvider(
            hierarchy: context.hierarchy, start: classFile.thisClass,
            name: name, descriptor: descriptor, libs: context.libs
        ) {
            return compiledReference(toMethodOn: provider.className, name: name, descriptor: descriptor)
        }
        return nil
    }

    /// Whether this unit (or an archive) defines the body's symbol.
    func isCompiled(className: String, name: String, descriptor: String) -> Bool {
        if context.libs.contains(className) { return true }
        if className == classFile.thisClass {
            return methods.contains { $0.method.name == name && $0.method.descriptor == descriptor }
        }
        guard let compiled = context.compiledMethods else { return true }
        return compiled.contains(MethodRef(className: className, name: name, descriptor: descriptor))
    }

    mutating func compiledReference(toMethodOn cls: String, name: String, descriptor: String) -> String {
        guard isCompiled(className: cls, name: name, descriptor: descriptor) else {
            return "@spacebound_trap_omitted"
        }
        return reference(toMethodOn: cls, name: name, descriptor: descriptor)
    }

    /// IR reference to an instance method, declaring it when it lives on
    /// another class in this module.
    mutating func reference(toMethodOn cls: String, name: String, descriptor: String) -> String {
        let mangled = mangleMethod(className: cls, name: name, descriptor: descriptor)
        if cls != classFile.thisClass {
            let parsed = try? parseMethodDescriptor(descriptor)
            declares.insert(llvmDeclare(
                mangled: mangled, returns: parsed?.returns, params: parsed?.parameters ?? [],
                isStatic: false))
        }
        return "@\(mangled)"
    }

    /// Interface binary names this class implements, including inherited
    /// ones. Loaded classes are included only when they are interfaces.
    /// An unloaded name came from an `interfaces` entry or an unloaded
    /// superclass; both are valid checkcast targets. `java/lang/Object`
    /// is the superclass walk.
    /// Modifiers for `Class.getModifiers`: a class inside another one has them
    /// in its own entry of the InnerClasses attribute.
    func effectiveClassModifiers() -> Int {
        // The bit above the flags of the class file says that the class is sealed.
        Int(classFile.nesting?.accessFlags ?? classFile.accessFlags)
            | (classFile.attributes.contains { $0.name == "PermittedSubclasses" } ? 0x10000 : 0)
    }

    func implementedInterfaceNames() -> [String] {
        context.hierarchy.allInterfaces(of: classFile.thisClass).filter { name in
            if name == "java/lang/Object" { return false }
            guard let classFile = context.hierarchy.classes[name] else { return true }
            return classFile.accessFlags & 0x0200 != 0
        }.sorted()
    }

    /// The interface default a closure inherits for a non-SAM slot
    /// (`Comparator.reversed` on a lambda comparator).
    mutating func lambdaDefaultImpl(interfaceName: String, name: String, descriptor: String) -> String? {
        if let own = context.hierarchy.classes[interfaceName]?.methods.first(where: {
            $0.name == name && $0.descriptor == descriptor
                && $0.accessFlags & 0x0008 == 0 && $0.accessFlags & 0x0002 == 0
        }) {
            guard own.code != nil || libImplements(
                className: interfaceName, accessFlags: own.accessFlags, libs: context.libs
            ) else { return nil }
            return compiledReference(toMethodOn: interfaceName, name: name, descriptor: descriptor)
        }
        guard let provider = interfaceDefaultProvider(
            hierarchy: context.hierarchy, start: interfaceName,
            name: name, descriptor: descriptor, libs: context.libs
        ) else { return nil }
        return compiledReference(toMethodOn: provider.className, name: name, descriptor: descriptor)
    }

    /// What the class of a lambda is called, such as `Main$$Lambda+0x…`, as on
    /// the JVM. `Class.getName` shows a slash for the `+`.
    private func hiddenName(of className: String) -> String {
        let owner = addedMethodOwner(classFile.thisClass) ?? classFile.thisClass
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in className.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
        let number = String(hash & 0xFFFF_FFFF_FFFF, radix: 16)
        return "\(owner)$$Lambda+0x" + String(repeating: "0", count: 16 - number.count) + number
    }

    /// Vtable, metadata, and the non-capturing singleton for each closure
    /// lowered in this module. The SAM slot points at that closure's
    /// trampoline. Other slots are inherited interface defaults, Object
    /// defaults, or the abstract trap.
    mutating func emitLambdaArtifacts(_ lambdas: [EmittedLambda]) {
        // Module declares are already out; inherited defaults add their own.
        let declaredBefore = declares
        defer {
            for declare in declares.subtracting(declaredBefore).sorted() {
                emit(declare)
            }
        }
        let context = context
        for lam in lambdas {
            let vtable = mangleVtable(className: lam.className)
            let entries = context.vtableEntries(
                signatures: lam.trampolines.keys.sorted().map { (lam.samName, $0) }
                    + lam.interfaces.flatMap { dispatchedSignatures(of: $0, hierarchy: context.hierarchy) }
            ) { name, descriptor in
                if name == lam.samName, let trampoline = lam.trampolines[descriptor] { return "@\(trampoline)" }
                for interface in lam.interfaces {
                    if let body = lambdaDefaultImpl(interfaceName: interface, name: name, descriptor: descriptor) {
                        return body
                    }
                }
                return vtableDefault(name: name, descriptor: descriptor).map(mangledReference(to:))
            }
            let vtableRef: String
            if entries.isEmpty {
                vtableRef = "ptr null"
            } else {
                emit(
                    "@\(vtable) = private constant [\(entries.count) x ptr] [\(entries.joined(separator: ", "))]"
                )
                vtableRef = "ptr @\(vtable)"
            }
            let name = hiddenName(of: lam.className)
            let bytes = Array(name.utf8)
            let nameLabel = "sb_lname_\(mangleComponent(lam.className))"
            emit(
                "@\(nameLabel) = private unnamed_addr constant [\(bytes.count + 1) x i8] c\"\(llvmEscape(name))\\00\""
            )
            let meta = mangleClassMeta(className: lam.className)
            // Captures are 8-byte slots after the header.
            let captures = lam.captureDescriptors.enumerated().filter { _, descriptor in
                descriptor.hasPrefix("L") || descriptor.hasPrefix("[")
            }
            let refsRef = emitReferenceMap(captures.map { 8 + 8 * $0.offset }, weak: nil, className: lam.className)
            emit(
                "@\(meta) = internal global %spacebound_class_t { ptr @spacebound_Class_class, ptr \(constPtr(nameLabel, bytes.count + 1)), ptr @spacebound_Object_class, \(vtableRef), i32 \(entries.count), \(refsRef) }"
            )
            if lam.captureCount == 0 {
                emit("@\(mangleLambdaSingleton(className: lam.className)) = internal global ptr null")
            }
        }
    }

    /// Module constructor: register the class, then initialize
    /// ConstantValue strings for static fields.
    mutating func emitRegistration(
        fieldGlobals: [String: String],
        stringStaticInits: [(global: String, value: [UInt8])],
        lambdas: [EmittedLambda] = [],
        reflect: (
            methodCount: Int, ctorCount: Int, fieldCount: Int, annoCount: Int,
            methodsArray: String?, ctorsArray: String?, fieldsArray: String?, annosArray: String?
        ),
        reflectAccessors: (invoke: String?, construct: String?) = (nil, nil),
        classModifiers: Int = 0
    ) {
        let ifaces = implementedInterfaceNames()
        let ifaceArray: String?
        if ifaces.isEmpty {
            ifaceArray = nil
        } else {
            let stem = mangleComponent(classFile.thisClass)
            var ptrs: [String] = []
            for (i, name) in ifaces.enumerated() {
                let label = "sb_iface_\(stem)_\(i)"
                let bytes = Array(name.utf8)
                emit(
                    "@\(label) = private unnamed_addr constant [\(bytes.count + 1) x i8] c\"\(llvmEscape(name))\\00\""
                )
                ptrs.append("ptr \(constPtr(label, bytes.count + 1))")
            }
            let array = "sb_ifaces_\(stem)"
            emit("@\(array) = private constant [\(ifaces.count) x ptr] [\(ptrs.joined(separator: ", "))]")
            ifaceArray = array
        }
        // Direct superinterfaces in declaration order, for Class.getInterfaces
        // (the transitive set above is wrong there). Same lenient filter.
        let directIfaces = classFile.interfaces.filter { name in
            if name == "java/lang/Object" { return false }
            guard let classFile = context.hierarchy.classes[name] else { return true }
            return classFile.accessFlags & 0x0200 != 0
        }
        let directIfaceArray: String?
        if directIfaces.isEmpty {
            directIfaceArray = nil
        } else {
            let stem = mangleComponent(classFile.thisClass)
            var ptrs: [String] = []
            for (i, name) in directIfaces.enumerated() {
                let label = "sb_diface_\(stem)_\(i)"
                let bytes = Array(name.utf8)
                emit(
                    "@\(label) = private unnamed_addr constant [\(bytes.count + 1) x i8] c\"\(llvmEscape(name))\\00\""
                )
                ptrs.append("ptr \(constPtr(label, bytes.count + 1))")
            }
            let array = "sb_difaces_\(stem)"
            emit("@\(array) = private constant [\(directIfaces.count) x ptr] [\(ptrs.joined(separator: ", "))]")
            directIfaceArray = array
        }
        var lambdaForms: [(meta: String, text: (label: String, length: Int))] = []
        var lambdaArrays: [(meta: String, array: String, count: Int, direct: Int, singleton: String?)] = []
        for lam in lambdas {
            let stem = mangleComponent(lam.className)
            // First those of the lambda itself.
            let names = lam.interfaces + lam.interfaces.flatMap { context.hierarchy.orderedInterfaces(of: $0) }
            var pointers: [String] = []
            for (index, name) in names.enumerated() {
                let label = "sb_liface_\(stem)_\(index)"
                let count = name.utf8.count + 1
                emit("@\(label) = private unnamed_addr constant [\(count) x i8] c\"\(llvmEscape(name))\\00\"")
                pointers.append("ptr \(constPtr(label, count))")
            }
            let array = "sb_lifaces_\(stem)"
            emit("@\(array) = private constant [\(names.count) x ptr] [\(pointers.joined(separator: ", "))]")
            let singleton = lam.captureCount == 0
                ? mangleLambdaSingleton(className: lam.className) : nil
            lambdaArrays.append((
                meta: mangleClassMeta(className: lam.className), array: array, count: names.count,
                direct: lam.interfaces.count, singleton: singleton))
            if let form = lam.serialForm {
                lambdaForms.append((mangleClassMeta(className: lam.className), stringConstant(form, prefix: ".lambda")))
            }
        }
        let registerFn = mangleRegister(className: classFile.thisClass)
        let meta = mangleClassMeta(className: classFile.thisClass)
        var enumConstLabels: [(label: String, len: Int, global: String, ord: Int)] = []
        let enumInit = isEnumClass(classFile.thisClass, hierarchy: context.hierarchy)
            && context.clinits.contains(classFile.thisClass)
        // Without a compiled `<clinit>` the constants never exist, and this
        // module does not define their globals. The guard then traps.
        if enumInit, methods.contains(where: { $0.method.name == "<clinit>" }) {
            let stem = mangleComponent(classFile.thisClass)
            for (constName, ord) in enumConstantFields(of: classFile) {
                let global = mangleField(
                    className: classFile.thisClass, name: constName,
                    descriptor: "L\(classFile.thisClass);")
                let label = "sb_enum_const_\(stem)_\(mangleComponent(constName))"
                let bytes = Array(constName.utf8)
                emit(
                    "@\(label) = private unnamed_addr constant [\(bytes.count + 1) x i8] c\"\(llvmEscape(constName))\\00\""
                )
                enumConstLabels.append((label, bytes.count + 1, global, ord))
            }
        }
        // Static reference fields defined here, and singleton lambdas, are
        // roots of the collector.
        var staticRoots = fieldGlobals.filter { $0.value == "@\($0.key) = global ptr null" }.map(\.key).sorted()
        staticRoots += lambdas.filter { $0.captureCount == 0 }.map { mangleLambdaSingleton(className: $0.className) }
        if !staticRoots.isEmpty {
            let list = staticRoots.map { "ptr @\($0)" }.joined(separator: ", ")
            emit("@.gcroots = private constant [\(staticRoots.count) x ptr] [\(list)]")
        }
        emit("define internal void @\(registerFn)() nounwind {")
        emit("entry:")
        if !staticRoots.isEmpty {
            emit("  call void @spacebound_gc_register_statics(ptr @.gcroots, i32 \(staticRoots.count))")
        }
        emit("  call void @spacebound_register_class(ptr @\(meta))")
        let mPtr = reflect.methodsArray.map { "ptr @\($0)" } ?? "ptr null"
        let cPtr = reflect.ctorsArray.map { "ptr @\($0)" } ?? "ptr null"
        let fPtr = reflect.fieldsArray.map { "ptr @\($0)" } ?? "ptr null"
        let aPtr = reflect.annosArray.map { "ptr @\($0)" } ?? "ptr null"
        let nestRef: String
        if let host = reflectNestHostName() {
            let (nestLabel, nestLen) = stringConstant(host, prefix: ".rvcnest")
            nestRef = "ptr \(constPtr(nestLabel, nestLen))"
        } else {
            nestRef = "ptr null"
        }
        emit(
            "  call void @spacebound_reflect_register(ptr @\(meta), \(mPtr), i32 \(reflect.methodCount), \(cPtr), i32 \(reflect.ctorCount), \(fPtr), i32 \(reflect.fieldCount), \(reflectAccessors.invoke.map { "ptr @\($0)" } ?? "ptr null"), \(reflectAccessors.construct.map { "ptr @\($0)" } ?? "ptr null"), i32 \(classModifiers), \(nestRef), \(aPtr), i32 \(reflect.annoCount))"
        )
        if let table = proxyCallTable(of: classFile, context: context) {
            emit("  call void @spacebound_register_proxy_calls(ptr @\(meta), ptr @\(table.symbol), i32 \(table.count))")
        }
        if let slot = vtableIndex(
            of: "invoke",
            descriptor: "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;",
            in: context
        ) {
            emit("  store i32 \(slot), ptr @spacebound_slot_invocation_handler_invoke")
        }
        if let ifaceArray {
            emit(
                "  call void @spacebound_register_interfaces(ptr @\(meta), ptr @\(ifaceArray), i32 \(ifaces.count))"
            )
        }
        if let directIfaceArray {
            emit(
                "  call void @spacebound_register_direct_interfaces(ptr @\(meta), ptr @\(directIfaceArray), i32 \(directIfaces.count))"
            )
        } else {
            emit("  call void @spacebound_register_direct_interfaces(ptr @\(meta), ptr null, i32 0)")
        }
        if implementsComparableOfItself(classFile) {
            emit("  call void @spacebound_register_self_comparable(ptr @\(meta))")
        }
        if let nesting = classFile.nesting, let enclosing = nesting.enclosingClass {
            func text(_ value: String?) -> String {
                guard let value else { return "ptr null" }
                let (label, length) = stringConstant(value, prefix: ".nest")
                return "ptr \(constPtr(label, length))"
            }
            emit(
                "  call void @spacebound_register_nesting(ptr @\(meta), \(text(enclosing)), i32 \(nesting.kind.rawValue), \(text(nesting.method?.name)), \(text(nesting.method?.descriptor)))")
        }
        let permitted = classFile.permittedSubclasses
        if !permitted.isEmpty {
            let (label, length) = stringConstant(permitted.map { "\($0);" }.joined(), prefix: ".permitted")
            emit("  call void @spacebound_register_permitted_classes(ptr @\(meta), ptr \(constPtr(label, length)))")
        }
        let nest = classFile.nestMembers
        if !nest.isEmpty, context.nestNames {
            let (label, length) = stringConstant(nest.map { "\($0);" }.joined(), prefix: ".nestmates")
            emit("  call void @spacebound_register_nest_members(ptr @\(meta), ptr \(constPtr(label, length)))")
        }
        let members = classFile.memberClasses
        if !members.isEmpty {
            let (label, length) = stringConstant(members.map { "\($0);" }.joined(), prefix: ".members")
            emit("  call void @spacebound_register_member_classes(ptr @\(meta), ptr \(constPtr(label, length)))")
        }
        if context.hierarchy.isLoaded(GenericReflection.repository), let signature = classSignature(classFile) {
            let (label, length) = stringConstant(signature, prefix: ".sig")
            emit("  call void @spacebound_register_class_signature(ptr @\(meta), ptr \(constPtr(label, length)))")
        }
        emitSerialForm(meta: meta)
        // Reflection and Spring create objects of a compiled class without
        // a generated __construct allocation. Record the JVM-like layout size.
        if let layout = try? instanceLayout(
            of: classFile.thisClass, hierarchy: context.hierarchy,
            context: MethodContext(className: classFile.thisClass, methodName: "<init>", descriptor: "()V"))
        {
            emit("  call void @spacebound_register_instance_size(ptr @\(meta), i64 \(layout.size))")
        }
        // `Class.forName` runs the initializer, and so do the constants of an enum.
        if enumInit || methods.contains(where: { $0.method.name == "<clinit>" })
            || context.interfaceClinits[classFile.thisClass] != nil
        {
            emit(
                "  call void @spacebound_enum_bind_init(ptr @\(meta), ptr @\(mangleGuard(className: classFile.thisClass)))"
            )
        } else if classFile.methods.contains(where: { $0.name == "<clinit>" }) {
            // Nothing that the build follows initializes the class. A name that
            // the program puts together can still ask for it.
            emit("  call void @spacebound_enum_bind_init(ptr @\(meta), ptr null)")
        }
        for entry in enumConstLabels {
            emit(
                "  call void @spacebound_enum_bind_constant(ptr @\(meta), ptr \(constPtr(entry.label, entry.len)), i32 \(entry.ord), ptr @\(entry.global))"
            )
        }
        emitLoaderAdoption(meta: meta)
        emitLocaleAdoption(meta: meta, fieldGlobals: fieldGlobals)
        emitAddressAdoption(meta: meta)
        emitPatternErrorAdoption(meta: meta)
        emitJDKDataFiles()
        for initEntry in stringStaticInits {
            let (label, length) = stringConstant(initEntry.value, prefix: ".strinit")
            emit("  %s\(initEntry.global) = call ptr @spacebound_new_string(ptr \(constPtr(label, length)), i32 \(length - 1))")
            emit("  store ptr %s\(initEntry.global), ptr @\(initEntry.global)")
        }
        for form in lambdaForms {
            emit("  call void @spacebound_register_lambda_form(ptr @\(form.meta), "
                + "ptr \(constPtr(form.text.label, form.text.length)), ptr @\(describeLambda))")
        }
        for (i, lam) in lambdaArrays.enumerated() {
            emit("  call void @spacebound_register_class(ptr @\(lam.meta))")
            emit(
                "  call void @spacebound_register_interfaces(ptr @\(lam.meta), ptr @\(lam.array), i32 \(lam.count))"
            )
            emit(
                "  call void @spacebound_register_direct_interfaces(ptr @\(lam.meta), ptr @\(lam.array), i32 \(lam.direct))"
            )
            if let singleton = lam.singleton {
                emit("  %lam\(i) = call ptr @spacebound_alloc(i64 8)")
                emit("  store ptr @\(lam.meta), ptr %lam\(i)")
                emit("  store ptr %lam\(i), ptr @\(singleton)")
            }
        }
        emit("  ret void")
        emit("}")
        emit("@\"llvm.global_ctors\" = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @\(registerFn), ptr null }]")
    }

    /// JVMS §5.5 initialization state: 0 not started, 1 in progress (a
    /// recursive request returns), 2 done, 3 erroneous. The superclass is
    /// initialized first, then interfaces with methods; a failure there marks this class erroneous and
    /// propagates unchanged. A failing `<clinit>` is wrapped in
    /// ExceptionInInitializerError unless it threw an Error; later uses
    /// throw NoClassDefFoundError.
    mutating func emitGuard() {
        let cls = classFile.thisClass
        let state = mangleClinitDone(className: cls)
        let guardName = mangleGuard(className: cls)
        let compiled = methods.contains { $0.method.name == "<clinit>" && $0.method.descriptor == "()V" }
        let hasInitializer = classFile.methods.contains { $0.name == "<clinit>" && $0.descriptor == "()V" }
        let clinit = compiled
            ? mangleMethod(className: cls, name: "<clinit>", descriptor: "()V")
            : "spacebound_trap_omitted"
        let superGuard = context.hierarchy.classes[cls]?.superClass.flatMap {
            initGuardClass(for: $0, context: context)
        }
        let guards = (superGuard.map { [$0] } ?? []) + (context.interfaceClinits[cls] ?? [])
        // Declares and string constants are already out; emit our own.
        let nameLabel = ".clinit.name"
        emit("@\(nameLabel) = private unnamed_addr constant [\(Array(cls.utf8).count + 1) x i8] c\"\(llvmEscape(cls))\\00\"")
        let name = constPtr(nameLabel, Array(cls.utf8).count + 1)
        emit("@\(state) = internal global i8 0")
        for other in guards {
            let declare = "declare void @\(mangleGuard(className: other))()"
            if !declares.contains(declare) {
                emit(declare)
            }
        }
        emit("define void @\(guardName)() nounwind {")
        emit("entry:")
        // The acquire pairs with the release in `spacebound_clinit_end`, so a
        // thread that sees 2 also sees what the initializer wrote.
        emit("  %st = load atomic i8, ptr @\(state) acquire, align 1")
        emit("  %initialized = icmp eq i8 %st, 2")
        emit("  br i1 %initialized, label %done, label %begin")
        emit("begin:")
        emit("  %turn = call i32 @spacebound_clinit_begin(ptr @\(state))")
        emit("  switch i32 %turn, label %done [i32 1, label %run i32 3, label %erroneous]")
        emit("run:")
        for (number, other) in guards.enumerated() {
            emit("  call void @\(mangleGuard(className: other))()")
            emit("  %sp\(number) = load i32, ptr @spacebound_pending")
            emit("  %sf\(number) = icmp ne i32 %sp\(number), 0")
            emit("  br i1 %sf\(number), label %superfailed, label %body\(number)")
            emit("body\(number):")
        }
        // A class can be here for its interfaces only.
        if hasInitializer { emit("  call void @\(clinit)()") }
        emit("  %p = load i32, ptr @spacebound_pending")
        emit("  %f = icmp ne i32 %p, 0")
        emit("  br i1 %f, label %failed, label %ok")
        emit("ok:")
        emit("  call void @spacebound_clinit_end(ptr @\(state), i32 2)")
        emit("  ret void")
        emit("failed:")
        emit("  call void @spacebound_clinit_failed(ptr \(name), i32 1)")
        emit("  call void @spacebound_clinit_end(ptr @\(state), i32 3)")
        emit("  ret void")
        if !guards.isEmpty {
            emit("superfailed:")
            emit("  call void @spacebound_clinit_failed(ptr \(name), i32 0)")
            emit("  call void @spacebound_clinit_end(ptr @\(state), i32 3)")
            emit("  ret void")
        }
        emit("erroneous:")
        emit("  call void @spacebound_clinit_erroneous(ptr \(name))")
        emit("  ret void")
        emit("done:")
        emit("  ret void")
        emit("}")
    }
}

/// Remove declarations and private globals that nothing in the module
/// refers to. `emitRuntimeDeclares` lists every runtime entry point in every
/// module, but a module calls only a handful of them. A much smaller module
/// is cheaper to write, hash, read and parse in Clang, and the object is the
/// same because LLVM ignores unreferenced declarations. Unreferenced private
/// constants are dropped too; LLVM would have emitted some of them into the
/// object even though no code could read them.
private func trimUnusedIRDeclarations(_ lines: [String]) -> String {
    let raw = lines.joined(separator: "\n")
    var bytes = Array(raw.utf8)
    bytes.append(10)
    let count = bytes.count

    var candidateOffsets: [Int] = []
    var candidateLineEnds: [Int] = []
    var symbolStarts: [Int] = []
    var symbolEnds: [Int] = []
    var symbolBytes: [UInt8] = []
    let extPattern = Array(" = external ".utf8)
    let privPattern = Array(" = private ".utf8)
    let internalPattern = Array(" = internal ".utf8)
    let declarePattern = Array("declare ".utf8)

    @inline(__always) func matches(_ pattern: [UInt8], at offset: Int) -> Bool {
        guard offset + pattern.count <= count else { return false }
        var i = 0
        while i < pattern.count {
            if bytes[offset + i] != pattern[i] { return false }
            i += 1
        }
        return true
    }
    @inline(__always) func contains(_ pattern: [UInt8], from: Int, to: Int) -> Bool {
        var i = from
        let limit = to - pattern.count
        while i <= limit {
            if matches(pattern, at: i) { return true }
            i += 1
        }
        return false
    }
    @inline(__always) func symbolEndInBytes(from at: Int) -> Int {
        var i = at + 1
        if i < count && bytes[i] == 34 {
            i += 1
            while i < count && bytes[i] != 34 { i += 1 }
            return min(i + 1, count)
        }
        while i < count {
            let b = bytes[i]
            if (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
                || b == 36 || b == 46 || b == 95 || b == 45
            {
                i += 1
            } else {
                break
            }
        }
        return i
    }

    var lineStart = 0
    while lineStart < count {
        var lineEnd = lineStart
        while lineEnd < count && bytes[lineEnd] != 10 { lineEnd += 1 }
        let isDeclaration = lineEnd - lineStart >= 8 && matches(declarePattern, at: lineStart)
        let isGlobalCandidate = !isDeclaration && lineStart < lineEnd && bytes[lineStart] == 64
            && (contains(extPattern, from: lineStart, to: lineEnd)
                || contains(privPattern, from: lineStart, to: lineEnd)
                || contains(internalPattern, from: lineStart, to: lineEnd))
        if isDeclaration || isGlobalCandidate {
            var symbolStart = lineStart
            if isDeclaration {
                symbolStart += 8
                while symbolStart < lineEnd && bytes[symbolStart] != 64 { symbolStart += 1 }
            }
            if symbolStart < lineEnd && bytes[symbolStart] == 64 {
                let symbolEnd = symbolEndInBytes(from: symbolStart)
                if symbolEnd > symbolStart + 1 {
                    candidateOffsets.append(lineStart)
                    candidateLineEnds.append(min(lineEnd + 1, count))
                    symbolStarts.append(symbolBytes.count)
                    symbolBytes.append(contentsOf: bytes[symbolStart..<symbolEnd])
                    symbolEnds.append(symbolBytes.count)
                }
            }
        }
        lineStart = lineEnd + 1
    }
    guard !candidateOffsets.isEmpty else { return raw + "\n" }

    let candidateCount = candidateOffsets.count
    var tableSize = 64
    while tableSize < candidateCount * 2 { tableSize <<= 1 }
    let mask = tableSize - 1
    var tableHashes = [UInt64](repeating: 0, count: tableSize)
    var tableIndices = [Int](repeating: -1, count: tableSize)
    @inline(__always) func symbolHash(_ start: Int, _ end: Int) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        var i = start
        while i < end {
            hash ^= UInt64(symbolBytes[i])
            hash = hash &* 1_099_511_628_211
            i += 1
        }
        return hash
    }
    for candidate in 0 ..< candidateCount {
        let start = symbolStarts[candidate]
        let end = symbolEnds[candidate]
        let length = end - start
        let hash = symbolHash(start, end)
        var slot = Int(truncatingIfNeeded: hash) & mask
        while tableIndices[slot] != -1 {
            let other = tableIndices[slot]
            if tableHashes[slot] == hash && symbolEnds[other] - symbolStarts[other] == length {
                var equal = true
                var j = 0
                while j < length {
                    if symbolBytes[symbolStarts[other] + j] != symbolBytes[start + j] { equal = false; break }
                    j += 1
                }
                if equal { break }
            }
            slot = (slot + 1) & mask
        }
        if tableIndices[slot] == -1 {
            tableHashes[slot] = hash
            tableIndices[slot] = candidate
        }
    }

    // Each candidate's own definition offset, for telling it apart from a
    // reference on the same line (a class metadata line uses its own name).
    var definitionOffsets = [Int](repeating: 0, count: candidateCount)
    for candidate in 0 ..< candidateCount {
        let ls = candidateOffsets[candidate]
        let le = candidateLineEnds[candidate] - 1
        var p = ls
        while p < le && bytes[p] != 64 { p += 1 }
        definitionOffsets[candidate] = p
    }
    let definitionOrder = (0 ..< candidateCount).sorted { definitionOffsets[$0] < definitionOffsets[$1] }

    var live = [Bool](repeating: false, count: candidateCount)
    var definitionCursor = 0
    var definitionCursorOffset = definitionOffsets[definitionOrder[0]]
    bytes.withUnsafeBufferPointer { buffer in
        var i = 0
        var inString = false
        var inComment = false
        @inline(__always) func isDefinition(at start: Int) -> Bool {
            if start == definitionCursorOffset {
                definitionCursor += 1
                if definitionCursor < candidateCount {
                    definitionCursorOffset = definitionOffsets[definitionOrder[definitionCursor]]
                } else {
                    definitionCursorOffset = -1
                }
                return true
            }
            return false
        }
        while i < count {
            let byte = buffer[i]
            if inComment {
                if byte == 10 { inComment = false }
                i += 1
                continue
            }
            if inString {
                if byte == 92 { i += 2; continue }
                if byte == 34 { inString = false }
                i += 1
                continue
            }
            if byte == 34 { inString = true; i += 1; continue }
            if byte == 59 { inComment = true; i += 1; continue }
            if byte != 64 { i += 1; continue }
            let start = i
            i += 1
            if i < count && buffer[i] == 34 {
                i += 1
                while i < count && buffer[i] != 34 { i += 1 }
                if i < count { i += 1 }
                continue
            }
            while i < count {
                let b = buffer[i]
                if (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
                    || b == 36 || b == 46 || b == 95 || b == 45
                {
                    i += 1
                } else {
                    break
                }
            }
            if i <= start + 1 { continue }
            var hash: UInt64 = 14_695_981_039_346_656_037
            var j = start
            while j < i {
                hash ^= UInt64(buffer[j])
                hash = hash &* 1_099_511_628_211
                j += 1
            }
            var slot = Int(truncatingIfNeeded: hash) & mask
            var matched: Int? = nil
            while tableIndices[slot] != -1 {
                let candidate = tableIndices[slot]
                if tableHashes[slot] == hash {
                    let s = symbolStarts[candidate]
                    let e = symbolEnds[candidate]
                    if e - s == i - start {
                        var equal = true
                        var k = 0
                        while k < i - start {
                            if symbolBytes[s + k] != buffer[start + k] { equal = false; break }
                            k += 1
                        }
                        if equal { matched = candidate; break }
                    }
                }
                slot = (slot + 1) & mask
            }
            guard let matched else { continue }
            if isDefinition(at: start) { continue }
            live[matched] = true
        }
    }

    var output: [UInt8] = []
    output.reserveCapacity(count)
    var candidateIndex = 0
    lineStart = 0
    while lineStart < count {
        var lineEnd = lineStart
        while lineEnd < count && bytes[lineEnd] != 10 { lineEnd += 1 }
        let afterLine = min(lineEnd + 1, count)
        if candidateIndex < candidateCount && candidateOffsets[candidateIndex] == lineStart {
            if live[candidateIndex] {
                output.append(contentsOf: bytes[lineStart..<afterLine])
            }
            candidateIndex += 1
        } else {
            output.append(contentsOf: bytes[lineStart..<afterLine])
        }
        lineStart = afterLine
    }
    return String(decoding: output, as: UTF8.self)
}

func llvmReturn(_ type: JvmType?) -> String {
    guard let type else { return "void" }
    switch type {
    case .int, .float: return "i32"
    case .long, .double: return "i64"
    default: return "ptr"
    }
}

func llvmParams(_ types: [JvmType]) -> String {
    llvmParamList(types, isStatic: true)
}

/// Parameter list; instance methods take an opaque receiver first.
func llvmParamList(_ types: [JvmType], isStatic: Bool) -> String {
    var parts: [String] = []
    if !isStatic {
        parts.append("ptr %this")
    }
    for (i, t) in types.enumerated() {
        switch t {
        case .int, .float: parts.append("i32 %p\(i)")
        case .long, .double: parts.append("i64 %p\(i)")
        default: parts.append("ptr %p\(i)")
        }
    }
    return parts.joined(separator: ", ")
}

/// Declare line for a method, with receiver when instance.
func llvmDeclare(mangled: String, returns: JvmType?, params: [JvmType], isStatic: Bool) -> String {
    "declare \(llvmReturn(returns)) @\(mangled)(\(llvmParamList(params, isStatic: isStatic)))"
}

/// Argument types only (for indirect calls).
func llvmArgTypes(_ types: [JvmType], isStatic: Bool) -> String {
    var parts: [String] = []
    if !isStatic {
        parts.append("ptr")
    }
    for t in types {
        switch t {
        case .int, .float: parts.append("i32")
        case .long, .double: parts.append("i64")
        default: parts.append("ptr")
        }
    }
    return parts.joined(separator: ", ")
}

// MARK: - Method emission

/// Whether a generated method can have internal linkage in its class module.
/// `<clinit>` runs only through its class's guard. A private method has no
/// vtable slot and can be called from another class only through a nest, so a
/// class with no nest attributes keeps it local. Reflection tables and
/// helpers in the same module still reach it by address.
func isModuleLocalMethod(_ method: MethodInfo, in classFile: ClassFile) -> Bool {
    if method.name == "<clinit>" { return true }
    // A private constructor can be named by a synthetic hook that makes an
    // instance in another module (`ThreadMethods.systemGroup` makes
    // `ThreadGroup`), so only ordinary private methods can stay local.
    guard method.name != "<init>", method.accessFlags & 0x0002 != 0 else { return false }
    return !classFile.attributes.contains { $0.name == "NestHost" || $0.name == "NestMembers" }
}

struct MethodEmitter {
    let classFile: ClassFile
    let method: MethodInfo
    let analysis: MethodAnalysis
    let context: CodegenContext
    let source: String
    var lines: [String] = []
    var temp = 0
    /// Where later allocas go: the end of the entry block's alloca run.
    /// An alloca in a loop body would grow the stack every iteration.
    var allocaInsertIndex: Int? = nil
    var lastLine: Int? = nil
    // Cached per-method data.
    let methodContext: MethodContext
    let parsed: ParsedMethodDescriptor
    let code: CodeAttribute
    let maxLocals: Int
    let maxStack: Int
    var reservedSlots: Int
    var declares: Set<String>!
    var fieldGlobals: [String: String]!
    var stringConstants: [(label: String, value: [UInt8])]!
    var emittedLambdas: [EmittedLambda] = []
    /// The `StringBuffer` whose monitor the code emitted next still holds.
    /// The next `emitPendingCheck` releases it.
    var heldBuilderLock: String?

    init(
        classFile: ClassFile, method: MethodInfo, analysis: MethodAnalysis,
        context: CodegenContext, source: String
    ) throws {
        self.classFile = classFile
        self.method = method
        self.analysis = analysis
        self.context = context
        self.source = source
        let methodContext = MethodContext(
            className: classFile.thisClass, methodName: method.name, descriptor: method.descriptor)
        self.methodContext = methodContext
        do {
            self.parsed = try parseMethodDescriptor(method.descriptor)
        } catch {
            throw UnsupportedDiagnostic(
                context: methodContext, offset: nil,
                message: "malformed method descriptor `\(method.descriptor)`")
        }
        guard let code = method.code else {
            throw UnsupportedDiagnostic(
                context: methodContext, offset: nil,
                message: "no code to compile (abstract or native?)")
        }
        self.code = code
        self.maxLocals = code.maxLocals
        self.maxStack = code.maxStack
        self.reservedSlots = code.maxStack
    }

    var stringStaticInits: [(global: String, value: [UInt8])]!

    mutating func run(
        declares: inout Set<String>,
        fieldGlobals: inout [String: String],
        stringConstants: inout [(label: String, value: [UInt8])],
        stringStaticInits: inout [(global: String, value: [UInt8])]
    ) throws -> String {
        self.declares = declares
        self.fieldGlobals = fieldGlobals
        self.stringConstants = stringConstants
        self.stringStaticInits = stringStaticInits
        defer {
            declares = self.declares
            fieldGlobals = self.fieldGlobals
            stringConstants = self.stringConstants
            stringStaticInits = self.stringStaticInits
        }
        // llvmParamList names arguments %p0..%p{n-1}. The prologue names
        // locals %l0..%l{maxLocals-1}, stack slots %s0..%s{maxStack-1}, and
        // widened parameters %px0..%px{n-1}. fresh() shares one counter
        // across prefixes and increments before use, so a body temporary
        // must start past every one of those suffixes.
        temp = max(parsed.parameters.count, max(maxLocals, maxStack + 2))
        let isStatic = method.accessFlags & 0x0008 != 0
        let mangled = mangleMethod(
            className: classFile.thisClass, name: method.name, descriptor: method.descriptor)
        let localLinkage = isModuleLocalMethod(method, in: classFile) ? "internal " : ""
        emit("define \(localLinkage)\(llvmReturn(parsed.returns)) @\(mangled)(\(llvmParamList(parsed.parameters, isStatic: isStatic))) nounwind {")
        emit("entry:")
        for i in 0 ..< maxLocals {
            emit("  %l\(i) = alloca i64")
        }
        for i in 0 ..< maxStack {
            emit("  %s\(i) = alloca i64")
        }
        allocaInsertIndex = lines.count
        // Parameters: int/long convert to the i64 slot model, the rest
        // arrive as opaque pointers (only moves and supported uses allowed).
        var paramIndex = 0
        if !isStatic {
            emit("  %this64 = ptrtoint ptr %this to i64")
            emit("  store i64 %this64, ptr %l0")
            paramIndex += 1
        }
        for (i, type) in parsed.parameters.enumerated() {
            switch type {
            case .int:
                emit("  %px\(i) = sext i32 %p\(i) to i64")
                emit("  store i64 %px\(i), ptr %l\(paramIndex)")
            case .float:
                // IEEE bits, not a signed int. Zero-extend so the sign bit
                // stays in the low 32 bits.
                emit("  %px\(i) = zext i32 %p\(i) to i64")
                emit("  store i64 %px\(i), ptr %l\(paramIndex)")
            case .long, .double:
                emit("  store i64 %p\(i), ptr %l\(paramIndex)")
            default:
                emit("  %px\(i) = ptrtoint ptr %p\(i) to i64")
                emit("  store i64 %px\(i), ptr %l\(paramIndex)")
            }
            paramIndex += type.isCategory2 ? 2 : 1
        }
        try emitFastMethod(name: method.name, returns: parsed.returns, parameters: parsed.parameters)
        // Synchronized methods hold the monitor from before any throwing
        // operation, so every unwind path below releases exactly what entry
        // acquired. Instance methods lock `this`; static methods lock the
        // class record this module defines (the same object an explicit
        // `synchronized (Foo.class)` block locks).
        if method.accessFlags & 0x0020 != 0 {
            if isStatic {
                emit(
                    "  call void @spacebound_monitor_enter(ptr @\(mangleClassMeta(className: classFile.thisClass)))"
                )
            } else {
                emit("  call void @spacebound_monitor_enter(ptr %this)")
            }
        }
        let (clsLabel, mtdLabel, fileLabel) = frameStrings()
        emit("  call void @spacebound_push_frame(ptr \(clsLabel), ptr \(mtdLabel), ptr \(fileLabel))")
        emitPendingCheck(at: 0)
        emitCoverage(kind: "compiled", owner: classFile.thisClass, name: method.name, descriptor: method.descriptor)
        lastLine = nil
        guard let first = analysis.blocks.first else {
            // No code (abstract/native slipped through): return a default.
            emitSyncMethodExit()
            emit("  call void @spacebound_pop_frame()")
            emit("  \(defaultReturn())")
            emit("}")
            return lines.joined(separator: "\n")
        }
        emit("  br label %L\(first.start)")
        emit("")
        for (index, block) in analysis.blocks.enumerated() {
            guard let entryFrame = analysis.entryFrames[block.start] else { continue }
            emit("L\(block.start):")
            // Exception-handler entry: bind the recorded exception object.
            // (Handler blocks have no normal predecessors in javac output;
            // the merged frame always has exactly the exception on top.)
            if code.exceptionTable.contains(where: { $0.handlerPC == block.start }) {
                let depth = entryFrame.stack.count
                if depth > 0 {
                    // Dotted names: fresh() only appends digits, so these
                    // cannot collide with a temporary.
                    emit("  %catch.\(block.start) = call ptr @spacebound_catch_value()")
                    emit("  %catch64.\(block.start) = ptrtoint ptr %catch.\(block.start) to i64")
                    emit("  store i64 %catch64.\(block.start), ptr \(slot(depth - 1))")
                }
            }
            var frame = entryFrame
            var lastWasTerminator = false
            for insn in code.instructions where insn.offset >= block.start && insn.offset < block.end {
                guard let pre = analysis.frames[insn.offset] else {
                    throw UnsupportedDiagnostic(
                        context: methodContext, offset: insn.offset,
                        message: "internal error: no dataflow frame")
                }
                frame = pre
                lastWasTerminator = isTerminator(insn.opcode)
                if branchesBackward(insn) {
                    emitCollectorPoll()
                }
                try emitInsn(insn, frame: &frame)
            }
            // A block ending in straight-line code falls through to the
            // next block: LLVM needs the edge spelled out.
            if !lastWasTerminator, index + 1 < analysis.blocks.count {
                emit("  br label %L\(analysis.blocks[index + 1].start)")
            }
        }
        emit("}")
        return lines.joined(separator: "\n")
    }

    // MARK: helpers

    /// With `--coverage`, records that control came here, once per place.
    mutating func emitCoverage(kind: String, owner: String, name: String, descriptor: String) {
        guard context.recordsCoverage else { return }
        // The first byte becomes 1 when the place was reached.
        let (label, length) = stringConstant([48] + Array("\(kind) \(owner) \(name) \(descriptor)".utf8), prefix: ".cover")
        emit("  call void @spacebound_cover(ptr \(constPtr(label, length)))")
    }

    mutating func emit(_ s: String) {
        if let index = allocaInsertIndex, s.contains(" = alloca ") {
            lines.insert(s, at: index)
            allocaInsertIndex = index + 1
            return
        }
        lines.append(s)
    }

    mutating func fresh(_ prefix: String) -> String {
        temp += 1
        return "\(prefix)\(temp)"
    }

    func fail(_ message: String, at offset: Int?) -> UnsupportedDiagnostic {
        UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
    }

    /// Module-level string constant; returns label and byte length incl. NUL.
    mutating func stringConstant(_ value: String, prefix: String) -> (label: String, length: Int) {
        stringConstant(Array(value.utf8), prefix: prefix)
    }

    mutating func stringConstant(_ value: [UInt8], prefix: String) -> (label: String, length: Int) {
        let label = "\(prefix)\(stringConstants.count)"
        stringConstants.append((label, value))
        return (label, value.count + 1)
    }

    func constPtr(_ label: String, _ length: Int) -> String {
        "getelementptr ([\(length) x i8], ptr @\(label), i32 0, i32 0)"
    }

    /// The String of a literal. The runtime finds it the first time, and the
    /// place in the code keeps its address.
    mutating func emitLiteral(_ value: [UInt8]) -> String {
        let (label, length) = stringConstant(value, prefix: literalPrefix)
        let first = fresh("%s")
        let unset = fresh("%s")
        let find = fresh("%Lit")
        let ready = fresh("%LitGo")
        emit("  \(first) = load atomic ptr, ptr @\(label).string acquire, align 8")
        emit("  \(unset) = icmp eq ptr \(first), null")
        emit("  br i1 \(unset), label \(find), label \(ready)")
        emit("\(String(find.dropFirst())):")
        let found = fresh("%s")
        emit(
            "  \(found) = call ptr @spacebound_literal(ptr @\(label).string, ptr \(constPtr(label, length)), i32 \(length - 1))"
        )
        emit("  br label \(ready)")
        emit("\(String(ready.dropFirst())):")
        let string = fresh("%s")
        emit("  \(string) = load atomic ptr, ptr @\(label).string monotonic, align 8")
        return string
    }

    func defaultReturn() -> String {
        switch parsed.returns {
        case .none: return "ret void"
        case .int, .float: return "ret i32 0"
        case .long, .double: return "ret i64 0"
        default: return "ret ptr null"
        }
    }

    mutating func frameStrings() -> (String, String, String) {
        let owner = addedMethodOwner(classFile.thisClass)
        let dotted = (owner ?? classFile.thisClass).replacingOccurrences(of: "/", with: ".")
        let clsLabel = ".fcls\(stringConstants.count)"
        stringConstants.append((clsLabel, Array(dotted.utf8)))
        let mtdLabel = ".fmtd\(stringConstants.count)"
        stringConstants.append((mtdLabel, Array(method.name.utf8)))
        let fileLabel: String
        if let file = owner.map({ $0.split(separator: "/").last! + ".java" }) ?? sourceFile() {
            let label = ".ffile\(stringConstants.count)"
            stringConstants.append((label, Array(file.utf8)))
            fileLabel = label
        } else {
            fileLabel = "null"
        }
        func ref(_ label: String) -> String {
            if label == "null" { return "null" }
            let count = stringConstants.first { $0.label == label }!.value.count + 1
            return "getelementptr ([\(count) x i8], ptr @\(label), i32 0, i32 0)"
        }
        return (ref(clsLabel), ref(mtdLabel), ref(fileLabel))
    }

    func sourceFile() -> String? {
        for attribute in classFile.attributes where attribute.name == "SourceFile" {
            let bytes = [UInt8](attribute.data)
            if bytes.count == 2,
                let name = try? classFile.pool.utf8(
                    at: (Int(bytes[0]) << 8) | Int(bytes[1]), source: source)
            {
                return name
            }
        }
        return nil
    }

    /// Emit `spacebound_set_line` for this throw point. The throw reads the
    /// top frame's line. Always emit: a compile-time "line unchanged" skip is
    /// wrong after a branch, because the other arm may have set a different
    /// line that this path never executed.
    mutating func syncLine(at offset: Int) {
        let line = code.lineNumber(at: offset) ?? -1
        lastLine = line
        emit("  call void @spacebound_set_line(i32 \(line))")
    }

    /// Pending-flag check after an operation that can throw. When set,
    /// walk the covering handlers in table order: the first match clears
    /// the flag and jumps to the handler; otherwise pop the frame and
    /// return a default (unwinding path). With `noreturn` (athrow), the
    /// continue path is an unreachable (it never falls through).
    mutating func emitPendingCheck(at offset: Int, noreturn: Bool = false) {
        let t = fresh("%pend")
        let c = fresh("%has")
        let ex = fresh("%Ex")
        let k = fresh("%Cont")
        if let lock = heldBuilderLock { emit("  call void @spacebound_monitor_exit(ptr \(lock))") }
        // A throw on a side branch leaves the lock held on the other path.
        if !noreturn { heldBuilderLock = nil }
        emit("  \(t) = load i32, ptr @spacebound_pending")
        emit("  \(c) = icmp ne i32 \(t), 0")
        emit("  br i1 \(c), label \(ex), label \(k)")
        emit("\(String(ex.dropFirst())):")
        let covering = code.exceptionTable.filter { $0.startPC <= offset && offset < $0.endPC }
        if covering.isEmpty {
            emitUnwind()
        } else {
            var next = ""
            for handler in covering {
                let check = fresh("%Hchk")
                let taken = fresh("%Htake")
                next = fresh("%Hnext")
                if let catchType = handler.catchType {
                    let (label, length) = stringConstant(catchType, prefix: ".catch")
                    emit("  \(check) = call i32 @spacebound_catch_matches(ptr \(constPtr(label, length)))")
                    let hm = fresh("%hm")
                    emit("  \(hm) = icmp ne i32 \(check), 0")
                    emit("  br i1 \(hm), label \(taken), label \(next)")
                } else {
                    emit("  br label \(taken)")
                }
                emit("\(String(taken.dropFirst())):")
                emit("  store i32 0, ptr @spacebound_pending")
                emit("  br label %L\(handler.handlerPC)")
                if handler.catchType != nil {
                    emit("\(String(next.dropFirst())):")
                }
            }
            emitUnwind()
        }
        if noreturn {
            emit("\(String(k.dropFirst())):")
            emit("  unreachable")
        } else {
            emit("\(String(k.dropFirst())):")
        }
    }

    mutating func emitUnwind() {
        emitSyncMethodExit()
        emit("  call void @spacebound_pop_frame()")
        emit("  \(defaultReturn())")
    }

    /// Release a synchronized method's monitor on one exit path. Caught
    /// exceptions keep the lock (the handler runs inside the method); only
    /// returns and unwinds release.
    mutating func emitSyncMethodExit() {
        guard method.accessFlags & 0x0020 != 0 else { return }
        if method.accessFlags & 0x0008 != 0 {
            emit(
                "  call void @spacebound_monitor_exit(ptr @\(mangleClassMeta(className: classFile.thisClass)))"
            )
        } else {
            emit("  call void @spacebound_monitor_exit(ptr %this)")
        }
    }

    /// Makes room for `count` stack slots, where the code made here for an
    /// instruction needs more than the method declares.
    mutating func reserveSlots(_ count: Int) {
        while reservedSlots < count {
            emit("  %s\(reservedSlots) = alloca i64")
            reservedSlots += 1
        }
    }

    /// Stack slot helpers. Slots always hold i64; int values are
    /// sign-extended, longs stored directly. Depths come from dataflow.
    func slot(_ depth: Int) -> String {
        "%s\(depth)"
    }

    // MARK: - Instruction emission

    /// Emit one instruction. `frame` is the dataflow pre-frame: stack and
    /// local types drive int/long conversions. Anything outside the
    /// phase-4 integer subset throws `UnsupportedDiagnostic`.
    mutating func emitInsn(_ insn: Instruction, frame: inout Frame) throws {
        let offset = insn.offset
        var depth = frame.stack.count
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        // Pops return the SSA value and its JVM type.
        func pop() throws -> (String, JvmType) {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let type = frame.stack[depth]
            let v = fresh("%v")
            emit("  \(v) = load i64, ptr \(slot(depth))")
            return (v, type)
        }
        func popInt() throws -> String {
            let (v, t) = try pop()
            guard t == .int else { throw fail("internal error: expected int, have \(t)") }
            let r = fresh("%i")
            emit("  \(r) = trunc i64 \(v) to i32")
            return r
        }
        func popLong() throws -> String {
            let (v, t) = try pop()
            guard t == .long else { throw fail("internal error: expected long, have \(t)") }
            return v
        }
        // Float slots are zero-extended IEEE bits. Double slots are raw bits.
        func popFloat() throws -> String {
            let (v, t) = try pop()
            guard t == .float else { throw fail("internal error: expected float, have \(t)") }
            let r = fresh("%i")
            emit("  \(r) = trunc i64 \(v) to i32")
            return r
        }
        func popDouble() throws -> String {
            let (v, t) = try pop()
            guard t == .double else { throw fail("internal error: expected double, have \(t)") }
            return v
        }
        func pushFloat(_ bits: String) {
            let e = fresh("%e")
            emit("  \(e) = zext i32 \(bits) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
            depth += 1
        }
        func pushDouble(_ bits: String) {
            emit("  store i64 \(bits), ptr \(slot(depth))")
            depth += 1
        }
        func asFloat(_ bits: String) -> String {
            let f = fresh("%fv")
            emit("  \(f) = bitcast i32 \(bits) to float")
            return f
        }
        func asDouble(_ bits: String) -> String {
            let d = fresh("%dv")
            emit("  \(d) = bitcast i64 \(bits) to double")
            return d
        }
        func floatBits(_ value: String) -> String {
            let b = fresh("%fb")
            emit("  \(b) = bitcast float \(value) to i32")
            return b
        }
        func doubleBits(_ value: String) -> String {
            let b = fresh("%db")
            emit("  \(b) = bitcast double \(value) to i64")
            return b
        }
        func pushInt(_ v: String) {
            let e = fresh("%e")
            emit("  \(e) = sext i32 \(v) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
            depth += 1
        }
        func pushLong(_ v: String) {
            emit("  store i64 \(v), ptr \(slot(depth))")
            depth += 1
        }
        func pushRef(_ v: String) {
            // Opaque reference bits.
            emit("  store i64 \(v), ptr \(slot(depth))")
            depth += 1
        }
        func pushPtr(_ v: String) {
            // Pointer SSA value, stored as i64 bits.
            let p = fresh("%p")
            emit("  \(p) = ptrtoint ptr \(v) to i64")
            emit("  store i64 \(p), ptr \(slot(depth))")
            depth += 1
        }
        func localType(_ i: Int) throws -> JvmType {
            guard i >= 0 && i < maxLocals else { throw fail("local \(i) out of bounds") }
            guard case .value(let t) = frame.locals[i] else {
                throw fail("internal error: unreadable local \(i)")
            }
            return t
        }
        func loadLocal(_ i: Int) throws -> (String, JvmType) {
            let t = try localType(i)
            let v = fresh("%lv")
            emit("  \(v) = load i64, ptr %l\(i)")
            return (v, t)
        }
        func storeLocal(_ i: Int, _ v: String) {
            emit("  store i64 \(v), ptr %l\(i)")
        }

        if insn.opcode != .return_,
            isDefaultedInitializer(owner: classFile.thisClass, name: method.name)
        {
            if case .branch(let target) = insn.operand {
                // Nothing was computed to test, and only values differ.
                emit("  br label %L\(target)")
                return
            }
            if insn.opcode == .athrow {
                // In a handler, and nothing above it can throw.
                emit("  unreachable")
                return
            }
            guard insn.opcode == .putstatic else { return }
            let value = try putsAssertionFlag(insn) ? 1 : 0
            emit("  store i64 \(value), ptr \(slot(depth - 1))")
        }
        if insn.offset == 0, drainsClearedReferences(owner: classFile.thisClass, name: method.name) {
            emitDrainClearedReferences()
        }
        if try emitMissingClass(insn: insn, depth: &depth) {
            frame.stack = Array(frame.stack.prefix(depth))
            return
        }
        switch insn.opcode {
        case .nop:
            break
        case .aconstNull:
            pushRef("0")
        case .iconstM1, .iconst0, .iconst1, .iconst2, .iconst3, .iconst4, .iconst5:
            let n = insn.opcode == .iconstM1 ? -1 : Int(insn.opcode.rawValue) - 0x03
            pushInt("\(n)")
        case .lconst0, .lconst1:
            pushLong(insn.opcode == .lconst0 ? "0" : "1")
        case .fconst0, .fconst1, .fconst2:
            // 0.0f, 1.0f, 2.0f as IEEE bits.
            let fbits = insn.opcode == .fconst0 ? 0 : insn.opcode == .fconst1 ? 1065353216 : 1073741824
            pushFloat("\(fbits)")
        case .dconst0:
            pushDouble("0")
        case .dconst1:
            pushDouble("4607182418800017408") // 1.0
        case .bipush, .sipush:
            guard case .immediate(let n) = insn.operand else { throw fail("internal error") }
            pushInt("\(n)")
        case .ldc, .ldcW:
            guard case .constantPool(let index) = insn.operand else { throw fail("internal error") }
            let entry = try poolEntry(index)
            switch entry {
            case .integer(let v): pushInt("\(v)")
            case .float(let v): pushFloat("\(Int32(bitPattern: v.bitPattern))")
            case .string(let stringIndex):
                let value = try utf8Bytes(at: stringIndex)
                pushPtr(emitLiteral(value))
            case .class(let nameIndex):
                let name = try utf8(at: nameIndex)
                if isUnusedLiteral(caller: classFile.thisClass, name: name) {
                    pushPtr("null")
                    break
                }
                if isUnimplementedClass(caller: classFile.thisClass, name: name) || isAbsentPool(name) {
                    emitUnimplementedJDKTrap(name, depth: &depth, offset: insn.offset)
                    break
                }
                guard let token = try emitClassToken(name) else {
                    if isNameOnlyClass(name) {
                        emitUnimplementedJDKTrap(name, depth: &depth, offset: insn.offset)
                        break
                    }
                    throw fail("class literals need reflection (unsupported): \(dotted(name))")
                }
                pushPtr(token)
            default: throw fail("ldc of \(entry.tagName) is not supported")
            }
        case .ldc2W:
            guard case .constantPool(let index) = insn.operand else { throw fail("internal error") }
            let entry = try poolEntry(index)
            switch entry {
            case .long(let v): pushLong("\(v)")
            case .double(let v): pushDouble("\(Int64(bitPattern: v.bitPattern))")
            default: throw fail("ldc2_w of \(entry.tagName) is not supported")
            }
        case .iload, .fload, .lload, .dload, .aload, .istore, .lstore, .fstore, .dstore, .astore, .ret, .iinc:
            guard case .localSlot(let i) = insn.operand, insn.opcode != .ret, insn.opcode != .iinc else {
                if insn.opcode == .ret { throw fail("subroutines (ret) are not supported") }
                // iinc handled below (shares the operand shape).
                if insn.opcode == .iinc {
                    guard case .increment(let s, let amount) = insn.operand else { throw fail("internal error") }
                    let (v, _) = try loadLocal(s)
                    let t = fresh("%t")
                    emit("  \(t) = trunc i64 \(v) to i32")
                    let a = fresh("%a")
                    emit("  \(a) = add i32 \(t), \(amount)")
                    let e = fresh("%e")
                    emit("  \(e) = sext i32 \(a) to i64")
                    storeLocal(s, e)
                    return
                }
                throw fail("internal error")
            }
            if insn.opcode == .iload || insn.opcode == .fload || insn.opcode == .lload
                || insn.opcode == .dload || insn.opcode == .aload
            {
                let (v, t) = try loadLocal(i)
                switch t {
                case .int:
                    let r = fresh("%t")
                    emit("  \(r) = trunc i64 \(v) to i32")
                    pushInt(r)
                case .long: pushLong(v)
                case .float:
                    let r = fresh("%t")
                    emit("  \(r) = trunc i64 \(v) to i32")
                    pushFloat(r)
                case .double: pushDouble(v)
                default: pushRef(v)
                }
            } else {
                // Stores.
                let (v, t) = try pop()
                switch (insn.opcode, t) {
                case (.istore, .int):
                    let r = fresh("%t")
                    emit("  \(r) = trunc i64 \(v) to i32")
                    let e = fresh("%e")
                    emit("  \(e) = sext i32 \(r) to i64")
                    storeLocal(i, e)
                case (.lstore, .long), (.dstore, .double): storeLocal(i, v)
                case (.fstore, .float):
                    let r = fresh("%t")
                    emit("  \(r) = trunc i64 \(v) to i32")
                    let e = fresh("%e")
                    emit("  \(e) = zext i32 \(r) to i64")
                    storeLocal(i, e)
                case (.astore, let r) where r.isReference: storeLocal(i, v)
                default: throw fail("internal error: store type mismatch")
                }
            }
        case .iload0, .iload1, .iload2, .iload3, .lload0, .lload1, .lload2, .lload3,
            .fload0, .fload1, .fload2, .fload3, .dload0, .dload1, .dload2, .dload3,
            .aload0, .aload1, .aload2, .aload3:
            let i = packedSlot(insn.opcode)
            let (v, t) = try loadLocal(i)
            switch t {
            case .int:
                let r = fresh("%t")
                emit("  \(r) = trunc i64 \(v) to i32")
                pushInt(r)
            case .long: pushLong(v)
            case .float:
                let r = fresh("%t")
                emit("  \(r) = trunc i64 \(v) to i32")
                pushFloat(r)
            case .double: pushDouble(v)
            default: pushRef(v)
            }
        case .istore0, .istore1, .istore2, .istore3, .lstore0, .lstore1, .lstore2, .lstore3,
            .fstore0, .fstore1, .fstore2, .fstore3, .dstore0, .dstore1, .dstore2, .dstore3,
            .astore0, .astore1, .astore2, .astore3:
            let i = packedSlot(insn.opcode)
            let (v, t) = try pop()
            switch (insn.opcode, t) {
            case (.istore0, .int), (.istore1, .int), (.istore2, .int), (.istore3, .int):
                let r = fresh("%t")
                emit("  \(r) = trunc i64 \(v) to i32")
                let e = fresh("%e")
                emit("  \(e) = sext i32 \(r) to i64")
                storeLocal(i, e)
            case (.lstore0, .long), (.lstore1, .long), (.lstore2, .long), (.lstore3, .long),
                (.dstore0, .double), (.dstore1, .double), (.dstore2, .double), (.dstore3, .double):
                storeLocal(i, v)
            case (.fstore0, .float), (.fstore1, .float), (.fstore2, .float), (.fstore3, .float):
                let r = fresh("%t")
                emit("  \(r) = trunc i64 \(v) to i32")
                let e = fresh("%e")
                emit("  \(e) = zext i32 \(r) to i64")
                storeLocal(i, e)
            case (.astore0, _), (.astore1, _), (.astore2, _), (.astore3, _):
                guard t.isReference else { throw fail("internal error: store type mismatch") }
                storeLocal(i, v)
            default: throw fail("internal error: store type mismatch")
            }
        case .pop:
            _ = try pop()
        case .pop2, .dup, .dupX1, .dupX2, .dup2, .dup2X1, .dup2X2, .swap:
            try emitStackOp(insn.opcode, frame: &frame, depth: &depth, offset: insn.offset)
        case .iadd, .isub, .imul, .idiv, .irem, .iand, .ior, .ixor, .ishl, .ishr, .iushr:
            let b = try popInt()
            let a = try popInt()
            if insn.opcode == .idiv || insn.opcode == .irem {
                try emitDiv(op: insn.opcode, a: a, b: b, is64: false, depth: depth, offset: offset)
                depth += 1
            } else {
                let llvmOp: String
                switch insn.opcode {
                case .iadd: llvmOp = "add"
                case .isub: llvmOp = "sub"
                case .imul: llvmOp = "mul"
                case .iand: llvmOp = "and"
                case .ior: llvmOp = "or"
                case .ixor: llvmOp = "xor"
                case .ishl: llvmOp = "shl"
                case .ishr: llvmOp = "ashr"
                case .iushr: llvmOp = "lshr"
                default: throw fail("internal error")
                }
                var bb = b
                if insn.opcode == .ishl || insn.opcode == .ishr || insn.opcode == .iushr {
                    let m = fresh("%m")
                    emit("  \(m) = and i32 \(b), 31")
                    bb = m
                }
                let r = fresh("%r")
                emit("  \(r) = \(llvmOp) i32 \(a), \(bb)")
                pushInt(r)
            }
        case .ladd, .lsub, .lmul, .ldiv, .lrem, .land, .lor, .lxor:
            let b = try popLong()
            let a = try popLong()
            if insn.opcode == .ldiv || insn.opcode == .lrem {
                try emitDiv(op: insn.opcode, a: a, b: b, is64: true, depth: depth, offset: offset)
                depth += 1
            } else {
                let llvmOp: String
                switch insn.opcode {
                case .ladd: llvmOp = "add"
                case .lsub: llvmOp = "sub"
                case .lmul: llvmOp = "mul"
                case .land: llvmOp = "and"
                case .lor: llvmOp = "or"
                case .lxor: llvmOp = "xor"
                default: throw fail("internal error")
                }
                let r = fresh("%r")
                emit("  \(r) = \(llvmOp) i64 \(a), \(b)")
                pushLong(r)
            }
        case .lshl, .lshr, .lushr:
            // JVMS: the shift count is an int, masked to 6 bits, not a long.
            let count = try popInt()
            let a = try popLong()
            let llvmOp: String
            switch insn.opcode {
            case .lshl: llvmOp = "shl"
            case .lshr: llvmOp = "ashr"
            case .lushr: llvmOp = "lshr"
            default: throw fail("internal error")
            }
            let wide = fresh("%w")
            emit("  \(wide) = sext i32 \(count) to i64")
            let m = fresh("%m")
            emit("  \(m) = and i64 \(wide), 63")
            let r = fresh("%r")
            emit("  \(r) = \(llvmOp) i64 \(a), \(m)")
            pushLong(r)
        case .fadd, .fsub, .fmul, .fdiv, .frem:
            let fb = asFloat(try popFloat())
            let fa = asFloat(try popFloat())
            let fr = fresh("%r")
            if insn.opcode == .frem {
                // `frem` is C's fmod, like the JVM's remainder. A call to fmod
                // is not the same: LLVM 21 takes its result for undefined
                // when it can be NaN.
                emit("  \(fr) = frem float \(fa), \(fb)")
            } else {
                let op: String
                switch insn.opcode {
                case .fadd: op = "fadd"
                case .fsub: op = "fsub"
                case .fmul: op = "fmul"
                case .fdiv: op = "fdiv"
                default: throw fail("internal error")
                }
                emit("  \(fr) = \(op) float \(fa), \(fb)")
            }
            pushFloat(floatBits(fr))
        case .dadd, .dsub, .dmul, .ddiv, .drem:
            let db = asDouble(try popDouble())
            let da = asDouble(try popDouble())
            let dr = fresh("%r")
            if insn.opcode == .drem {
                emit("  \(dr) = frem double \(da), \(db)")
            } else {
                let op: String
                switch insn.opcode {
                case .dadd: op = "fadd"
                case .dsub: op = "fsub"
                case .dmul: op = "fmul"
                case .ddiv: op = "fdiv"
                default: throw fail("internal error")
                }
                emit("  \(dr) = \(op) double \(da), \(db)")
            }
            pushDouble(doubleBits(dr))
        case .fneg:
            let fn = fresh("%r")
            emit("  \(fn) = fneg float \(asFloat(try popFloat()))")
            pushFloat(floatBits(fn))
        case .dneg:
            let dn = fresh("%r")
            emit("  \(dn) = fneg double \(asDouble(try popDouble()))")
            pushDouble(doubleBits(dn))
        case .i2f:
            let i2f = fresh("%r")
            emit("  \(i2f) = sitofp i32 \(try popInt()) to float")
            pushFloat(floatBits(i2f))
        case .l2f:
            let l2f = fresh("%r")
            emit("  \(l2f) = sitofp i64 \(try popLong()) to float")
            pushFloat(floatBits(l2f))
        case .i2d:
            let i2d = fresh("%r")
            emit("  \(i2d) = sitofp i32 \(try popInt()) to double")
            pushDouble(doubleBits(i2d))
        case .l2d:
            let l2d = fresh("%r")
            emit("  \(l2d) = sitofp i64 \(try popLong()) to double")
            pushDouble(doubleBits(l2d))
        case .f2d:
            let f2d = fresh("%r")
            emit("  \(f2d) = fpext float \(asFloat(try popFloat())) to double")
            pushDouble(doubleBits(f2d))
        case .d2f:
            let d2f = fresh("%r")
            emit("  \(d2f) = fptrunc double \(asDouble(try popDouble())) to float")
            pushFloat(floatBits(d2f))
        case .f2i:
            let f2i = fresh("%r")
            emit("  \(f2i) = call i32 @spacebound_f2i(i32 \(try popFloat()))")
            pushInt(f2i)
        case .f2l:
            let f2l = fresh("%r")
            emit("  \(f2l) = call i64 @spacebound_f2l(i32 \(try popFloat()))")
            pushLong(f2l)
        case .d2i:
            let d2i = fresh("%r")
            emit("  \(d2i) = call i32 @spacebound_d2i(i64 \(try popDouble()))")
            pushInt(d2i)
        case .d2l:
            let d2l = fresh("%r")
            emit("  \(d2l) = call i64 @spacebound_d2l(i64 \(try popDouble()))")
            pushLong(d2l)
        case .ineg:
            let a = try popInt()
            let r = fresh("%r")
            emit("  \(r) = sub i32 0, \(a)")
            pushInt(r)
        case .lneg:
            let a = try popLong()
            let r = fresh("%r")
            emit("  \(r) = sub i64 0, \(a)")
            pushLong(r)
        case .i2l:
            let a = try popInt()
            let r = fresh("%r")
            emit("  \(r) = sext i32 \(a) to i64")
            pushLong(r)
        case .l2i:
            let a = try popLong()
            let r = fresh("%r")
            emit("  \(r) = trunc i64 \(a) to i32")
            pushInt(r)
        case .i2b:
            let a = try popInt()
            let t = fresh("%t")
            emit("  \(t) = trunc i32 \(a) to i8")
            let r = fresh("%r")
            emit("  \(r) = sext i8 \(t) to i32")
            pushInt(r)
        case .i2c:
            let a = try popInt()
            let t = fresh("%t")
            emit("  \(t) = trunc i32 \(a) to i16")
            let r = fresh("%r")
            emit("  \(r) = zext i16 \(t) to i32")
            pushInt(r)
        case .i2s:
            let a = try popInt()
            let t = fresh("%t")
            emit("  \(t) = trunc i32 \(a) to i16")
            let r = fresh("%r")
            emit("  \(r) = sext i16 \(t) to i32")
            pushInt(r)
        case .lcmp:
            let b = try popLong()
            let a = try popLong()
            let c1 = fresh("%c")
            emit("  \(c1) = icmp slt i64 \(a), \(b)")
            let c2 = fresh("%c")
            emit("  \(c2) = icmp sgt i64 \(a), \(b)")
            let s1 = fresh("%s")
            emit("  \(s1) = select i1 \(c1), i32 -1, i32 0")
            let s2 = fresh("%s")
            emit("  \(s2) = select i1 \(c2), i32 1, i32 \(s1)")
            pushInt(s2)
        case .fcmpl, .fcmpg:
            let fb = asFloat(try popFloat())
            let fa = asFloat(try popFloat())
            let uno = fresh("%u")
            emit("  \(uno) = fcmp uno float \(fa), \(fb)")
            let lt = fresh("%lt")
            emit("  \(lt) = fcmp olt float \(fa), \(fb)")
            let gt = fresh("%gt")
            emit("  \(gt) = fcmp ogt float \(fa), \(fb)")
            // fcmpg returns 1 on NaN; fcmpl returns -1.
            let nanV = insn.opcode == .fcmpg ? "1" : "-1"
            let ns = fresh("%n")
            emit("  \(ns) = select i1 \(uno), i32 \(nanV), i32 0")
            let ls = fresh("%l")
            emit("  \(ls) = select i1 \(lt), i32 -1, i32 \(ns)")
            let gs = fresh("%g")
            emit("  \(gs) = select i1 \(gt), i32 1, i32 \(ls)")
            pushInt(gs)
        case .dcmpl, .dcmpg:
            let dbb = asDouble(try popDouble())
            let daa = asDouble(try popDouble())
            let duno = fresh("%u")
            emit("  \(duno) = fcmp uno double \(daa), \(dbb)")
            let dlt = fresh("%lt")
            emit("  \(dlt) = fcmp olt double \(daa), \(dbb)")
            let dgt = fresh("%gt")
            emit("  \(dgt) = fcmp ogt double \(daa), \(dbb)")
            let dnan = insn.opcode == .dcmpg ? "1" : "-1"
            let dns = fresh("%n")
            emit("  \(dns) = select i1 \(duno), i32 \(dnan), i32 0")
            let dls = fresh("%l")
            emit("  \(dls) = select i1 \(dlt), i32 -1, i32 \(dns)")
            let dgs = fresh("%g")
            emit("  \(dgs) = select i1 \(dgt), i32 1, i32 \(dls)")
            pushInt(dgs)
        case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle,
            .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple:
            let falseLabel = "L\(offset + insn.length)"
            let target = branchTarget(insn)
            if isSingleIntBranch(insn.opcode) {
                let a = try popInt()
                let pred: String
                switch insn.opcode {
                case .ifeq: pred = "eq"
                case .ifne: pred = "ne"
                case .iflt: pred = "slt"
                case .ifge: pred = "sge"
                case .ifgt: pred = "sgt"
                case .ifle: pred = "sle"
                default: throw fail("internal error")
                }
                let c = fresh("%c")
                emit("  \(c) = icmp \(pred) i32 \(a), 0")
                emit("  br i1 \(c), label %L\(target), label %\(falseLabel)")
            } else {
                let b = try popInt()
                let a = try popInt()
                let pred: String
                switch insn.opcode {
                case .ifIcmpeq: pred = "eq"
                case .ifIcmpne: pred = "ne"
                case .ifIcmplt: pred = "slt"
                case .ifIcmpge: pred = "sge"
                case .ifIcmpgt: pred = "sgt"
                case .ifIcmple: pred = "sle"
                default: throw fail("internal error")
                }
                let c = fresh("%c")
                emit("  \(c) = icmp \(pred) i32 \(a), \(b)")
                emit("  br i1 \(c), label %L\(target), label %\(falseLabel)")
            }
        case .ifAcmpeq, .ifAcmpne, .ifnull, .ifnonnull:
            // References are uniform i64 slots (null is 0), so reference
            // equality is a plain integer comparison.
            let falseLabel = "L\(offset + insn.length)"
            let target = branchTarget(insn)
            let pred: String
            switch insn.opcode {
            case .ifAcmpeq, .ifnull: pred = "eq"
            case .ifAcmpne, .ifnonnull: pred = "ne"
            default: throw fail("internal error")
            }
            let c = fresh("%c")
            switch insn.opcode {
            case .ifAcmpeq, .ifAcmpne:
                let (b, _) = try pop()
                let (a, _) = try pop()
                emit("  \(c) = icmp \(pred) i64 \(a), \(b)")
            default:
                let (a, _) = try pop()
                emit("  \(c) = icmp \(pred) i64 \(a), 0")
            }
            emit("  br i1 \(c), label %L\(target), label %\(falseLabel)")
        case .goto_, .gotoW:
            emit("  br label %L\(branchTarget(insn))")
        case .jsr, .jsrW:
            throw fail("subroutines (\(insn.opcode.mnemonic)) are not supported")
        case .tableswitch, .lookupswitch:
            let (v, _) = try pop()
            let t = fresh("%t")
            emit("  \(t) = trunc i64 \(v) to i32")
            var cases: [(Int, Int)] = []
            var defaultTarget = 0
            switch insn.operand {
            case .tableSwitch(let d, let low, _, let targets):
                defaultTarget = d
                for (i, target) in targets.enumerated() {
                    cases.append((low + i, target))
                }
            case .lookupSwitch(let d, let pairs):
                defaultTarget = d
                cases = pairs.map { ($0.match, $0.target) }
            default: throw fail("internal error")
            }
            let caseList = cases.map { "i32 \($0.0), label %L\($0.1)" }.joined(separator: " ")
            emit("  switch i32 \(t), label %L\(defaultTarget) [ \(caseList) ]")
        case .ireturn:
            let (v, _) = try pop()
            let r = fresh("%r")
            emit("  \(r) = trunc i64 \(v) to i32")
            let result = narrowed(r, to: String(method.descriptor.suffix(1)), before: offset)
            emitSyncMethodExit()
            emit("  call void @spacebound_pop_frame()")
            emit("  ret i32 \(result)")
        case .lreturn:
            let (v, _) = try pop()
            emitSyncMethodExit()
            emit("  call void @spacebound_pop_frame()")
            emit("  ret i64 \(v)")
        case .freturn:
            let frb = try popFloat()
            emitSyncMethodExit()
            emit("  call void @spacebound_pop_frame()")
            emit("  ret i32 \(frb)")
        case .dreturn:
            let drb = try popDouble()
            emitSyncMethodExit()
            emit("  call void @spacebound_pop_frame()")
            emit("  ret i64 \(drb)")
        case .areturn:
            let (v, _) = try pop()
            let obj = fresh("%o")
            emit("  \(obj) = inttoptr i64 \(v) to ptr")
            emitSyncMethodExit()
            emit("  call void @spacebound_pop_frame()")
            emit("  ret ptr \(obj)")
        case .return_:
            emitSyncMethodExit()
            emit("  call void @spacebound_pop_frame()")
            emit("  ret void")
        case .getstatic, .putstatic, .getfield, .putfield:
            try emitField(insn: insn, frame: &frame, depth: &depth)
        case .invokevirtual, .invokespecial, .invokestatic, .invokeinterface:
            try emitInvoke(insn: insn, frame: &frame, depth: &depth)
        case .invokedynamic:
            try emitInvokeDynamic(insn: insn, frame: &frame, depth: &depth)
        case .new_:
            try emitNew(insn: insn, depth: &depth)
        case .checkcast, .instanceof:
            try emitCheckCast(insn: insn, frame: &frame, depth: &depth)
        case .newarray, .anewarray:
            try emitNewArray(insn: insn, frame: &frame, depth: &depth)
        case .arraylength:
            try emitArrayLength(frame: &frame, depth: &depth, offset: offset)
        case .iaload, .laload, .faload, .daload, .aaload, .baload, .caload, .saload:
            try emitArrayLoad(opcode: insn.opcode, frame: &frame, depth: &depth, offset: offset)
        case .iastore, .lastore, .fastore, .dastore, .aastore, .bastore, .castore, .sastore:
            try emitArrayStore(opcode: insn.opcode, frame: &frame, depth: &depth, offset: offset)
        case .athrow:
            let (v, _) = try pop()
            let obj = try emitNullCheck(
                v, offset: offset,
                message: nullActionMessage(
                    at: offset, action: "Cannot throw exception", receiverFromTop: 0))
            emit("  call ptr @spacebound_throw_obj(ptr \(obj))")
            emitPendingCheck(at: offset, noreturn: true)
        case .monitorenter, .monitorexit:
            // Null monitors throw NPE inside the runtime; a set pending flag
            // after enter takes the method's pending path like any throw.
            let (mv, _) = try pop()
            if insn.opcode == .monitorenter {
                let mobj = try emitNullCheck(
                    mv, offset: offset,
                    message: nullActionMessage(
                        at: offset, action: "Cannot enter synchronized block", receiverFromTop: 0))
                emit("  call void @spacebound_monitor_enter(ptr \(mobj))")
                emitPendingCheck(at: offset)
            } else {
                let mobj = fresh("%mon")
                emit("  \(mobj) = inttoptr i64 \(mv) to ptr")
                emit("  call void @spacebound_monitor_exit(ptr \(mobj))")
            }
        case .wide:
            throw fail("internal error: wide should have been folded")
        case .multianewarray:
            try emitMultiNewArray(insn: insn, depth: &depth, offset: offset)
        }
        frame.stack = Array(frame.stack.prefix(depth))
    }

    // MARK: - invokedynamic

    /// `LambdaMetafactory.metafactory` lowers to a closure. String
    /// concatenation stays the recipe path below. Every other bootstrap
    /// fails as `unsupported invokedynamic bootstrap`.
    mutating func emitInvokeDynamic(insn: Instruction, frame _: inout Frame, depth: inout Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        guard case .invokeDynamic(let index) = insn.operand else { throw fail("internal error") }
        switch parseLambdaMetafactory(classFile: classFile, invokeDynamicIndex: index) {
        case .site(let site):
            // Lambdas and method/constructor references share this metafactory
            // lowering. The phase-5 LambdaHooks fixture matched the JVM.
            try emitLambda(site: site, at: insn.offset, depth: &depth)
            return
        case .invalid(let message):
            throw fail(message)
        case .notLambda:
            break
        }
        let entry = try poolEntry(index)
        guard case .invokeDynamic(let bootstrapIndex, let natIndex) = entry else {
            throw fail("internal error")
        }
        guard bootstrapIndex < classFile.bootstrapMethods.count else {
            throw fail("bad bootstrap index \(bootstrapIndex)")
        }
        let bootstrap = classFile.bootstrapMethods[bootstrapIndex]
        let bsmEntry = try poolEntry(bootstrap.methodHandleIndex)
        guard case .methodHandle(_, let bsmRefIndex) = bsmEntry,
            let bsmTarget = try? classFile.pool.entry(at: bsmRefIndex, source: source),
            case .methodref(let bsmOwner, let bsmNat) = bsmTarget
        else {
            throw fail("unsupported invokedynamic bootstrap")
        }
        let bsmOwnerName = try className(at: bsmOwner)
        let (bsmName, bsmDesc) = try nameAndType(at: bsmNat)
        if bsmOwnerName == "java/lang/runtime/SwitchBootstraps", bsmName == "typeSwitch" || bsmName == "enumSwitch" {
            // Type tests, guards, and record patterns (nested included)
            // lower through the runtime selector.
            try emitTypeSwitch(insn: insn, bootstrap: bootstrap, isEnum: bsmName == "enumSwitch", depth: &depth)
            return
        }
        if bsmOwnerName == "java/lang/runtime/ObjectMethods", bsmName == "bootstrap" {
            // Record equals/hashCode/toString lower field-by-field.
            try emitObjectMethodsIndy(insn: insn, bootstrap: bootstrap, natIndex: natIndex, depth: &depth)
            return
        }
        guard bsmOwnerName == "java/lang/invoke/StringConcatFactory" else {
            throw fail("unsupported invokedynamic bootstrap")
        }
        guard bsmDesc.hasSuffix(")Ljava/lang/invoke/CallSite;") else {
            throw fail("unsupported invokedynamic bootstrap")
        }
        let (_, indyDesc) = try nameAndType(at: natIndex)
        let parsed: ParsedMethodDescriptor
        do {
            parsed = try parseMethodDescriptor(indyDesc)
        } catch {
            throw fail("malformed invokedynamic descriptor `\(indyDesc)`")
        }
        guard bootstrap.argumentIndices.count >= 1 else {
            throw fail("bad StringConcatFactory bootstrap arguments")
        }
        let recipeEntry = try poolEntry(bootstrap.argumentIndices[0])
        guard case .string(let recipeIndex) = recipeEntry else {
            throw fail("StringConcatFactory recipe must be a string constant")
        }
        let recipe = try utf8(at: recipeIndex)
        // Constants: each bootstrap argument after the recipe must be a
        // string constant (fixture scope). Converted to strings up front.
        var constPtrs: [String] = []
        for argIndex in bootstrap.argumentIndices.dropFirst() {
            let constEntry = try poolEntry(argIndex)
            guard case .string(let stringIndex) = constEntry else {
                throw fail("non-string StringConcatFactory constants are not supported")
            }
            let value = try utf8Bytes(at: stringIndex)
            let (label, length) = stringConstant(value, prefix: ".conc")
            constPtrs.append(constPtr(label, length))
        }
        // Dynamic arguments in stack order.
        let kinds = concatKinds(descriptor: indyDesc)
        guard kinds.count == parsed.parameters.count else { throw fail("internal error") }
        var dynPtrsReversed: [String] = []
        for want in kinds.reversed() {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let raw = fresh("%a")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            switch want {
            case .int:
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_int(i32 \(t))")
                dynPtrsReversed.append(s)
            case .long:
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_long(i64 \(raw))")
                dynPtrsReversed.append(s)
            case .float:
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_float(i32 \(t))")
                dynPtrsReversed.append(s)
            case .double:
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_double(i64 \(raw))")
                dynPtrsReversed.append(s)
            case .boolean:
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                let b = fresh("%b")
                emit("  \(b) = and i32 \(t), 1")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_bool(i32 \(b))")
                dynPtrsReversed.append(s)
            case .char:
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_char(i32 \(t))")
                dynPtrsReversed.append(s)
            case .string:
                let p = fresh("%p")
                emit("  \(p) = inttoptr i64 \(raw) to ptr")
                dynPtrsReversed.append(p)
            case .object:
                let p = fresh("%p")
                emit("  \(p) = inttoptr i64 \(raw) to ptr")
                dynPtrsReversed.append(try emitValueOfObject(p, offset: insn.offset))
            }
        }
        let dynPtrs = dynPtrsReversed.reversed()
        syncLine(at: insn.offset)
        // Pack constants and arguments into pointer arrays for the runtime.
        let constArray: String
        if constPtrs.isEmpty {
            constArray = "null"
        } else {
            constArray = fresh("%ca")
            emit("  \(constArray) = alloca ptr, i32 \(constPtrs.count)")
            for (i, c) in constPtrs.enumerated() {
                let slot = fresh("%cs")
                emit("  \(slot) = getelementptr ptr, ptr \(constArray), i32 \(i)")
                emit("  store ptr \(c), ptr \(slot)")
            }
        }
        let argArray: String
        if dynPtrs.isEmpty {
            argArray = "null"
        } else {
            argArray = fresh("%aa")
            emit("  \(argArray) = alloca ptr, i32 \(dynPtrs.count)")
            for (i, a) in dynPtrs.enumerated() {
                let slot = fresh("%as")
                emit("  \(slot) = getelementptr ptr, ptr \(argArray), i32 \(i)")
                emit("  store ptr \(a), ptr \(slot)")
            }
        }
        // A zero byte ends the recipe, so a zero character is C0 80, as in a class file.
        let recipeBytes = recipe.utf8.flatMap { $0 == 0 ? [0xC0, 0x80] : [$0] }
        let (recipeLabel, recipeLength) = stringConstant(recipeBytes, prefix: ".recipe")
        let r = fresh("%r")
        emit("  \(r) = call ptr @spacebound_concat(ptr \(constPtr(recipeLabel, recipeLength)), ptr \(constArray), i32 \(constPtrs.count), ptr \(argArray), i32 \(dynPtrs.count))")
        pushPtr(r, depth: &depth)
        emitPendingCheck(at: insn.offset)
    }

    /// The enum constant of a label. `javac` writes it as constants that make an
    /// `EnumDesc`: `EnumDesc.of(ClassDesc.of(type), name)`.
    func enumLabel(at index: Int) -> (type: String, name: [UInt8])? {
        func call(at index: Int) -> (method: String, arguments: [Int])? {
            guard case .dynamic(let number, _)? = try? poolEntry(index), number < classFile.bootstrapMethods.count,
                case let bootstrap = classFile.bootstrapMethods[number],
                case .methodHandle(_, let maker)? = try? poolEntry(bootstrap.methodHandleIndex),
                memberName(at: maker) == "java/lang/invoke/ConstantBootstraps.invoke",
                let first = bootstrap.argumentIndices.first, case .methodHandle(_, let method)? = try? poolEntry(first),
                let name = memberName(at: method)
            else { return nil }
            return (name, Array(bootstrap.argumentIndices.dropFirst()))
        }
        func text(at index: Int) -> [UInt8]? {
            guard case .string(let text)? = try? poolEntry(index) else { return nil }
            return try? utf8Bytes(at: text)
        }
        guard let label = call(at: index), label.method == "java/lang/Enum$EnumDesc.of", label.arguments.count == 2,
            let type = call(at: label.arguments[0]), type.method == "java/lang/constant/ClassDesc.of",
            type.arguments.count == 1, let typeName = text(at: type.arguments[0]), let name = text(at: label.arguments[1])
        else { return nil }
        return (String(decoding: typeName, as: UTF8.self).replacingOccurrences(of: ".", with: "/"), name)
    }

    /// `owner.name` of the method of a method handle.
    func memberName(at index: Int) -> String? {
        let member: (owner: Int, nameAndType: Int)
        switch try? poolEntry(index) {
        case .methodref(let owner, let nat): member = (owner, nat)
        case .interfaceMethodref(let owner, let nat): member = (owner, nat)
        default: return nil
        }
        guard let owner = try? className(at: member.owner), let (name, _) = try? nameAndType(at: member.nameAndType)
        else { return nil }
        return owner + "." + name
    }

    /// The labels of `typeSwitch` and `enumSwitch`: a class, a text, a number,
    /// or an enum constant, which `enumSwitch` names alone.
    mutating func emitTypeSwitch(
        insn: Instruction, bootstrap: BootstrapMethod, isEnum: Bool, depth: inout Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        let start = try popIntSlot(depth: &depth)
        let obj = try popRefSlot(depth: &depth)
        var kinds = ""
        var values: [String] = []
        func classText(_ name: String) -> String {
            let (label, length) = stringConstant(name, prefix: ".tsw")
            return constPtr(label, length)
        }
        for argIndex in bootstrap.argumentIndices {
            switch try poolEntry(argIndex) {
            case .class(let name):
                kinds += "c"
                values += [classText(try utf8(at: name)), "null"]
            case .string(let text):
                kinds += isEnum ? "n" : "s"
                values += [emitLiteral(try utf8Bytes(at: text)), "null"]
            case .integer(let number):
                kinds += "i"
                values += ["inttoptr (i64 \(number) to ptr)", "null"]
            case .dynamic:
                guard let constant = enumLabel(at: argIndex) else { throw fail("unsupported label of a pattern switch") }
                kinds += "e"
                values += [classText(constant.type), emitLiteral(constant.name)]
            default: throw fail("unsupported label of a pattern switch")
            }
        }
        let labels = fresh("%tsa")
        emit("  \(labels) = alloca ptr, i32 \(max(values.count, 1))")
        for (i, value) in values.enumerated() {
            let place = fresh("%tss")
            emit("  \(place) = getelementptr ptr, ptr \(labels), i32 \(i)")
            emit("  store ptr \(value), ptr \(place)")
        }
        let (kindLabel, kindLength) = stringConstant(kinds, prefix: ".tsk")
        syncLine(at: insn.offset)
        let r = fresh("%tsr")
        emit(
            "  \(r) = call i32 @spacebound_type_switch(ptr \(obj), i32 \(start), ptr \(constPtr(kindLabel, kindLength)), ptr \(labels))"
        )
        pushIntValue(r, depth: &depth)
        emitPendingCheck(at: insn.offset)
    }

    /// `Class.getSimpleName` for a record class: its own InnerClasses entry
    /// names member and local classes exactly (`Outer$Inner` -> `Inner`,
    /// `Outer$1Local` -> `Local`); a top-level `A$B` has no entry and keeps
    /// its `$`. Anything unparseable falls back to the name after the
    /// package.
    func recordSimpleName(_ recordClass: String) -> String {
        let base = recordClass.split(separator: "/").last.map(String.init) ?? recordClass
        guard let recordFile = context.hierarchy.classes[recordClass],
            let attr = recordFile.attributes.first(where: { $0.name == "InnerClasses" })
        else { return base }
        let bytes = [UInt8](attr.data)
        guard bytes.count >= 2 else { return base }
        let count = Int(bytes[0]) << 8 | Int(bytes[1])
        var off = 2
        for _ in 0..<count {
            guard off + 8 <= bytes.count else { break }
            let innerIdx = Int(bytes[off]) << 8 | Int(bytes[off + 1])
            let nameIdx = Int(bytes[off + 4]) << 8 | Int(bytes[off + 5])
            off += 8
            guard innerIdx != 0, nameIdx != 0,
                let innerName = try? recordFile.pool.className(at: innerIdx, source: recordClass),
                innerName == recordClass,
                let simple = try? recordFile.pool.utf8(at: nameIdx, source: recordClass)
            else { continue }
            return simple
        }
        return base
    }

    mutating func emitObjectMethodsIndy(
        insn: Instruction, bootstrap: BootstrapMethod, natIndex: Int, depth: inout Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        let (indyName, _) = try nameAndType(at: natIndex)
        guard bootstrap.argumentIndices.count >= 2 else {
            throw fail("bad ObjectMethods bootstrap arguments")
        }
        let recordEntry = try poolEntry(bootstrap.argumentIndices[0])
        guard case .class(let recordIdx) = recordEntry else {
            throw fail("ObjectMethods record class must be a class literal")
        }
        let recordClass = try utf8(at: recordIdx)
        let simple = recordSimpleName(recordClass)
        let namesEntry = try poolEntry(bootstrap.argumentIndices[1])
        guard case .string(let namesIndex) = namesEntry else {
            throw fail("ObjectMethods field names must be a string constant")
        }
        let fieldNames = try utf8(at: namesIndex).split(separator: ";").map(String.init)
        struct FieldGetter { let owner: String; let name: String; let descriptor: String }
        var getters: [FieldGetter] = []
        for argIndex in bootstrap.argumentIndices.dropFirst(2) {
            let mhEntry = try poolEntry(argIndex)
            guard case .methodHandle(let kind, let refIndex) = mhEntry, kind == 1 else {
                throw fail("ObjectMethods getters must be REF_getField handles")
            }
            let refEntry = try poolEntry(refIndex)
            guard case .fieldref(let owner, let nat) = refEntry else {
                throw fail("malformed ObjectMethods field handle")
            }
            let ownerName = try className(at: owner)
            let (fname, fdesc) = try nameAndType(at: nat)
            getters.append(FieldGetter(owner: ownerName, name: fname, descriptor: fdesc))
        }
        let layout = try instanceLayout(of: recordClass, hierarchy: context.hierarchy, context: methodContext)
        syncLine(at: insn.offset)
        switch indyName {
        case "hashCode":
            // The receiver contributes nothing to the mix: result starts
            // at 0 and each component folds in as 31*result + hash (int
            // fields directly; refs dispatch virtually with null hashing
            // to 0, matching ObjectMethods, which seeds 0 and so differs
            // from Objects.hash on every input).
            let recv = try popRefSlot(depth: &depth)
            var hash = "0"
            for getter in getters {
                let key = "\(getter.name):\(getter.descriptor)"
                guard let field = layout.fields[key] else {
                    throw fail("ObjectMethods field \(getter.name) missing from layout")
                }
                let elt = fresh("%fh")
                emit("  \(elt) = getelementptr i8, ptr \(recv), i64 \(field.byteOffset)")
                if getter.descriptor == "I" {
                    let v = fresh("%fv")
                    emit("  \(v) = load i32, ptr \(elt)")
                    let h = fresh("%hn")
                    emit("  \(h) = mul i32 \(hash), 31")
                    let nx = fresh("%hx")
                    emit("  \(nx) = add i32 \(h), \(v)")
                    hash = nx
                } else {
                    let v = emitComponentObject(descriptor: getter.descriptor, field: field, address: elt)
                    let p = fresh("%ph")
                    emit("  \(p) = call i32 @spacebound_virtual_hash(ptr \(v))")
                    let h = fresh("%hn")
                    emit("  \(h) = mul i32 \(hash), 31")
                    let nx = fresh("%hx")
                    emit("  \(nx) = add i32 \(h), \(p)")
                    hash = nx
                }
            }
            pushIntValue(hash, depth: &depth)
        case "equals":
            let other = try popRefSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            let (classLabel, classLen) = stringConstant(recordClass, prefix: ".ome")
            var offsets: [Int] = []
            var kinds: [Int] = [] // 0=int 1=ref 2=long 3=float 4=double 5=byte 6=short
            for getter in getters {
                let key = "\(getter.name):\(getter.descriptor)"
                guard let field = layout.fields[key] else {
                    throw fail("ObjectMethods field \(getter.name) missing from layout")
                }
                offsets.append(field.byteOffset)
                switch getter.descriptor {
                case "J": kinds.append(2)
                case "F": kinds.append(3)
                case "D": kinds.append(4)
                case "I": kinds.append(0)
                case "Z", "B": kinds.append(5)
                case "C", "S": kinds.append(6)
                default: kinds.append(1)
                }
            }
            let offArr = fresh("%eqoff")
            emit("  \(offArr) = alloca i32, i32 \(offsets.count)")
            for (i, o) in offsets.enumerated() {
                let slotp = fresh("%eqos")
                emit("  \(slotp) = getelementptr i32, ptr \(offArr), i32 \(i)")
                emit("  store i32 \(o), ptr \(slotp)")
            }
            let kindArr = fresh("%eqk")
            emit("  \(kindArr) = alloca i32, i32 \(kinds.count)")
            for (i, k) in kinds.enumerated() {
                let slotp = fresh("%eqks")
                emit("  \(slotp) = getelementptr i32, ptr \(kindArr), i32 \(i)")
                emit("  store i32 \(k), ptr \(slotp)")
            }
            let r = fresh("%eqr")
            emit(
                "  \(r) = call i32 @spacebound_record_equals(ptr \(recv), ptr \(other), ptr \(constPtr(classLabel, classLen)), ptr \(offArr), ptr \(kindArr), i32 \(offsets.count))"
            )
            pushIntValue(r, depth: &depth)
        case "toString":
            let recv = try popRefSlot(depth: &depth)
            let sb = fresh("%sb")
            emit("  \(sb) = call ptr @spacebound_sb_new()")
            // sb_append_string takes a string object, not raw bytes: each
            // literal fragment is a literal like that of ldc.
            let nls = emitLiteral(Array(simple.utf8))
            emit("  call void @spacebound_sb_append_string(ptr \(sb), ptr \(nls))")
            let lbrs = emitLiteral(Array("[".utf8))
            emit("  call void @spacebound_sb_append_string(ptr \(sb), ptr \(lbrs))")
            for (i, getter) in getters.enumerated() {
                if i > 0 {
                    let coms = emitLiteral(Array(", ".utf8))
                    emit("  call void @spacebound_sb_append_string(ptr \(sb), ptr \(coms))")
                }
                let fname = i < fieldNames.count ? fieldNames[i] : getter.name
                let fls = emitLiteral(Array((fname + "=").utf8))
                emit("  call void @spacebound_sb_append_string(ptr \(sb), ptr \(fls))")
                let key = "\(getter.name):\(getter.descriptor)"
                guard let field = layout.fields[key] else {
                    throw fail("ObjectMethods field \(getter.name) missing from layout")
                }
                let elt = fresh("%te")
                emit("  \(elt) = getelementptr i8, ptr \(recv), i64 \(field.byteOffset)")
                if ["I", "S", "B"].contains(getter.descriptor) {
                    let v = fresh("%tv")
                    MemoryType(getter.descriptor).loadLines(into: v, from: elt).forEach { emit($0) }
                    emit("  call void @spacebound_sb_append_int(ptr \(sb), i32 \(v))")
                } else {
                    let v = emitComponentObject(descriptor: getter.descriptor, field: field, address: elt)
                    let s = try emitValueOfObject(v, offset: insn.offset)
                    emit("  call void @spacebound_sb_append_string(ptr \(sb), ptr \(s))")
                }
            }
            let rbrs = emitLiteral(Array("]".utf8))
            emit("  call void @spacebound_sb_append_string(ptr \(sb), ptr \(rbrs))")
            let out = fresh("%omt")
            emit("  \(out) = call ptr @spacebound_sb_tostring(ptr \(sb))")
            pushPtr(out, depth: &depth)
        default:
            throw fail("unsupported ObjectMethods indy \(indyName)")
        }
        emitPendingCheck(at: insn.offset)
    }

    /// A component of a record as an object. A primitive one has the hash code
    /// and the text of its wrapper.
    private mutating func emitComponentObject(descriptor: String, field: FieldLayout, address: String) -> String {
        let value = fresh("%cv")
        MemoryType(descriptor).loadLines(into: value, from: address).forEach { emit($0) }
        guard let kind = descriptor.first, let box = reflectBoxCall(kind: kind, value: value) else { return value }
        let object = fresh("%co")
        emit("  \(object) = \(box)")
        return object
    }

    enum ConcatKind {
        case int, long, float, double, boolean, char, string, object
    }

    /// Exact per-argument kinds from a method descriptor (JvmType erases
    /// boolean/char/byte/short to int, but concat needs the distinction).
    func concatKinds(descriptor: String) -> [ConcatKind] {
        var kinds: [ConcatKind] = []
        var chars = Array(descriptor.dropFirst())
        while let first = chars.first, first != ")" {
            chars.removeFirst()
            switch first {
            case "I": kinds.append(.int)
            case "J": kinds.append(.long)
            case "F": kinds.append(.float)
            case "D": kinds.append(.double)
            case "Z": kinds.append(.boolean)
            case "C": kinds.append(.char)
            case "B", "S": kinds.append(.int)
            case "L":
                var name = ""
                while let c = chars.first, c != ";" {
                    name.append(c)
                    chars.removeFirst()
                }
                if !chars.isEmpty { chars.removeFirst() }
                kinds.append(name == "java/lang/String" ? .string : .object)
            case "[":
                while chars.first == "[" { chars.removeFirst() }
                if chars.first == "L" {
                    while let c = chars.first, c != ";" {
                        chars.removeFirst()
                    }
                }
                if !chars.isEmpty { chars.removeFirst() }
                kinds.append(.object)
            default:
                kinds.append(.object)
            }
        }
        return kinds
    }

    // MARK: - pieces

    func packedSlot(_ opcode: Opcode) -> Int {
        switch opcode {
        case .iload0, .istore0, .fload0, .fstore0, .lload0, .lstore0,
            .dload0, .dstore0, .aload0, .astore0: return 0
        case .iload1, .istore1, .fload1, .fstore1, .lload1, .lstore1,
            .dload1, .dstore1, .aload1, .astore1: return 1
        case .iload2, .istore2, .fload2, .fstore2, .lload2, .lstore2,
            .dload2, .dstore2, .aload2, .astore2: return 2
        default: return 3
        }
    }

    func branchTarget(_ insn: Instruction) -> Int {
        if case .branch(let t) = insn.operand { return t }
        return -1
    }

    func branchesBackward(_ insn: Instruction) -> Bool {
        switch insn.operand {
        case .branch(let target): return target <= insn.offset
        case .tableSwitch(let defaultTarget, _, _, let targets):
            return defaultTarget <= insn.offset || targets.contains { $0 <= insn.offset }
        case .lookupSwitch(let defaultTarget, let pairs):
            return defaultTarget <= insn.offset || pairs.contains { $0.1 <= insn.offset }
        default: return false
        }
    }

    /// Lets a waiting collection stop this thread. Method entry and
    /// allocation poll inside the runtime; a loop that does neither needs
    /// this one. The load is atomic and volatile so no optimization level
    /// can hoist it out of the loop.
    mutating func emitCollectorPoll() {
        let stop = fresh("%gcs")
        let set = fresh("%gcn")
        let park = fresh("%GCPark")
        let resume = fresh("%GCGo")
        emit("  \(stop) = load atomic volatile i32, ptr @spacebound_gc_stop monotonic, align 4")
        emit("  \(set) = icmp ne i32 \(stop), 0")
        emit("  br i1 \(set), label \(park), label \(resume)")
        emit("\(String(park.dropFirst())):")
        emit("  call void @spacebound_gc_poll()")
        emit("  br label \(resume)")
        emit("\(String(resume.dropFirst())):")
    }

    func isTerminator(_ opcode: Opcode) -> Bool {
        switch opcode {
        case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle,
            .ifIcmpeq, .ifIcmpne, .ifIcmplt, .ifIcmpge, .ifIcmpgt, .ifIcmple,
            .ifAcmpeq, .ifAcmpne, .ifnull, .ifnonnull, .goto_, .gotoW, .jsr, .jsrW,
            .tableswitch, .lookupswitch,
            .ireturn, .lreturn, .freturn, .dreturn, .areturn, .return_, .athrow, .ret:
            return true
        default:
            return false
        }
    }

    func isSingleIntBranch(_ opcode: Opcode) -> Bool {
        switch opcode {
        case .ifeq, .ifne, .iflt, .ifge, .ifgt, .ifle: return true
        default: return false
        }
    }

    // MARK: - small types

    /// Cuts an int to a boolean, byte, char or short, which JVMS §6.5 asks of
    /// `ireturn`, `putfield` and `putstatic`. javac converts the value itself,
    /// so most of the time the instruction before shows that it fits.
    mutating func narrowed(_ value: String, to descriptor: String, before offset: Int) -> String {
        let result = fresh("%n")
        switch descriptor {
        case "Z":
            if isBoolean(before: offset) { return value }
            emit("  \(result) = and i32 \(value), 1")
        case "C":
            if producer(before: offset)?.opcode == .i2c { return value }
            emit("  \(result) = and i32 \(value), 65535")
        case "B", "S":
            if producer(before: offset)?.opcode == (descriptor == "B" ? .i2b : .i2s) { return value }
            let bits = descriptor == "B" ? 24 : 16
            let shifted = fresh("%sh")
            emit("  \(shifted) = shl i32 \(value), \(bits)")
            emit("  \(result) = ashr i32 \(shifted), \(bits)")
        default: return value
        }
        return result
    }

    /// The instruction before this one, unless a branch can come between them.
    private func producer(before offset: Int) -> Instruction? {
        guard analysis.entryFrames[offset] == nil else { return nil }
        var low = 0, high = code.instructions.count
        while low < high {
            let middle = (low + high) / 2
            if code.instructions[middle].offset < offset { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? code.instructions[low - 1] : nil
    }

    /// Whether the value on top of the stack is surely 0 or 1.
    private func isBoolean(before offset: Int) -> Bool {
        guard let insn = producer(before: offset) else { return false }
        switch insn.opcode {
        case .iconst0, .iconst1, .instanceof: return true
        case .invokevirtual, .invokespecial, .invokestatic, .invokeinterface:
            return invokeTarget(insn)?.2.hasSuffix(")Z") ?? false
        case .getfield, .getstatic:
            guard case .constantPool(let index) = insn.operand, let entry = try? poolEntry(index),
                case .fieldref(_, let nat) = entry, let (_, descriptor) = try? nameAndType(at: nat)
            else { return false }
            return descriptor == "Z"
        default: return false
        }
    }

    // MARK: - stack ops

    /// dup/pop/swap element moves on i64 slots. Forms follow JVMS §6.5;
    /// category-2 values occupy one i64 slot here, so forms collapse to
    /// plain slot shuffles validated against the dataflow types.
    mutating func emitStackOp(_ opcode: Opcode, frame: inout Frame, depth: inout Int, offset: Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        let stack = frame.stack
        func loadSlot(_ i: Int) -> String {
            let v = fresh("%v")
            emit("  \(v) = load i64, ptr \(slot(i))")
            return v
        }
        func storeSlot(_ i: Int, _ v: String) {
            emit("  store i64 \(v), ptr \(slot(i))")
        }
        switch opcode {
        case .pop:
            depth -= 1
        case .pop2:
            // A category-2 value is one i64 slot here, so pop2 of a long or
            // double discards that one slot. Two category-1 values take two.
            guard depth >= 1 else { throw fail("bad pop2") }
            if stack[depth - 1].isCategory2 {
                depth -= 1
            } else {
                guard depth >= 2, !stack[depth - 2].isCategory2 else { throw fail("bad pop2") }
                depth -= 2
            }
        case .dup, .dupX1, .dupX2, .dup2, .dup2X1, .dup2X2:
            guard let copy = StackCopy(opcode, stack: stack.prefix(depth)) else {
                throw fail("bad \(opcode.mnemonic)")
            }
            let first = depth - copy.copied - copy.skipped
            let skipped = (first ..< first + copy.skipped).map(loadSlot)
            let copied = (first + copy.skipped ..< depth).map(loadSlot)
            for (index, value) in (copied + skipped + copied).enumerated() {
                storeSlot(first + index, value)
            }
            depth += copy.copied
        case .swap:
            guard depth >= 2, !stack[depth - 1].isCategory2, !stack[depth - 2].isCategory2 else {
                throw fail("bad swap")
            }
            let a = loadSlot(depth - 1)
            let b = loadSlot(depth - 2)
            storeSlot(depth - 1, b)
            storeSlot(depth - 2, a)
        default:
            throw fail("internal error")
        }
    }

    // MARK: - fields

    /// Field access with lazy `<clinit>` guards for statics. `System.out` is
    /// an intrinsic marker (pushed as 0, consumed only by println).
    mutating func emitField(insn: Instruction, frame _: inout Frame, depth: inout Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        guard case .constantPool(let index) = insn.operand else { throw fail("internal error") }
        let entry = try poolEntry(index)
        guard case .fieldref(let ownerIndex, let natIndex) = entry else {
            throw fail("\(insn.opcode.mnemonic) of non-field constant")
        }
        var owner = try className(at: ownerIndex)
        let (fieldName, descriptor) = try nameAndType(at: natIndex)
        let isStatic = insn.opcode == .getstatic || insn.opcode == .putstatic
        if insn.opcode == .getstatic, let added = addedFields(owner: owner),
            case .found(let definer, _) = context.hierarchy.field(
                in: added, name: fieldName, descriptor: descriptor, isStatic: true)
        {
            owner = definer
        }
        if owner == "java/lang/System", isStatic, fieldName == "in", insn.opcode == .getstatic {
            // Without the JDK's classes no call can read it. This is not an object.
            emit("  store i64 2, ptr \(slot(depth))")
            depth += 1
            return
        }
        if owner == "java/lang/System", isStatic,
            fieldName == "out" || fieldName == "err"
        {
            if insn.opcode == .getstatic {
                pushPtr(standardStream(fieldName), depth: &depth)
                return
            }
            if fieldName == "out" {
                throw fail("System.out is only usable as a println receiver in phase 4")
            }
            throw fail("System.\(fieldName) is not writable")
        }
        if insn.opcode == .getstatic, owner == "sun/nio/cs/GB18030", fieldName == "IS_2000" {
            // A system property would have to ask for the older table.
            emit("  store i64 0, ptr \(slot(depth))")
            depth += 1
            return
        }
        if !isStatic, isClassValueField(owner: owner, name: fieldName) {
            try emitClassValueField(isStore: insn.opcode == .putfield, depth: &depth, offset: insn.offset)
            return
        }
        if !isStatic, isThreadLocalsField(owner: owner, name: fieldName) {
            try emitThreadLocalsField(
                name: fieldName, isStore: insn.opcode == .putfield, depth: &depth, offset: insn.offset)
            return
        }
        if insn.opcode == .getstatic, let separator = fileSeparator(owner: owner, field: fieldName) {
            if descriptor == "C" {
                emit("  store i64 \(separator.utf8.first!), ptr \(slot(depth))")
                depth += 1
                return
            }
            pushPtr(emitLiteral(Array(separator.utf8)), depth: &depth)
            return
        }
        let fieldType: JvmType
        do {
            fieldType = try parseFieldDescriptor(descriptor)
        } catch {
            throw fail("malformed field descriptor `\(descriptor)`")
        }
        if isStatic, fieldName == "TYPE", descriptor == "Ljava/lang/Class;", insn.opcode == .getstatic {
            let (label, len) = stringConstant(owner, prefix: ".typef")
            let r = fresh("%ptc")
            emit("  \(r) = call ptr @spacebound_wrapper_type_class(ptr \(constPtr(label, len)))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        // Every Boolean is one of the runtime's, also when the class is loaded.
        if isStatic, insn.opcode == .getstatic, owner == "java/lang/Boolean",
            descriptor == "Ljava/lang/Boolean;",
            fieldName == "TRUE" || fieldName == "FALSE"
        {
            let (nLabel, nLen) = stringConstant(fieldName, prefix: ".boolf")
            let r = fresh("%bc")
            emit(
                "  \(r) = call ptr @spacebound_boolean_constant(ptr \(constPtr(nLabel, nLen)))"
            )
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        let resolved = context.hierarchy.field(
            in: owner, name: fieldName, descriptor: descriptor, isStatic: isStatic)
        let definingClass: String
        switch resolved {
        case .found(let cls, _): definingClass = cls
        case .external:
            if isStatic, insn.opcode == .getstatic, owner == localeOwner,
                descriptor == "Ljava/util/Locale;", localeStatics.contains(fieldName)
            {
                let (nLabel, nLen) = stringConstant(fieldName, prefix: ".loc")
                let r = fresh("%loc")
                emit(
                    "  \(r) = call ptr @spacebound_locale_constant(ptr \(constPtr(nLabel, nLen)))"
                )
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if isStatic, insn.opcode == .getstatic, owner == localeOwner,
                localeCharStatics.contains(fieldName), fieldType == .int
            {
                let (nLabel, nLen) = stringConstant(fieldName, prefix: ".locc")
                let r = fresh("%lc")
                emit(
                    "  \(r) = call i32 @spacebound_locale_static_char(ptr \(constPtr(nLabel, nLen)))"
                )
                let e = fresh("%lce")
                emit("  \(e) = sext i32 \(r) to i64")
                emit("  store i64 \(e), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if isStatic, insn.opcode == .getstatic, owner == loggingLevelOwner,
                descriptor == "Ljava/util/logging/Level;",
                loggingLevelStatics.contains(fieldName)
            {
                let (nLabel, nLen) = stringConstant(fieldName, prefix: ".lvl")
                let r = fresh("%lvl")
                emit(
                    "  \(r) = call ptr @spacebound_level_constant(ptr \(constPtr(nLabel, nLen)))"
                )
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if isStatic, insn.opcode == .getstatic, owner == "java/util/Collections",
                unloadedCollectionsStatics.contains(fieldName)
            {
                let (fLabel, fLen) = stringConstant(fieldName, prefix: ".col")
                let r = fresh("%col")
                emit(
                    "  \(r) = call ptr @spacebound_collections_empty(ptr \(constPtr(fLabel, fLen)))"
                )
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if isStatic, insn.opcode == .getstatic, unloadedWrapperBinaries.contains(owner),
                fieldType == .int || fieldType == .long
            {
                let (oLabel, oLen) = stringConstant(owner, prefix: ".wro")
                let (fLabel, fLen) = stringConstant(fieldName, prefix: ".wrf")
                if fieldType == .long {
                    let r = fresh("%wgl")
                    emit(
                        "  \(r) = call i64 @spacebound_wrapper_getstatic_long(ptr \(constPtr(oLabel, oLen)), ptr \(constPtr(fLabel, fLen)))"
                    )
                    emit("  store i64 \(r), ptr \(slot(depth))")
                } else {
                    let r = fresh("%wgi")
                    emit(
                        "  \(r) = call i32 @spacebound_wrapper_getstatic_int(ptr \(constPtr(oLabel, oLen)), ptr \(constPtr(fLabel, fLen)))"
                    )
                    let e = fresh("%wge")
                    emit("  \(e) = sext i32 \(r) to i64")
                    emit("  store i64 \(e), ptr \(slot(depth))")
                }
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if isStatic, insn.opcode == .getstatic, fieldName != "TYPE",
                descriptor == "L\(owner);",
                unloadedEnumBinaries.contains(owner)
            {
                let (oLabel, oLen) = stringConstant(owner, prefix: ".enums")
                let (nLabel, nLen) = stringConstant(fieldName, prefix: ".enumc")
                let r = fresh("%ec")
                emit(
                    "  \(r) = call ptr @spacebound_enum_constant_str(ptr \(constPtr(oLabel, oLen)), ptr \(constPtr(nLabel, nLen)))"
                )
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if owner == unsafeOwner, fieldName.hasPrefix("ARRAY_"), fieldName.hasSuffix("_BASE_OFFSET") {
                pushIntValue("\(arrayHeaderSize)", depth: &depth)
                return
            }
            if owner == unsafeOwner, let scale = arrayScale(constant: fieldName) {
                pushIntValue("\(scale)", depth: &depth)
                return
            }
            if insn.opcode == .getstatic, let constant = networkConstant(owner: owner, name: fieldName) {
                if constant == "null" { pushPtr(constant, depth: &depth) } else { pushIntValue(constant, depth: &depth) }
                return
            }
            // Warns about boxing in spliterators, for the JDK's own tests.
            if owner == "java/util/Tripwire", fieldName == "ENABLED" {
                pushIntValue("0", depth: &depth)
                return
            }
            if insn.opcode == .getstatic || insn.opcode == .getfield,
                isUnimplementedClass(caller: classFile.thisClass, name: owner) || isNameOnlyClass(owner)
                    || isAbsentPool(owner)
            {
                if !isStatic { _ = try popRefSlot(depth: &depth) }
                emitUnimplementedJDKTrap(owner, depth: &depth, offset: insn.offset)
                return
            }
            if lacksMembers(owner) {
                try emitMissingField(insn: insn, owner: owner, name: fieldName, descriptor: descriptor, depth: &depth)
                return
            }
            throw fail("cannot access field of unloaded class \(owner)")
        }
        // Volatility lives on the defining class, so inherited volatile
        // fields stay atomic through subclass-typed receivers. Volatile
        // access compiles to sequentially-consistent atomics (see
        // `atomicLoadLine`/`atomicStoreLine`); every field is naturally
        // aligned, so the explicit `align` is always well-defined.
        let isVolatileField: Bool
        if let defining = context.hierarchy.classes[definingClass],
            let field = defining.fields.first(where: {
                $0.name == fieldName && $0.descriptor == descriptor
            })
        {
            isVolatileField = field.accessFlags & 0x0040 != 0
        } else {
            isVolatileField = false
        }
        let memory = MemoryType(descriptor)
        let llvmType = memory.stored
        let global = mangleField(className: definingClass, name: fieldName, descriptor: descriptor)
        if fieldGlobals[global] == nil {
            if definingClass == classFile.thisClass {
                var initializer = "0"
                if fieldType == .int || fieldType == .long || fieldType == .float || fieldType == .double {
                    if let constant = constantValue(of: definingClass, name: fieldName, descriptor: descriptor) {
                        initializer = constant
                    }
                }
                if llvmType == "ptr" {
                    initializer = "null"
                }
                fieldGlobals[global] = "@\(global) = global \(llvmType) \(initializer)"
                // String constants initialize at startup (constructors run
                // before main, like <clinit>).
                if llvmType == "ptr",
                    let string = constantStringBytes(of: definingClass, name: fieldName, descriptor: descriptor)
                {
                    if descriptor == "Ljava/lang/String;" {
                        stringStaticInits.append((global: global, value: string))
                    } else {
                        throw fail("constant \(fieldType) initializers are not supported")
                    }
                }
            } else {
                fieldGlobals[global] = "@\(global) = external global \(llvmType)"
            }
        }
        switch insn.opcode {
        case .getstatic:
            try emitGuard(for: definingClass, at: insn.offset)
            let v = fresh("%v")
            memory.loadLines(into: v, from: "@\(global)", isVolatile: isVolatileField).forEach { emit($0) }
            switch fieldType {
            case .int:
                let e = fresh("%e")
                emit("  \(e) = sext i32 \(v) to i64")
                emit("  store i64 \(e), ptr \(slot(depth))")
            case .float:
                let e = fresh("%e")
                emit("  \(e) = zext i32 \(v) to i64")
                emit("  store i64 \(e), ptr \(slot(depth))")
            case .long, .double:
                emit("  store i64 \(v), ptr \(slot(depth))")
            default:
                let p = fresh("%p")
                emit("  \(p) = ptrtoint \(llvmType) \(v) to i64")
                emit("  store i64 \(p), ptr \(slot(depth))")
            }
            depth += 1
        case .putstatic:
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let raw = fresh("%v")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            try emitGuard(for: definingClass, at: insn.offset)
            switch fieldType {
            case .int, .float:
                let cut = fresh("%t")
                emit("  \(cut) = trunc i64 \(raw) to i32")
                let t = platformConstant(owner: definingClass, name: fieldName)
                    ?? narrowed(cut, to: descriptor, before: insn.offset)
                memory.storeLines(t, to: "@\(global)", temporary: fresh("%s"), isVolatile: isVolatileField).forEach { emit($0) }
            case .long, .double:
                memory.storeLines(raw, to: "@\(global)", temporary: fresh("%s"), isVolatile: isVolatileField).forEach { emit($0) }
            default:
                let p = fresh("%p")
                emit("  \(p) = inttoptr i64 \(raw) to ptr")
                memory.storeLines(p, to: "@\(global)", temporary: fresh("%s"), isVolatile: isVolatileField).forEach { emit($0) }
            }
        case .getfield, .putfield:
            try emitInstanceField(
                insn: insn, owner: definingClass, name: fieldName, descriptor: descriptor,
                fieldType: fieldType, memory: memory, isVolatile: isVolatileField, depth: &depth)
        default:
            throw fail("internal error")
        }
    }

    /// What the JVM puts in the fields of `UnsafeConstants`, which have zeros in
    /// the class file. x86-64 and arm64 read a number from any address.
    private func platformConstant(owner: String, name: String) -> String? {
        guard owner == "jdk/internal/misc/UnsafeConstants" else { return nil }
        return ["ADDRESS_SIZE0": "8", "UNALIGNED_ACCESS": "1"][name]
    }

    /// Instance field access via the computed layout. Null receivers throw
    /// NullPointerException, matching the JVM.
    mutating func emitInstanceField(
        insn: Instruction, owner: String, name: String, descriptor: String,
        fieldType: JvmType, memory: MemoryType, isVolatile: Bool, depth: inout Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        let layout: [String: FieldLayout]
        do {
            layout = try instanceLayout(of: owner, hierarchy: context.hierarchy, context: methodContext).fields
        } catch {
            throw fail("cannot lay out \(dotted(owner))")
        }
        guard let field = layout["\(name):\(descriptor)"] else {
            throw fail("internal error: no layout for field")
        }
        if insn.opcode == .getfield {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let raw = fresh("%o")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            let recv = try emitNullCheck(
                raw, offset: insn.offset,
                message: nullActionMessage(
                    at: insn.offset, action: "Cannot read field \"\(name)\"", receiverFromTop: 0))
            let addr = fresh("%f")
            emit("  \(addr) = getelementptr i8, ptr \(recv), i64 \(field.byteOffset)")
            if fieldType == .int || fieldType == .float {
                let v = fresh("%v")
                memory.loadLines(into: v, from: addr, isVolatile: isVolatile).forEach { emit($0) }
                let e = fresh("%e")
                if fieldType == .float {
                    emit("  \(e) = zext i32 \(v) to i64")
                } else {
                    emit("  \(e) = sext i32 \(v) to i64")
                }
                emit("  store i64 \(e), ptr \(slot(depth))")
            } else if fieldType == .long || fieldType == .double {
                let v = fresh("%v")
                memory.loadLines(into: v, from: addr, isVolatile: isVolatile).forEach { emit($0) }
                emit("  store i64 \(v), ptr \(slot(depth))")
            } else {
                let v = fresh("%v")
                memory.loadLines(into: v, from: addr, isVolatile: isVolatile).forEach { emit($0) }
                let p = fresh("%p")
                emit("  \(p) = ptrtoint ptr \(v) to i64")
                emit("  store i64 \(p), ptr \(slot(depth))")
            }
            depth += 1
        } else {
            guard depth >= 2 else { throw fail("operand stack underflow") }
            depth -= 1
            let rawV = fresh("%v")
            emit("  \(rawV) = load i64, ptr \(slot(depth))")
            depth -= 1
            let rawO = fresh("%o")
            emit("  \(rawO) = load i64, ptr \(slot(depth))")
            let recv = try emitNullCheck(
                rawO, offset: insn.offset,
                message: nullActionMessage(
                    at: insn.offset, action: "Cannot assign field \"\(name)\"", receiverFromTop: 1))
            let addr = fresh("%f")
            emit("  \(addr) = getelementptr i8, ptr \(recv), i64 \(field.byteOffset)")
            if fieldType == .int || fieldType == .float {
                let cut = fresh("%t")
                emit("  \(cut) = trunc i64 \(rawV) to i32")
                let t = narrowed(cut, to: descriptor, before: insn.offset)
                memory.storeLines(t, to: addr, temporary: fresh("%s"), isVolatile: isVolatile).forEach { emit($0) }
            } else if fieldType == .long || fieldType == .double {
                memory.storeLines(rawV, to: addr, temporary: fresh("%s"), isVolatile: isVolatile).forEach { emit($0) }
            } else {
                let p = fresh("%p")
                emit("  \(p) = inttoptr i64 \(rawV) to ptr")
                memory.storeLines(p, to: addr, temporary: fresh("%s"), isVolatile: isVolatile).forEach { emit($0) }
                emitCard(at: addr)
            }
        }
    }

    func dotted(_ binary: String) -> String {
        binary.replacingOccurrences(of: "/", with: ".")
    }

    /// Null check on an i64 reference slot value: throws NullPointerException
    /// when null, otherwise returns an SSA ptr. Emits the handler-aware check
    /// (the throw path never falls through to `noreturn` here: after the
    /// check the value is known non-null and control continues).
    mutating func emitNullCheck(_ raw: String, offset: Int, message: String? = nil) throws -> String {
        let recv = fresh("%r")
        emit("  \(recv) = inttoptr i64 \(raw) to ptr")
        let isNull = fresh("%z")
        let trap = fresh("%NPE")
        let cont = fresh("%NC")
        emit("  \(isNull) = icmp eq ptr \(recv), null")
        emit("  br i1 \(isNull), label \(trap), label \(cont)")
        emit("\(String(trap.dropFirst())):")
        emitThrowBuiltin(className: "java/lang/NullPointerException", message: message, offset: offset)
        emit("\(String(cont.dropFirst())):")
        return recv
    }

    /// JVM helpful NPE text for a null invoke receiver.
    func invokeNullMessage(at offset: Int) -> String? {
        guard let index = code.instructions.firstIndex(where: { $0.offset == offset }) else {
            return nil
        }
        let insn = code.instructions[index]
        let owner: String
        let name: String
        let descriptor: String
        do {
            let entry: ConstantPoolEntry
            switch insn.operand {
            case .constantPool(let cp):
                entry = try poolEntry(cp)
            case .invokeInterface(let cp, _):
                entry = try poolEntry(cp)
            default:
                return nil
            }
            switch entry {
            case .methodref(let o, let n), .interfaceMethodref(let o, let n):
                owner = try className(at: o)
                (name, descriptor) = try nameAndType(at: n)
            default:
                return nil
            }
        } catch {
            return nil
        }
        if name == "<init>" || name == "<clinit>" {
            return nil
        }
        let prettyOwner = npeTypeName(owner)
        let signature = npeMethodSignature(name: name, descriptor: descriptor)
        let because = nullBecause(at: offset, receiverFromTop: parsedParameterCount(descriptor))
        return "Cannot invoke \"\(prettyOwner).\(signature)\"\(because)"
    }

    /// HotSpot prints `Object` and `String`, and the dotted name for every other type.
    func npeTypeName(_ owner: String) -> String {
        switch owner {
        case "java/lang/Object": return "Object"
        case "java/lang/String": return "String"
        default: return owner.replacingOccurrences(of: "/", with: ".")
        }
    }

    func npeMethodSignature(name: String, descriptor: String) -> String {
        var params: [String] = []
        var chars = Array(descriptor.dropFirst())
        while let first = chars.first, first != ")" {
            chars.removeFirst()
            var dims = 0
            var kind = first
            while kind == "[" {
                dims += 1
                guard let next = chars.first else { break }
                chars.removeFirst()
                kind = next
            }
            let base: String
            switch kind {
            case "I": base = "int"
            case "J": base = "long"
            case "F": base = "float"
            case "D": base = "double"
            case "Z": base = "boolean"
            case "C": base = "char"
            case "B": base = "byte"
            case "S": base = "short"
            case "V": base = "void"
            case "L":
                var cls = ""
                while let c = chars.first, c != ";" {
                    cls.append(c)
                    chars.removeFirst()
                }
                if !chars.isEmpty { chars.removeFirst() }
                base = npeTypeName(cls)
            default:
                base = String(kind)
            }
            params.append(base + String(repeating: "[]", count: dims))
        }
        return "\(name)(\(params.joined(separator: ", ")))"
    }

    func parsedParameterCount(_ descriptor: String) -> Int {
        (try? parseMethodDescriptor(descriptor).parameters.count) ?? 0
    }

    func arrayKind(_ opcode: Opcode) -> String {
        switch opcode {
        case .baload, .bastore: return "byte/boolean"
        case .caload, .castore: return "char"
        case .saload, .sastore: return "short"
        case .iaload, .iastore: return "int"
        case .laload, .lastore: return "long"
        case .faload, .fastore: return "float"
        case .daload, .dastore: return "double"
        default: return "object"
        }
    }

    /// Full helpful-NPE sentence, or nil when the bytecode is not an invoke.
    func nullActionMessage(at offset: Int, action: String, receiverFromTop: Int) -> String {
        "\(action)\(nullBecause(at: offset, receiverFromTop: receiverFromTop))"
    }

    /// HotSpot because-clause for the reference `receiverFromTop` slots below
    /// the top of the stack before `offset`.
    /// Empty where the JVM cannot tell what was null either.
    func nullBecause(at offset: Int, receiverFromTop: Int) -> String {
        guard let frame = analysis.frames[offset] else { return "" }
        let slot = frame.stack.count - 1 - receiverFromTop
        guard slot >= 0, let expr = nullExpression(slot: slot, before: offset, depth: 0)
        else { return "" }
        if expr.hasPrefix("the return value of ") {
            return " because \(expr) is null"
        }
        return " because \"\(expr)\" is null"
    }

    /// Expression text for one operand-stack slot, walking backward to its producer.
    func nullExpression(slot: Int, before offset: Int, depth: Int) -> String? {
        guard depth < 8, let index = code.instructions.firstIndex(where: { $0.offset == offset })
        else { return nil }
        var slot = slot
        var i = index - 1
        while i >= 0 {
            let insn = code.instructions[i]
            guard let pre = analysis.frames[insn.offset] else { return nil }
            let postCount: Int
            if i + 1 < code.instructions.count, let next = analysis.frames[code.instructions[i + 1].offset] {
                postCount = next.stack.count
            } else {
                return nil
            }
            if insn.opcode == .dup, slot == pre.stack.count, postCount == pre.stack.count + 1 {
                slot = pre.stack.count - 1
                i -= 1
                continue
            }
            if insn.opcode == .dup2, slot >= pre.stack.count, slot < postCount {
                slot -= postCount - pre.stack.count
                i -= 1
                continue
            }
            if insn.opcode == .checkcast, slot == postCount - 1, postCount == pre.stack.count {
                i -= 1
                continue
            }
            let pushes = stackPushes(insn)
            if pushes > 0 && slot >= postCount - pushes && slot < postCount {
                return describeProducer(insn, depth: depth)
            }
            if slot >= postCount {
                return nil
            }
            i -= 1
        }
        return nil
    }

    /// What the JVM calls a local variable that has no name in the class file.
    func localName(_ slot: Int) -> String {
        var next = method.accessFlags & 0x0008 != 0 ? 0 : 1
        for (index, type) in parsed.parameters.enumerated() {
            if next == slot { return "<parameter\(index + 1)>" }
            next += type.isCategory2 ? 2 : 1
        }
        return "<local\(slot)>"
    }

    func describeProducer(_ insn: Instruction, depth: Int) -> String? {
        switch insn.opcode {
        case .aload0: return localName(0)
        case .aload1: return localName(1)
        case .aload2: return localName(2)
        case .aload3: return localName(3)
        case .aload:
            if case .localSlot(let slot) = insn.operand { return localName(slot) }
            return nil
        case .aconstNull:
            return "null"
        case .getfield:
            guard case .constantPool(let cp) = insn.operand,
                let entry = try? poolEntry(cp),
                case .fieldref(_, let nat) = entry,
                let (field, _) = try? nameAndType(at: nat),
                let pre = analysis.frames[insn.offset]
            else { return nil }
            guard let recv = nullExpression(slot: pre.stack.count - 1, before: insn.offset, depth: depth + 1)
            else { return field }
            if recv.hasPrefix("the return value of ") { return field }
            return "\(recv).\(field)"
        case .getstatic:
            guard case .constantPool(let cp) = insn.operand,
                let entry = try? poolEntry(cp),
                case .fieldref(let ownerIndex, let nat) = entry,
                let owner = try? className(at: ownerIndex),
                let (field, _) = try? nameAndType(at: nat)
            else { return nil }
            return "\(owner.replacingOccurrences(of: "/", with: ".")).\(field)"
        case .invokevirtual, .invokespecial, .invokestatic, .invokeinterface:
            guard let (owner, name, descriptor) = invokeTarget(insn), name != "<init>" else { return nil }
            let pretty = npeTypeName(owner)
            let signature = npeMethodSignature(name: name, descriptor: descriptor)
            return "the return value of \"\(pretty).\(signature)\""
        case .aaload:
            guard let pre = analysis.frames[insn.offset], pre.stack.count >= 2 else { return nil }
            guard let array = nullExpression(slot: pre.stack.count - 2, before: insn.offset, depth: depth + 1),
                let index = describeIndex(slot: pre.stack.count - 1, before: insn.offset, depth: depth + 1)
            else { return nil }
            return "\(array)[\(index)]"
        default:
            return nil
        }
    }

    /// Index text for an array-element NPE, walking back to the index producer.
    func describeIndex(slot: Int, before offset: Int, depth: Int) -> String? {
        guard depth < 8, let index = code.instructions.firstIndex(where: { $0.offset == offset })
        else { return nil }
        var slot = slot
        var i = index - 1
        while i >= 0 {
            let insn = code.instructions[i]
            guard let pre = analysis.frames[insn.offset] else { return nil }
            let postCount: Int
            if i + 1 < code.instructions.count, let next = analysis.frames[code.instructions[i + 1].offset] {
                postCount = next.stack.count
            } else {
                return nil
            }
            if insn.opcode == .dup, slot == pre.stack.count, postCount == pre.stack.count + 1 {
                slot = pre.stack.count - 1
                i -= 1
                continue
            }
            if insn.opcode == .dup2, slot >= pre.stack.count, slot < postCount {
                slot -= postCount - pre.stack.count
                i -= 1
                continue
            }
            let pushes = stackPushes(insn)
            if pushes > 0 && slot >= postCount - pushes && slot < postCount {
                switch insn.opcode {
                case .iconstM1: return "-1"
                case .iconst0: return "0"
                case .iconst1: return "1"
                case .iconst2: return "2"
                case .iconst3: return "3"
                case .iconst4: return "4"
                case .iconst5: return "5"
                case .bipush, .sipush:
                    if case .immediate(let n) = insn.operand { return "\(n)" }
                    return nil
                case .iload0: return localName(0)
                case .iload1: return localName(1)
                case .iload2: return localName(2)
                case .iload3: return localName(3)
                case .iload:
                    if case .localSlot(let local) = insn.operand { return localName(local) }
                    return nil
                case .ldc, .ldcW:
                    guard case .constantPool(let cp) = insn.operand,
                        let entry = try? poolEntry(cp), case .integer(let v) = entry
                    else { return nil }
                    return "\(v)"
                default:
                    return nil
                }
            }
            if slot >= postCount {
                return nil
            }
            i -= 1
        }
        return nil
    }

    /// Values pushed by one instruction. Category-2 values occupy one analysis slot.
    func stackPushes(_ insn: Instruction) -> Int {
        switch insn.opcode {
        case .aconstNull, .iconstM1, .iconst0, .iconst1, .iconst2, .iconst3, .iconst4, .iconst5,
            .lconst0, .lconst1, .fconst0, .fconst1, .fconst2, .dconst0, .dconst1,
            .bipush, .sipush, .ldc, .ldcW, .ldc2W,
            .iload, .lload, .fload, .dload, .aload,
            .iload0, .iload1, .iload2, .iload3, .lload0, .lload1, .lload2, .lload3,
            .fload0, .fload1, .fload2, .fload3, .dload0, .dload1, .dload2, .dload3,
            .aload0, .aload1, .aload2, .aload3,
            .iaload, .laload, .faload, .daload, .aaload, .baload, .caload, .saload,
            .dup, .dupX1, .dupX2, .dup2, .dup2X1, .dup2X2,
            .iadd, .ladd, .fadd, .dadd, .isub, .lsub, .fsub, .dsub,
            .imul, .lmul, .fmul, .dmul, .idiv, .ldiv, .fdiv, .ddiv, .irem, .lrem, .frem, .drem,
            .ineg, .lneg, .fneg, .dneg, .ishl, .lshl, .ishr, .lshr, .iushr, .lushr,
            .iand, .land, .ior, .lor, .ixor, .lxor, .iinc,
            .i2l, .i2f, .i2d, .l2i, .l2f, .l2d, .f2i, .f2l, .f2d, .d2i, .d2l, .d2f,
            .i2b, .i2c, .i2s, .lcmp, .fcmpl, .fcmpg, .dcmpl, .dcmpg,
            .getstatic, .getfield, .new_, .newarray, .anewarray, .arraylength,
            .instanceof, .multianewarray:
            return 1
        case .invokevirtual, .invokespecial, .invokestatic, .invokeinterface, .invokedynamic:
            if let (_, _, descriptor) = invokeTarget(insn) ?? dynamicTarget(insn) {
                return descriptor.hasSuffix(")V") ? 0 : 1
            }
            return 0
        default:
            return 0
        }
    }

    func dynamicTarget(_ insn: Instruction) -> (String, String, String)? {
        guard insn.opcode == .invokedynamic, case .invokeDynamic(let cp) = insn.operand,
            let entry = try? poolEntry(cp), case .invokeDynamic(_, let nat) = entry,
            let (name, descriptor) = try? nameAndType(at: nat)
        else { return nil }
        return ("", name, descriptor)
    }

    func invokeTarget(_ insn: Instruction) -> (String, String, String)? {
        let entry: ConstantPoolEntry
        do {
            switch insn.operand {
            case .constantPool(let cp):
                entry = try poolEntry(cp)
            case .invokeInterface(let cp, _):
                entry = try poolEntry(cp)
            default:
                return nil
            }
            switch entry {
            case .methodref(let o, let n), .interfaceMethodref(let o, let n):
                return (try className(at: o), try nameAndType(at: n).0, try nameAndType(at: n).1)
            default:
                return nil
            }
        } catch {
            return nil
        }
    }

    func javaMethodSignature(name: String, descriptor: String) -> String {
        var params: [String] = []
        var chars = Array(descriptor.dropFirst())
        while let first = chars.first, first != ")" {
            chars.removeFirst()
            var prefix = ""
            var kind = first
            while kind == "[" {
                prefix += "[]"
                guard let next = chars.first else { break }
                chars.removeFirst()
                kind = next
            }
            let base: String
            switch kind {
            case "I": base = "int"
            case "J": base = "long"
            case "F": base = "float"
            case "D": base = "double"
            case "Z": base = "boolean"
            case "C": base = "char"
            case "B": base = "byte"
            case "S": base = "short"
            case "V": base = "void"
            case "L":
                var cls = ""
                while let c = chars.first, c != ";" {
                    cls.append(c)
                    chars.removeFirst()
                }
                if !chars.isEmpty { chars.removeFirst() }
                base = cls.replacingOccurrences(of: "/", with: ".")
            default:
                base = String(kind)
            }
            params.append(base + prefix)
        }
        return "\(name)(\(params.joined(separator: ", ")))"
    }

    func className(at index: Int) throws -> String {
        do {
            return try classFile.pool.className(at: index, source: source)
        } catch let error as ClassFileError {
            throw fail(error.message, at: nil)
        }
    }

    func utf8(at index: Int) throws -> String {
        do {
            return try classFile.pool.utf8(at: index, source: source)
        } catch let error as ClassFileError {
            throw fail(error.message, at: nil)
        }
    }

    func utf8Bytes(at index: Int) throws -> [UInt8] {
        do {
            return try classFile.pool.utf8Bytes(at: index, source: source)
        } catch let error as ClassFileError {
            throw fail(error.message, at: nil)
        }
    }

    func nameAndType(at index: Int) throws -> (String, String) {
        do {
            return try classFile.pool.nameAndType(at: index, source: source)
        } catch let error as ClassFileError {
            throw fail(error.message, at: nil)
        }
    }

    /// Descriptor of the next `String.<init>` after `offset`. `new String`
    /// is legal only when `emitNew` lists that constructor.
    func nextStringInitDescriptor(after offset: Int) throws -> String? {
        for insn in code.instructions where insn.offset > offset && insn.opcode == .invokespecial {
            guard case .constantPool(let index) = insn.operand else { continue }
            let entry = try poolEntry(index)
            guard case .methodref(let ownerIndex, let natIndex) = entry else { continue }
            let owner = try className(at: ownerIndex)
            guard owner == "java/lang/String" else { continue }
            let (name, descriptor) = try nameAndType(at: natIndex)
            guard name == "<init>" else { continue }
            return descriptor
        }
        return nil
    }

    /// `new String` pushes a dummy. The constructor replaces every object
    /// local and live stack slot that still holds it.
    mutating func replaceUninitializedString(
        _ dummy: String, with real: String, depth: Int, at offset: Int
    ) throws {
        guard let frame = analysis.frames[offset] else {
            throw fail("internal error: no frame for String.<init>", at: offset)
        }
        let fromBits = fresh("%fb")
        let toBits = fresh("%tb")
        emit("  \(fromBits) = ptrtoint ptr \(dummy) to i64")
        emit("  \(toBits) = ptrtoint ptr \(real) to i64")
        var allocas: [String] = []
        for (index, local) in frame.locals.enumerated() {
            if case .value(.object) = local {
                allocas.append("%l\(index)")
            }
        }
        for index in 0 ..< depth {
            allocas.append(slot(index))
        }
        for alloca in allocas {
            let cur = fresh("%cur")
            let eq = fresh("%eq")
            let next = fresh("%nx")
            emit("  \(cur) = load i64, ptr \(alloca)")
            emit("  \(eq) = icmp eq i64 \(cur), \(fromBits)")
            emit("  \(next) = select i1 \(eq), i64 \(toBits), i64 \(cur)")
            emit("  store i64 \(next), ptr \(alloca)")
        }
    }

    /// String `ConstantValue` payload for a static field, if present.
    func constantStringBytes(of cls: String, name: String, descriptor: String) -> [UInt8]? {
        guard cls == classFile.thisClass else { return nil }
        guard let field = classFile.fields.first(where: { $0.name == name && $0.descriptor == descriptor }) else {
            return nil
        }
        for attribute in field.attributes where attribute.name == "ConstantValue" {
            let bytes = [UInt8](attribute.data)
            guard bytes.count == 2 else { continue }
            let index = (Int(bytes[0]) << 8) | Int(bytes[1])
            guard let entry = try? classFile.pool.entry(at: index, source: source) else { continue }
            if case .string(let stringIndex) = entry,
                let value = try? classFile.pool.utf8Bytes(at: stringIndex, source: source)
            {
                return value
            }
        }
        return nil
    }

    /// `ConstantValue` attribute payload for a static field, if present.
    func constantValue(of cls: String, name: String, descriptor: String) -> String? {
        guard cls == classFile.thisClass else { return nil }
        guard let field = classFile.fields.first(where: { $0.name == name && $0.descriptor == descriptor }) else {
            return nil
        }
        for attribute in field.attributes where attribute.name == "ConstantValue" {
            let bytes = [UInt8](attribute.data)
            guard bytes.count == 2 else { continue }
            let index = (Int(bytes[0]) << 8) | Int(bytes[1])
            guard let entry = try? classFile.pool.entry(at: index, source: source) else { continue }
            switch entry {
            case .integer(let v): if descriptor == "I" { return "\(v)" }
            case .long(let v): if descriptor == "J" { return "\(v)" }
            case .float(let v): if descriptor == "F" { return "\(Int32(bitPattern: v.bitPattern))" }
            case .double(let v): if descriptor == "D" { return "\(Int64(bitPattern: v.bitPattern))" }
            default: continue
            }
        }
        return nil
    }

    /// Lazy initialization of `cls` for a static use or `new`. Calls the
    /// guard of the nearest class on its superclass chain with a
    /// `<clinit>`; that guard initializes its own superclasses first.
    mutating func emitGuard(for target: String, at offset: Int) throws {
        guard let cls = initGuardClass(for: target, context: context) else { return }
        let guardName = mangleGuard(className: cls)
        if cls != classFile.thisClass {
            declares.insert("declare void @\(guardName)()")
        }
        syncLine(at: offset)
        emit("  call void @\(guardName)()")
        emitPendingCheck(at: offset)
    }

    // MARK: - calls

    /// The class whose name says whether the runtime has a method. A call can
    /// name a subclass of the class that declares it.
    func hookOwner(of opcode: Opcode, owner: String, name: String, descriptor: String) -> String {
        let isStatic = opcode == .invokestatic
        let isSpecial = opcode == .invokespecial
        if isStatic || isSpecial, name != "<init>",
            case .found(let declaring, _) = context.hierarchy.method(
                in: owner, name: name, descriptor: descriptor, kind: isStatic ? .static : .special),
            declaring != owner,
            isIntrinsic(
                owner: declaring, name: name, descriptor: descriptor, isStatic: isStatic,
                isLoaded: hasJDKVersion(declaring))
        {
            return declaring
        }
        return isStatic ? owner : runtimeOwner(
            owner: owner, name: name, descriptor: descriptor, isSpecial: isSpecial, hierarchy: context.hierarchy)
    }

    mutating func emitInvoke(insn: Instruction, frame: inout Frame, depth: inout Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        let isStatic = insn.opcode == .invokestatic
        let entry: ConstantPoolEntry
        switch insn.operand {
        case .constantPool(let index):
            entry = try poolEntry(index)
        case .invokeInterface(let index, _):
            entry = try poolEntry(index)
        default:
            throw fail("internal error")
        }
        var owner: String
        let name: String
        let descriptor: String
        switch entry {
        case .methodref(let o, let n), .interfaceMethodref(let o, let n):
            owner = try className(at: o)
            (name, descriptor) = try nameAndType(at: n)
        default:
            throw fail("\(insn.opcode.mnemonic) of non-method constant")
        }
        let parsed: ParsedMethodDescriptor
        do {
            parsed = try parseMethodDescriptor(descriptor)
        } catch {
            throw fail("malformed method descriptor `\(descriptor)`")
        }
        if let message = betaSubsetInvokeRejection(owner: owner, name: name) {
            throw fail(message)
        }
        if context.recordsCoverage {
            // A call that the runtime answers has no compiled method to report it.
            let target = hookOwner(of: insn.opcode, owner: owner, name: name, descriptor: descriptor)
            if isIntrinsic(
                owner: target, name: name, descriptor: descriptor, isStatic: isStatic, isLoaded: hasJDKVersion(target))
            {
                emitCoverage(kind: "runtime", owner: target, name: name, descriptor: descriptor)
            }
        }
        // A constant format string never takes this edge. Throw instead of
        // compiling the callee. This runs before the intrinsic short-circuit
        // so a suppressed `lineSeparator` does not execute either.
        if let conversion = context.deadInvokes.conversion(
            caller: MethodRef(
                className: methodContext.className, name: methodContext.methodName,
                descriptor: methodContext.descriptor),
            owner: owner, name: name, descriptor: descriptor)
        {
            emitSuppressedFormatArm(
                insn: insn, conversion: conversion, parsed: parsed,
                isStatic: isStatic, depth: depth)
            return
        }
        try emitStandardStreamObjects(
            parameters: parsed.parameters, owner: isStatic ? nil : owner, stack: frame.stack, depth: depth,
            offset: insn.offset)
        if !isStatic {
            owner = context.hierarchy.threadMethodOwner(
                owner, name: name, descriptor: descriptor,
                kind: insn.opcode == .invokespecial ? .special : .virtual)
        }
        // Intrinsics first (JDK methods with runtime implementations).
        let hookOwner = self.hookOwner(of: insn.opcode, owner: owner, name: name, descriptor: descriptor)
        if insn.opcode == .invokevirtual, hookOwner == threadOwner,
            isOverriddenThreadMethod(name: name, descriptor: descriptor, hierarchy: context.hierarchy)
        {
            try emitThreadCall(insn: insn, name: name, descriptor: descriptor, parsed: parsed, depth: &depth)
            return
        }
        // A class that extends one of these can have its own.
        if insn.opcode == .invokevirtual, isRuntimeAtomic(hookOwner), name == "toString", parsed.parameters.isEmpty {
            try emitObjectDynamicDispatch(
                name: name, descriptor: descriptor, parsed: parsed, depth: &depth, offset: insn.offset)
            return
        }
        // The runtime knows strings and builders. When the image has another
        // class with this method, the receiver decides.
        if insn.opcode == .invokeinterface,
            owner == "java/lang/CharSequence" || owner == "java/lang/Appendable",
            name != "getClass",
            vtableIndex(of: name, descriptor: descriptor, in: context) != nil
        {
            // A method that the runtime does not have for them does not ask
            // the receiver: it reads any text the same way.
            if builtinReceiverFunction(name: name, descriptor: descriptor) == nil,
                try emitAddedMethod(insn: insn, owner: owner, name: name, descriptor: descriptor, depth: &depth)
            { return }
            try emitVirtualCall(
                insn: insn, owner: owner, name: name, descriptor: descriptor, parsed: parsed, depth: &depth)
            return
        }
        if let action = privilegedAction(
            caller: classFile.thisClass, owner: owner, name: name, descriptor: descriptor)
        {
            let run = "()Ljava/lang/Object;"
            try emitVirtualCall(
                insn: insn, owner: action, name: "run", descriptor: run,
                parsed: try parseMethodDescriptor(run), depth: &depth)
            return
        }
        if owner == forkJoinPool, name == "managedBlock", !context.hierarchy.isLoaded(forkJoinPool) {
            try emitManagedBlock(depth: &depth, offset: insn.offset)
            return
        }
        if isPoolCounterLookup(caller: classFile.thisClass, owner: owner, name: name) {
            try emitPoolCounterLookup(name: name, parsed: parsed, depth: &depth, offset: insn.offset)
            return
        }
        if owner == printStreamClass, insn.opcode == .invokevirtual, hasJDKVersion(owner),
            classFile.thisClass != owner
        {
            try emitPrintStreamCall(insn: insn, name: name, descriptor: descriptor, parsed: parsed, depth: &depth)
            return
        }
        if owner == "java/net/URL", name == "lookupViaProviders" {
            try emitURLHandler(depth: &depth, offset: insn.offset)
            return
        }
        if isMethodHandleCall(owner: owner, name: name) {
            try emitMethodHandleCall(
                name: name, descriptor: descriptor, parsed: parsed, depth: &depth, offset: insn.offset)
            return
        }
        if isVarHandleHook(
            owner: owner, name: name, isStatic: isStatic, isLoaded: context.hierarchy.isLoaded(owner)) {
            try emitVarHandleHook(
                name: name, descriptor: descriptor, parsed: parsed, depth: &depth, offset: insn.offset)
            return
        }
        if isSystemMap(owner: owner, name: name, descriptor: descriptor) {
            try emitSystemMap(isEnvironment: name == "getenv", depth: &depth, offset: insn.offset)
            return
        }
        if name == "<init>", isIgnoredObject(caller: classFile.thisClass, name: owner) {
            for _ in 0...parsed.parameters.count { _ = try popSlot(depth: &depth) }
            return
        }
        if let lookup = ResourceLookup(caller: classFile.thisClass, owner: owner, name: name) {
            try emitResourceLookup(lookup, isStatic: isStatic, depth: &depth, offset: insn.offset)
            return
        }
        if let made = madeObject(caller: classFile.thisClass, owner: owner, name: name) {
            try emitMadeObject(made, parsed: parsed, isStatic: isStatic, depth: &depth, offset: insn.offset)
            return
        }
        if callerFunction(caller: classFile.thisClass, owner: owner, name: name, descriptor: descriptor) != nil
            || isGroupSizeQuestion(caller: classFile.thisClass, owner: owner, name: name)
        {
            try emitPlatformHook(
                owner: owner, name: name, descriptor: descriptor, parsed: parsed, isStatic: isStatic,
                depth: &depth, offset: insn.offset)
            return
        }
        if isIntrinsic(
            owner: hookOwner, name: name, descriptor: descriptor, isStatic: isStatic,
            isLoaded: hasJDKVersion(hookOwner))
        {
            try emitIntrinsic(
                insn: insn, owner: hookOwner, name: name, descriptor: descriptor,
                parsed: parsed, depth: &depth)
            return
        }
        let addedOwner = isTraceMethod(name: name, descriptor: descriptor)
            ? context.hierarchy.threadMethodOwner(
                owner, name: name, descriptor: descriptor, kind: insn.opcode == .invokespecial ? .special : .virtual)
            : owner
        if try emitAddedMethod(insn: insn, owner: addedOwner, name: name, descriptor: descriptor, depth: &depth) { return }
        // Its object is null, which must not look like a mistake of the program.
        if owner == javaLangAccess || owner == javaLangRefAccess, insn.opcode == .invokeinterface {
            for _ in 0...parsed.parameters.count { _ = try popSlot(depth: &depth) }
            emitUnimplementedJDKTrap("\(owner).\(name)", depth: &depth, offset: insn.offset)
            if parsed.returns == nil { depth -= 1 }
            return
        }
        if isPropertiesDate(caller: classFile.thisClass, name: owner), name == "<init>", descriptor == "()V" {
            _ = try popRefSlot(depth: &depth)
            return
        }
        // Object.<init> is a no-op (Object has no fields to initialize).
        if owner == "java/lang/Object", name == "<init>" {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let v = fresh("%v")
            emit("  \(v) = load i64, ptr \(slot(depth))")
            _ = v
            return
        }
        if owner == "java/lang/Record", name == "<init>", descriptor == "()V" {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            return
        }
        if owner == "java/net/InetSocketAddress", name == "<init>", descriptor == "(Ljava/lang/String;I)V",
            !context.hierarchy.isLoaded(owner)
        {
            let port = try popIntSlot(depth: &depth)
            let host = try popRefSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_inet_socket_address_init(ptr \(recv), ptr \(host), i32 \(port))")
            return
        }
        if owner == "java/lang/Enum", name == "<init>", descriptor == "(Ljava/lang/String;I)V" {
            let ord = try popIntSlot(depth: &depth)
            let nm = try popRefSlot(depth: &depth)
            let rawRecv = try popSlot(depth: &depth)
            let recv = fresh("%en")
            emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
            emit("  call void @spacebound_enum_init(ptr \(recv), ptr \(nm), i32 \(ord))")
            return
        }
        if isUnimplementedClass(caller: classFile.thisClass, name: owner) || isAbsentPool(owner) {
            try emitPlatformHook(
                owner: owner, name: name, descriptor: descriptor, parsed: parsed, isStatic: isStatic,
                depth: &depth, offset: insn.offset)
            return
        }
        let kind: InvokeKind
        switch insn.opcode {
        case .invokestatic: kind = .static
        case .invokespecial: kind = .special
        case .invokevirtual: kind = .virtual
        default: kind = .interface
        }
        let resolved = context.hierarchy.method(in: owner, name: name, descriptor: descriptor, kind: kind)
        switch resolved {
        // No class inherits a constructor. CGLIB's `newInstance` calls one that is not there.
        case .found(let cls, _) where name == "<init>" && cls != owner && lacksMembers(owner):
            for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
            _ = try popSlot(depth: &depth)
            let type = owner.replacingOccurrences(of: "/", with: ".")
            let method = externalMethodName(owner: owner, name: name, descriptor: descriptor)
                .replacingOccurrences(of: "\(type).<init>", with: "<init>")
            emitThrow("java/lang/NoSuchMethodError", "\(type): method \(method) not found", at: insn.offset)
        case .found(let cls, let target):
            // Direct calls need a body: concrete library methods resolve to
            // archive symbols, but anything else codeless (abstract, native)
            // truly has no implementation.
            /// Whether there is a body to call. The error for a native method is emitted here.
            func directTarget() throws -> Bool {
                guard target.code != nil || libImplements(
                    className: cls, accessFlags: target.accessFlags, libs: context.libs
                ) else {
                    if target.accessFlags & 0x0100 != 0, hasNoNativeLibrary(cls) {
                        try emitMissingNative(
                            owner: cls, name: name, descriptor: descriptor, parsed: parsed, isStatic: isStatic, depth: &depth,
                            offset: insn.offset)
                        return false
                    }
                    throw fail("cannot compile call to \(owner).\(name)\(descriptor): no implementation")
                }
                // The runtime has this class in C, without the method.
                if cls == threadOwner {
                    for _ in 0..<(parsed.parameters.count + (isStatic ? 0 : 1)) { _ = try popSlot(depth: &depth) }
                    emitUnimplementedJDKTrap("\(cls).\(name)\(descriptor)", depth: &depth, offset: insn.offset)
                    if parsed.returns == nil { depth -= 1 }
                    return false
                }
                return true
            }
            if isStatic {
                guard try directTarget() else { return }
                try emitDirectCall(
                    insn: insn, definingClass: cls, name: name, descriptor: descriptor, parsed: parsed,
                    isStatic: true, depth: &depth)
            } else if insn.opcode == .invokespecial || target.accessFlags & 0x0002 != 0
                || isRuntimeAtomic(cls)
            {
                // Private instance methods are invoked with invokevirtual
                // since Java 11 (nestmates) but they have no vtable slot.
                // Call the resolved body directly, same as invokespecial. The
                // runtime's atomic objects have no vtable either.
                if insn.opcode == .invokespecial {
                    // The classes that Spring makes name the superclass, where
                    // javac names Object, and call abstract methods too.
                    if cls == "java/lang/Object", let function = vtableDefault(name: name, descriptor: descriptor) {
                        try emitObjectDefault(
                            insn: insn, name: name, parsed: parsed, runtimeFn: function, depth: &depth)
                        emitPendingCheck(at: insn.offset)
                        return
                    }
                    if target.code == nil, target.accessFlags & 0x0400 != 0, !context.libs.contains(cls) {
                        try emitMissingMethod(
                            "java/lang/AbstractMethodError", insn: insn, parsed: parsed, depth: &depth)
                        return
                    }
                }
                guard try directTarget() else { return }
                try emitDirectCall(
                    insn: insn, definingClass: cls, name: name, descriptor: descriptor, parsed: parsed,
                    isStatic: false, depth: &depth)
            } else if let receiver = context.hierarchy.classes[owner],
                receiver.accessFlags & 0x0400 == 0, receiver.accessFlags & 0x0200 == 0,
                !concreteSlotProvided(
                    hierarchy: context.hierarchy, start: owner, name: name,
                    descriptor: descriptor, libs: context.libs)
            {
                // A concrete class whose slot is only the abstract trap cannot
                // provide this method. Resolving to an abstract superclass
                // declaration would link, then throw AbstractMethodError.
                // A unique interface default is installed in the vtable, so
                // this branch is the case with no body at all.
                throw fail("no implementation: \(owner).\(name)\(descriptor)")
            } else {
                try emitVirtualCall(
                    insn: insn, owner: cls, name: name, descriptor: descriptor, parsed: parsed,
                    depth: &depth)
            }
        case .external:
            if !isStatic, name == "ordinal", descriptor == "()I",
                inheritsFromEnum(owner, hierarchy: context.hierarchy)
                    || unloadedEnumBinaries.contains(owner)
            {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ord")
                emit("  \(r) = call i32 @spacebound_enum_ordinal(ptr \(recv))")
                pushIntValue(r, depth: &depth)
                return
            }
            if !isStatic, owner == localeOwner, name == "getLanguage",
                descriptor == "()Ljava/lang/String;"
            {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ll")
                emit("  \(r) = call ptr @spacebound_locale_get_language(ptr \(recv))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if !isStatic, owner == localeOwner, name == "getCountry",
                descriptor == "()Ljava/lang/String;"
            {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%lct")
                emit("  \(r) = call ptr @spacebound_locale_get_country(ptr \(recv))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if !isStatic, owner == localeOwner, name == "getVariant",
                descriptor == "()Ljava/lang/String;"
            {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%lv")
                emit("  \(r) = call ptr @spacebound_locale_get_variant(ptr \(recv))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if !isStatic, owner == localeOwner, name == "toString", descriptor == "()Ljava/lang/String;" {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%lts")
                emit("  \(r) = call ptr @spacebound_locale_to_string(ptr \(recv))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if !isStatic, owner == loggingLevelOwner, name == "intValue", descriptor == "()I" {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%lv")
                emit("  \(r) = call i32 @spacebound_level_intvalue(ptr \(recv))")
                pushIntValue(r, depth: &depth)
                return
            }
            if !isStatic, owner == loggingLevelOwner,
                (name == "getName" || name == "toString"), descriptor == "()Ljava/lang/String;"
            {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ln")
                emit("  \(r) = call ptr @spacebound_level_get_name(ptr \(recv))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if !isStatic, name == "name", descriptor == "()Ljava/lang/String;",
                inheritsFromEnum(owner, hierarchy: context.hierarchy)
                    || unloadedEnumBinaries.contains(owner)
            {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%enm")
                emit("  \(r) = call ptr @spacebound_enum_name(ptr \(recv))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            // A functional interface such as `java.util.function.Function`
            // is not loaded in a phase-5 program. The SAM slot was appended
            // for the metafactory site, so dispatch through the receiver.
            if insn.opcode == .invokeinterface, !context.hierarchy.isLoaded(owner),
                vtableIndex(of: name, descriptor: descriptor, in: context) != nil
            {
                try emitVirtualCall(
                    insn: insn, owner: owner, name: name, descriptor: descriptor, parsed: parsed,
                    depth: &depth)
                return
            }
            // Object defaults also resolve external (Object is never loaded).
            // invokeinterface Appendable.toString is the same method: the
            // interface does not declare it, and the receiver may be a
            // StringBuilder (null vtable). Route that through the dynamic
            // dispatch that already knows String and StringBuilder. An
            // unloaded owner stays a hard error so a missing class is not
            // papered over by the Object default.
            if !isStatic, let def = vtableDefault(name: name, descriptor: descriptor) {
                // The runtime has `Class`, and it has no code of its own for these.
                if insn.opcode == .invokespecial || ["java/lang/Object", "java/lang/Class"].contains(owner)
                    || owner.hasPrefix("[")
                {
                    try emitObjectDefault(
                        insn: insn, name: name, parsed: parsed,
                        runtimeFn: def, depth: &depth)
                    return
                }
                if context.hierarchy.isLoaded(owner) || owner == "java/lang/reflect/AccessibleObject" {
                    try emitObjectDynamicDispatch(
                        name: name, descriptor: descriptor, parsed: parsed,
                        depth: &depth, offset: insn.offset)
                    return
                }
            }
            // `super.m()` where only an interface of this class declares `m`, as in
            // the classes that Spring makes.
            if insn.opcode == .invokespecial, context.hierarchy.isLoaded(owner),
                classFile.interfaces.contains(where: {
                    if case .found = context.hierarchy.method(
                        in: $0, name: name, descriptor: descriptor, kind: .interface) { return true }
                    return false
                })
            {
                try emitMissingMethod("java/lang/NoSuchMethodError", insn: insn, parsed: parsed, depth: &depth)
                return
            }
            if lacksMembers(owner) {
                for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
                if insn.opcode != .invokestatic { _ = try popSlot(depth: &depth) }
                emitThrow(
                    "java/lang/NoSuchMethodError",
                    externalMethodName(owner: owner, name: name, descriptor: descriptor), at: insn.offset)
                if parsed.returns != nil { pushPtr("null", depth: &depth) }
                return
            }
            if context.hierarchy.isLoaded(owner) {
                if context.missingClasses.permitsMissingMethods {
                    try emitMissingMethod(
                        "java/lang/NoSuchMethodError", insn: insn, parsed: parsed,
                        isStatic: insn.opcode == .invokestatic, depth: &depth)
                    return
                }
                throw fail("no implementation: \(owner).\(name)\(descriptor)")
            }
            throw fail("cannot compile call to unloaded class \(owner): \(name)\(descriptor)")
        }
    }

    /// A `super` call that has no method to run fails when it is reached.
    mutating func emitMissingMethod(
        _ error: String, insn: Instruction, parsed: ParsedMethodDescriptor,
        isStatic: Bool = false, depth: inout Int
    ) throws {
        for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
        if !isStatic { _ = try popReceiverNonNull(depth: &depth, offset: insn.offset) }
        emitThrow(error, nil, at: insn.offset)
        if parsed.returns != nil { pushPtr("null", depth: &depth) }
    }

    /// Direct call: invokestatic, or invokespecial (private, super, <init>).
    mutating func emitDirectCall(
        insn: Instruction, definingClass: String, name: String, descriptor: String,
        parsed: ParsedMethodDescriptor, isStatic: Bool, depth: inout Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        // Pop arguments first (pure stack traffic).
        var argValues: [String] = []
        for want in parsed.parameters.reversed() {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let raw = fresh("%a")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            switch want {
            case .int, .float:
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                argValues.append("i32 \(t)")
            case .long, .double:
                argValues.append("i64 \(raw)")
            default:
                let p = fresh("%p")
                emit("  \(p) = inttoptr i64 \(raw) to ptr")
                argValues.append("ptr \(p)")
            }
        }
        argValues.reverse()
        let mangled = mangleMethod(className: definingClass, name: name, descriptor: descriptor)
        declares.insert(llvmDeclare(mangled: mangled, returns: parsed.returns, params: parsed.parameters, isStatic: isStatic))
        if isStatic {
            if staticCallInitializes(definingClass) {
                try emitGuard(for: definingClass, at: insn.offset)
            }
            syncLine(at: insn.offset)
            let callArgs = argValues.joined(separator: ", ")
            if parsed.returns == nil {
                emit("  call void @\(mangled)(\(callArgs))")
            } else {
                let callResult = fresh("%r")
                emit("  \(callResult) = call \(llvmReturn(parsed.returns)) @\(mangled)(\(callArgs))")
                pushCallResult(callResult, type: parsed.returns, depth: &depth)
            }
            emitPendingCheck(at: insn.offset)
        } else {
            // Receiver first, with a null check (fresh <init> receivers are
            // non-null by construction, the check is still harmless).
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let rawRecv = fresh("%o")
            emit("  \(rawRecv) = load i64, ptr \(slot(depth))")
            let recv = try emitReceiverCheck(rawRecv, offset: insn.offset)
            syncLine(at: insn.offset)
            var callArgs = ["ptr \(recv)"]
            callArgs += argValues
            if parsed.returns == nil {
                emit("  call void @\(mangled)(\(callArgs.joined(separator: ", ")))")
            } else {
                let callResult = fresh("%r")
                emit("  \(callResult) = call \(llvmReturn(parsed.returns)) @\(mangled)(\(callArgs.joined(separator: ", ")))")
                pushCallResult(callResult, type: parsed.returns, depth: &depth)
            }
            emitPendingCheck(at: insn.offset)
        }
    }

    mutating func pushCallResult(_ value: String, type: JvmType?, depth: inout Int) {
        switch type {
        case .none:
            break
        case .int:
            let e = fresh("%e")
            emit("  \(e) = sext i32 \(value) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
            depth += 1
        case .float:
            let e = fresh("%e")
            emit("  \(e) = zext i32 \(value) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
            depth += 1
        case .long, .double:
            emit("  store i64 \(value), ptr \(slot(depth))")
            depth += 1
        default:
            let p = fresh("%p")
            emit("  \(p) = ptrtoint \(llvmReturn(type)) \(value) to i64")
            emit("  store i64 \(p), ptr \(slot(depth))")
            depth += 1
        }
    }

    /// See `dispatchLines`.
    mutating func dispatchTarget(
        receiver: String, slot: Int, owner: String, name: String, descriptor: String, tag: String
    ) -> (lines: [String], function: String) {
        dispatchLines(
            receiver: receiver, slot: slot, owner: owner, name: name, descriptor: descriptor, tag: tag
        ) { text in
            let (label, length) = stringConstant(text, prefix: ".bic")
            return constPtr(label, length)
        } define: {
            declares.insert($0)
        }
    }

    /// Virtual or interface call through the receiver's vtable.
    mutating func emitVirtualCall(
        insn: Instruction, owner: String, name: String, descriptor: String,
        parsed: ParsedMethodDescriptor, depth: inout Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        guard let slotIndex = context.vtableIndex(ofMethodIn: owner, name: name, descriptor: descriptor) else {
            throw fail("no vtable slot for \(name)\(descriptor)")
        }
        // Pop arguments, then the receiver.
        var argValues: [String] = []
        for want in parsed.parameters.reversed() {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let raw = fresh("%a")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            switch want {
            case .int, .float:
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                argValues.append("i32 \(t)")
            case .long, .double:
                argValues.append("i64 \(raw)")
            default:
                let p = fresh("%p")
                emit("  \(p) = inttoptr i64 \(raw) to ptr")
                argValues.append("ptr \(p)")
            }
        }
        argValues.reverse()
        guard depth > 0 else { throw fail("operand stack underflow") }
        depth -= 1
        let rawRecv = fresh("%o")
        emit("  \(rawRecv) = load i64, ptr \(slot(depth))")
        let recv = try emitReceiverCheck(rawRecv, offset: insn.offset)
        syncLine(at: insn.offset)
        let (dispatch, fn) = dispatchTarget(
            receiver: recv, slot: slotIndex, owner: owner, name: name, descriptor: descriptor,
            tag: fresh("%vd"))
        dispatch.forEach { emit($0) }
        let sig = "(\(llvmArgTypes(parsed.parameters, isStatic: false)))"
        let typed = fresh("%typed")
        emit("  \(typed) = bitcast ptr \(fn) to \(llvmReturn(parsed.returns)) \(sig)*")
        var callArgs = ["ptr \(recv)"]
        callArgs += argValues
        if parsed.returns == nil {
            emit("  call void \(typed)(\(callArgs.joined(separator: ", ")))")
        } else {
            let callResult = fresh("%r")
            emit("  \(callResult) = call \(llvmReturn(parsed.returns)) \(typed)(\(callArgs.joined(separator: ", ")))")
            pushCallResult(callResult, type: parsed.returns, depth: &depth)
        }
        emitPendingCheck(at: insn.offset)
    }

    /// Object.toString/hashCode/equals defaults for receivers without a
    /// loaded implementation (including array receivers).
    mutating func emitObjectDefault(
        insn: Instruction, name: String, parsed: ParsedMethodDescriptor,
        runtimeFn: String, depth: inout Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        // Pop declared args (equals takes one), then the receiver.
        for _ in parsed.parameters {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            _ = fresh("%a")
            emit("  ; arg dropped")
            emit("  load i64, ptr \(slot(depth))")
        }
        guard depth > 0 else { throw fail("operand stack underflow") }
        depth -= 1
        let rawRecv = fresh("%o")
        emit("  \(rawRecv) = load i64, ptr \(slot(depth))")
        let recv = try emitReceiverCheck(rawRecv, offset: insn.offset)
        syncLine(at: insn.offset)
        // Re-load the (single) argument for equals after the null check.
        if name == "equals" {
            // Receiver and argument were both popped; reload argument from its slot.
            let argv = fresh("%av")
            emit("  \(argv) = load i64, ptr \(slot(depth + 1))")
            let argp = fresh("%ap")
            emit("  \(argp) = inttoptr i64 \(argv) to ptr")
            let r = fresh("%r")
            emit("  \(r) = call i32 @spacebound_object_equals(ptr \(recv), ptr \(argp))")
            let e = fresh("%e")
            emit("  \(e) = sext i32 \(r) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
            depth += 1
        } else if name == "toString" {
            let r = fresh("%r")
            emit("  \(r) = call ptr @spacebound_object_tostring(ptr \(recv))")
            pushPtr(r, depth: &depth)
        } else {
            let r = fresh("%r")
            emit("  \(r) = call i32 @spacebound_object_hash(ptr \(recv))")
            let e = fresh("%e")
            emit("  \(e) = sext i32 \(r) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
            depth += 1
        }
        _ = runtimeFn
        emitPendingCheck(at: insn.offset)
    }

    /// Class token from the object header. The same pointer for Object and
    /// for an interface owner such as TemporalAccessor.
    mutating func emitGetClass(depth: inout Int, offset: Int) throws {
        let recv = try popReceiverNonNull(depth: &depth, offset: offset)
        let cls = fresh("%gc")
        emit("  \(cls) = call ptr @spacebound_object_getclass(ptr \(recv))")
        pushPtr(cls, depth: &depth)
        emitPendingCheck(at: offset)
    }

    /// `Object.toString/hashCode/equals` on a statically-Object receiver.
    /// The runtime class may be a String, a StringBuilder, or an array
    /// (none have vtables), or a compiled class (virtual dispatch). A
    /// metadata test routes to the right implementation, so the intrinsic
    /// claim stays sound for every possible receiver. Builders and arrays
    /// answer the identity/default semantics the JVM specifies for them.
    mutating func emitObjectDynamicDispatch(
        name: String, descriptor: String, parsed: ParsedMethodDescriptor,
        depth: inout Int, offset: Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        // Pop declared args (equals takes one), then the receiver.
        var argPtr: String?
        for _ in parsed.parameters {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let raw = fresh("%a")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            let p = fresh("%p")
            emit("  \(p) = inttoptr i64 \(raw) to ptr")
            argPtr = p
        }
        guard depth > 0 else { throw fail("operand stack underflow") }
        depth -= 1
        let rawRecv = fresh("%o")
        emit("  \(rawRecv) = load i64, ptr \(slot(depth))")
        let recv = try emitReceiverCheck(rawRecv, offset: offset)
        syncLine(at: offset)
        let returnsInt = parsed.returns == .int
        let outAlloca = fresh("%rs")
        emit("  \(outAlloca) = alloca \(returnsInt ? "i32" : "ptr")")
        let meta = fresh("%meta")
        emit("  \(meta) = load ptr, ptr \(recv)")
        // Route labels. Builders and arrays share the identity/default
        // path for hashCode/equals; toString needs them apart.
        let strPath = fresh("%DStr")
        let chkBld = fresh("%DChkB")
        let bldPath = fresh("%DBld")
        let chkArr = fresh("%DChkA")
        let arrPath = fresh("%DArr")
        let dynPath = fresh("%DDyn")
        let merge = fresh("%DMerge")
        let isStr = fresh("%isstr")
        emit("  \(isStr) = icmp eq ptr \(meta), @spacebound_String_class")
        emit("  br i1 \(isStr), label \(strPath), label \(chkBld)")
        emit("\(String(chkBld.dropFirst())):")
        let isBld = fresh("%isbld")
        let isBldFlag = fresh("%bld")
        emit("  \(isBldFlag) = call i32 @spacebound_is_builder_class(ptr \(meta))")
        emit("  \(isBld) = icmp ne i32 \(isBldFlag), 0")
        emit("  br i1 \(isBld), label \(bldPath), label \(chkArr)")
        emit("\(String(chkArr.dropFirst())):")
        let isArr = fresh("%isarr")
        emit("  \(isArr) = call i32 @spacebound_is_array_class(ptr \(meta))")
        let isArrBool = fresh("%isarrb")
        emit("  \(isArrBool) = icmp ne i32 \(isArr), 0")
        emit("  br i1 \(isArrBool), label \(arrPath), label \(dynPath)")
        switch name {
        case "toString":
            emit("\(String(strPath.dropFirst())):")
            emit("  store ptr \(recv), ptr \(outAlloca)")
            emit("  br label \(merge)")
            let b = fresh("%b")
            emit("\(String(bldPath.dropFirst())):")
            emit("  \(b) = call ptr @spacebound_sb_tostring(ptr \(recv))")
            emit("  store ptr \(b), ptr \(outAlloca)")
            emit("  br label \(merge)")
            let d = fresh("%d")
            emit("\(String(arrPath.dropFirst())):")
            emit("  \(d) = call ptr @spacebound_object_tostring(ptr \(recv))")
            emit("  store ptr \(d), ptr \(outAlloca)")
            emit("  br label \(merge)")
        case "hashCode", "equals":
            let isEq = name == "equals"
            let arg = argPtr ?? recv
            let s = fresh("%s")
            emit("\(String(strPath.dropFirst())):")
            emit("  \(s) = call i32 @spacebound_string_\(isEq ? "equals" : "hash")(ptr \(recv)\(isEq ? ", ptr \(arg)" : ""))")
            emit("  store i32 \(s), ptr \(outAlloca)")
            emit("  br label \(merge)")
            // Builders and arrays share the identity path.
            emit("\(String(bldPath.dropFirst())):")
            emit("  br label \(arrPath)")
            let d = fresh("%d")
            let dfn = isEq ? "spacebound_object_equals" : "spacebound_object_hash"
            emit("\(String(arrPath.dropFirst())):")
            emit("  \(d) = call i32 @\(dfn)(ptr \(recv)\(isEq ? ", ptr \(arg)" : ""))")
            emit("  store i32 \(d), ptr \(outAlloca)")
            emit("  br label \(merge)")
        default:
            throw fail("internal error: no dynamic dispatch for \(name)")
        }
        // Compiled classes dispatch through the vtable; abstract slots trap.
        emit("\(String(dynPath.dropFirst())):")
        if let slotIndex = vtableIndex(of: name, descriptor: descriptor, in: context) {
            var callArgs = ["ptr \(recv)"]
            if name == "equals", let arg = argPtr {
                callArgs.append("ptr \(arg)")
            }
            let vt = fresh("%vt")
            emit("  \(vt) = load ptr, ptr \(recv)")
            let vtable = fresh("%vtable")
            emit("  \(vtable) = getelementptr %spacebound_class_t, ptr \(vt), i32 0, i32 3")
            let vtp = fresh("%vtp")
            emit("  \(vtp) = load ptr, ptr \(vtable)")
            // Builtin receivers (Object, exceptions) have a null vtable.
            // Fall through to the Object/Throwable default instead of
            // loading a slot through that null.
            let noVt = fresh("%novt")
            let vtOk = fresh("%VTok")
            let vtMiss = fresh("%VTmiss")
            emit("  \(noVt) = icmp eq ptr \(vtp), null")
            emit("  br i1 \(noVt), label \(vtMiss), label \(vtOk)")
            emit("\(String(vtMiss.dropFirst())):")
            if name == "toString" {
                let d = fresh("%d")
                emit("  \(d) = call ptr @spacebound_default_tostring(ptr \(recv))")
                emit("  store ptr \(d), ptr \(outAlloca)")
            } else if name == "equals", let arg = argPtr {
                let d = fresh("%d")
                emit("  \(d) = call i32 @spacebound_object_equals(ptr \(recv), ptr \(arg))")
                emit("  store i32 \(d), ptr \(outAlloca)")
            } else {
                let d = fresh("%d")
                emit("  \(d) = call i32 @spacebound_object_hash(ptr \(recv))")
                emit("  store i32 \(d), ptr \(outAlloca)")
            }
            emit("  br label \(merge)")
            emit("\(String(vtOk.dropFirst())):")
            let slotp = fresh("%slot")
            emit("  \(slotp) = getelementptr ptr, ptr \(vtp), i32 \(slotIndex)")
            let fn = fresh("%fn")
            emit("  \(fn) = load ptr, ptr \(slotp)")
            let sig = "(\(llvmArgTypes(parsed.parameters, isStatic: false)))"
            let typed = fresh("%typed")
            emit("  \(typed) = bitcast ptr \(fn) to \(llvmReturn(parsed.returns)) \(sig)*")
            let r = fresh("%r")
            emit("  \(r) = call \(llvmReturn(parsed.returns)) \(typed)(\(callArgs.joined(separator: ", ")))")
            if returnsInt {
                emit("  store i32 \(r), ptr \(outAlloca)")
            } else {
                emit("  store ptr \(r), ptr \(outAlloca)")
            }
            emit("  br label \(merge)")
        } else {
            // No loaded implementation anywhere: the Object default.
            let d = fresh("%d")
            if name == "toString" {
                emit("  \(d) = call ptr @spacebound_default_tostring(ptr \(recv))")
                emit("  store ptr \(d), ptr \(outAlloca)")
            } else if name == "equals", let arg = argPtr {
                emit("  \(d) = call i32 @spacebound_object_equals(ptr \(recv), ptr \(arg))")
                emit("  store i32 \(d), ptr \(outAlloca)")
            } else {
                emit("  \(d) = call i32 @spacebound_object_hash(ptr \(recv))")
                emit("  store i32 \(d), ptr \(outAlloca)")
            }
        }
        emit("  br label \(merge)")
        emit("\(String(merge.dropFirst())):")
        if returnsInt {
            let r = fresh("%r")
            emit("  \(r) = load i32, ptr \(outAlloca)")
            pushIntValue(r, depth: &depth)
        } else {
            let r = fresh("%r")
            emit("  \(r) = load ptr, ptr \(outAlloca)")
            pushPtr(r, depth: &depth)
        }
        emitPendingCheck(at: offset)
    }

    /// Push a pointer SSA value as i64 slot bits.
    mutating func pushPtr(_ value: String, depth: inout Int) {
        let p = fresh("%p")
        emit("  \(p) = ptrtoint ptr \(value) to i64")
        emit("  store i64 \(p), ptr \(slot(depth))")
        depth += 1
    }

    /// Raw i64 slot pop for call sequences (types verified by dataflow).
    mutating func popSlot(depth: inout Int) throws -> String {
        guard depth > 0 else {
            throw fail("operand stack underflow", at: nil)
        }
        depth -= 1
        let v = fresh("%v")
        emit("  \(v) = load i64, ptr \(slot(depth))")
        return v
    }

    mutating func popRefSlot(depth: inout Int) throws -> String {
        let v = try popSlot(depth: &depth)
        let p = fresh("%p")
        emit("  \(p) = inttoptr i64 \(v) to ptr")
        return p
    }

    mutating func popIntSlot(depth: inout Int) throws -> String {
        let v = try popSlot(depth: &depth)
        let t = fresh("%t")
        emit("  \(t) = trunc i64 \(v) to i32")
        return t
    }

    mutating func popLongSlot(depth: inout Int) throws -> String {
        try popSlot(depth: &depth)
    }

    mutating func pushIntValue(_ v: String, depth: inout Int) {
        let e = fresh("%e")
        emit("  \(e) = sext i32 \(v) to i64")
        emit("  store i64 \(e), ptr \(slot(depth))")
        depth += 1
    }

    /// Pop a receiver with a JVM null check.
    mutating func popReceiverNonNull(depth: inout Int, offset: Int) throws -> String {
        let v = try popSlot(depth: &depth)
        return try emitReceiverCheck(v, offset: offset)
    }

    /// The receiver of the call at `offset`, once it is known not to be null.
    mutating func emitReceiverCheck(_ raw: String, offset: Int) throws -> String {
        return try emitNullCheck(raw, offset: offset, message: invokeNullMessage(at: offset))
    }

    /// Loud abort for a reached JDK helper the verified subset never
    /// executes. Callers pop the arguments first; the pushed null only keeps
    /// the frame balanced past unreachable code.
    mutating func emitUnimplementedJDKTrap(_ method: String, depth: inout Int, offset: Int) {
        let (label, length) = stringConstant(method, prefix: ".unjdk")
        emit("  call void @spacebound_trap_unimplemented_jdk(ptr \(constPtr(label, length)))")
        emitPendingCheck(at: offset, noreturn: true)
        pushPtr("null", depth: &depth)
    }

    mutating func emitPrintln(descriptor: String, depth: inout Int, offset: Int, newline: Bool = true) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: nil, message: message)
        }
        let stem = newline ? "println" : "print"
        switch descriptor {
        case "()V":
            let stream = try popPrintStream(depth: &depth, offset: offset)
            emit("  call void @spacebound_println_void(i32 \(stream))")
        case "(I)V":
            let a = try popIntSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            emit("  call void @spacebound_\(stem)_int(i32 \(stream), i32 \(a))")
        case "(J)V":
            let a = try popLongSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            emit("  call void @spacebound_\(stem)_long(i32 \(stream), i64 \(a))")
        case "(F)V":
            let a = try popIntSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            emit("  call void @spacebound_\(stem)_float(i32 \(stream), i32 \(a))")
        case "(D)V":
            let a = try popLongSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            emit("  call void @spacebound_\(stem)_double(i32 \(stream), i64 \(a))")
        case "(Z)V":
            let a = try popIntSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            let b = fresh("%b")
            emit("  \(b) = and i32 \(a), 1")
            emit("  call void @spacebound_\(stem)_bool(i32 \(stream), i32 \(b))")
        case "(C)V":
            let a = try popIntSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            emit("  call void @spacebound_\(stem)_char(i32 \(stream), i32 \(a))")
        case "(Ljava/lang/String;)V":
            let a = try popRefSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            emit("  call void @spacebound_\(stem)_string(i32 \(stream), ptr \(a))")
        case "(Ljava/lang/Object;)V":
            let a = try popRefSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            let s = try emitValueOfObject(a, offset: offset)
            emit("  call void @spacebound_\(stem)_string(i32 \(stream), ptr \(s))")
        case "([C)V":
            let chars = try popRefSlot(depth: &depth)
            let stream = try popPrintStream(depth: &depth, offset: offset)
            emit("  call void @spacebound_print_chars(i32 \(stream), ptr \(chars), i32 \(newline ? 1 : 0))")
        default:
            throw fail("unsupported \(stem)\(descriptor)")
        }
        emitPendingCheck(at: offset)
    }

    /// `String.valueOf(Object)`: null becomes "null", Strings pass through,
    /// anything else goes through virtual toString (override-aware).
    mutating func emitValueOfObject(_ receiver: String, offset: Int) throws -> String {
        let isNull = fresh("%z")
        let toNull = fresh("%VNull")
        let toDisp = fresh("%VDisp")
        let toMerge = fresh("%VMerge")
        let slot = fresh("%vs")
        emit("  \(slot) = alloca ptr")
        emit("  \(isNull) = icmp eq ptr \(receiver), null")
        emit("  br i1 \(isNull), label \(toNull), label \(toDisp)")
        emit("\(String(toNull.dropFirst())):")
        let n = fresh("%n")
        emit("  \(n) = call ptr @spacebound_string_null()")
        emit("  store ptr \(n), ptr \(slot)")
        emit("  br label \(toMerge)")
        emit("\(String(toDisp.dropFirst())):")
        // Fast path: Strings convert to themselves (their builtin metadata
        // has no vtable entries to dispatch through).
        let meta = fresh("%meta")
        emit("  \(meta) = load ptr, ptr \(receiver)")
        let isStr = fresh("%isstr")
        emit("  \(isStr) = icmp eq ptr \(meta), @spacebound_String_class")
        let isSb = fresh("%issb")
        let isSbFlag = fresh("%bld")
        emit("  \(isSbFlag) = call i32 @spacebound_is_builder_class(ptr \(meta))")
        emit("  \(isSb) = icmp ne i32 \(isSbFlag), 0")
        let strPath = fresh("%VStr")
        let sbBranch = fresh("%VSbBr")
        let sbPath = fresh("%VSb")
        let dynPath = fresh("%VDyn")
        emit("  br i1 \(isStr), label \(strPath), label \(sbBranch)")
        emit("\(String(sbBranch.dropFirst())):")
        emit("  br i1 \(isSb), label \(sbPath), label \(dynPath)")
        emit("\(String(sbPath.dropFirst())):")
        let sbTxt = fresh("%sbt")
        emit("  \(sbTxt) = call ptr @spacebound_sb_tostring(ptr \(receiver))")
        emit("  store ptr \(sbTxt), ptr \(slot)")
        emit("  br label \(toMerge)")
        emit("\(String(strPath.dropFirst())):")
        emit("  store ptr \(receiver), ptr \(slot)")
        emit("  br label \(toMerge)")
        emit("\(String(dynPath.dropFirst())):")
        guard let toStringSlot = vtableIndex(of: "toString", descriptor: "()Ljava/lang/String;", in: context) else {
            // No toString anywhere in loaded code: default rendering.
            let d = fresh("%d")
            emit("  \(d) = call ptr @spacebound_default_tostring(ptr \(receiver))")
            emit("  store ptr \(d), ptr \(slot)")
            emit("  br label \(toMerge)")
            emit("\(String(toMerge.dropFirst())):")
            let r = fresh("%r")
            emit("  \(r) = load ptr, ptr \(slot)")
            return r
        }
        let d = fresh("%d")
        emit("  \(d) = load ptr, ptr \(receiver)")
        let vt = fresh("%vt")
        emit("  \(vt) = getelementptr %spacebound_class_t, ptr \(d), i32 0, i32 3")
        let vtp = fresh("%vtp")
        emit("  \(vtp) = load ptr, ptr \(vt)")
        let noVt = fresh("%novt")
        let vtOk = fresh("%VTok")
        let vtMiss = fresh("%VTmiss")
        emit("  \(noVt) = icmp eq ptr \(vtp), null")
        emit("  br i1 \(noVt), label \(vtMiss), label \(vtOk)")
        emit("\(String(vtMiss.dropFirst())):")
        let dd = fresh("%dd")
        emit("  \(dd) = call ptr @spacebound_default_tostring(ptr \(receiver))")
        emit("  store ptr \(dd), ptr \(slot)")
        emit("  br label \(toMerge)")
        emit("\(String(vtOk.dropFirst())):")
        let sp = fresh("%sp")
        emit("  \(sp) = getelementptr ptr, ptr \(vtp), i32 \(toStringSlot)")
        let fn = fresh("%fn")
        emit("  \(fn) = load ptr, ptr \(sp)")
        let typed = fresh("%typed")
        emit("  \(typed) = bitcast ptr \(fn) to ptr (ptr)*")
        let s = fresh("%s")
        emit("  \(s) = call ptr \(typed)(ptr \(receiver))")
        emitPendingCheck(at: offset)
        emit("  store ptr \(s), ptr \(slot)")
        emit("  br label \(toMerge)")
        emit("\(String(toMerge.dropFirst())):")
        let r = fresh("%r")
        emit("  \(r) = load ptr, ptr \(slot)")
        return r
    }

    /// Throw if a constant-format edge runs. The following bytecode, often a
    /// `goto`, shares this block, so the pending check must not be noreturn:
    /// `unreachable` would make that branch illegal. `throw_builtin` sets
    /// the pending flag, and the continue path does not run.
    mutating func emitSuppressedFormatArm(
        insn: Instruction, conversion: String, parsed: ParsedMethodDescriptor,
        isStatic: Bool, depth: Int
    ) {
        syncLine(at: insn.offset)
        let message =
            "format conversion \(conversion) is not used by a constant format string in this closure"
        let (classLabel, classLength) = stringConstant("java/lang/InternalError", prefix: ".exc")
        let (msgLabel, msgLength) = stringConstant(message, prefix: ".excmsg")
        emit(
            "  call void @spacebound_throw_builtin(ptr \(constPtr(classLabel, classLength)), ptr \(constPtr(msgLabel, msgLength)))"
        )
        emitPendingCheck(at: insn.offset, noreturn: false)
        if parsed.returns != nil {
            let consumed = parsed.parameters.count + (isStatic ? 0 : 1)
            let index = depth - consumed
            if index >= 0 && index < maxStack {
                emit("  store i64 0, ptr \(slot(index))")
            }
        }
    }

    /// Implicit-throw helper: throws a builtin exception, then runs the
    /// handler-aware pending check that never falls through.
    mutating func emitThrowBuiltin(className: String, message: String?, offset: Int) {
        syncLine(at: offset)
        let (classLabel, classLength) = stringConstant(className, prefix: ".exc")
        if let message {
            let (msgLabel, msgLength) = stringConstant(message, prefix: ".excmsg")
            emit("  call void @spacebound_throw_builtin(ptr \(constPtr(classLabel, classLength)), ptr \(constPtr(msgLabel, msgLength)))")
        } else {
            emit("  call void @spacebound_throw_builtin(ptr \(constPtr(classLabel, classLength)), ptr null)")
        }
        // noreturn check ends in unreachable.
        emitPendingCheck(at: offset, noreturn: true)
    }

    func abstractKind(_ accessFlags: UInt16) -> String {
        accessFlags & 0x0200 != 0 ? "interface" : "abstract class"
    }

    // MARK: - arrays

    func arrayElementSize(opcode: Opcode, offset: Int) throws -> Int {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        switch opcode {
        case .baload, .bastore: return 1
        case .caload, .castore, .saload, .sastore: return 2
        case .iaload, .iastore, .faload, .fastore: return 4
        case .laload, .lastore, .daload, .dastore, .aaload, .aastore:
            return 8
        default:
            throw fail("internal error")
        }
    }

    mutating func emitNewArray(insn: Instruction, frame _: inout Frame, depth: inout Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        guard depth > 0 else { throw fail("operand stack underflow") }
        depth -= 1
        let raw = fresh("%n")
        emit("  \(raw) = load i64, ptr \(slot(depth))")
        let len = fresh("%len")
        emit("  \(len) = trunc i64 \(raw) to i32")
        syncLine(at: insn.offset)
        switch insn.operand {
        case .arrayElement(let element):
            let code: Int
            switch element {
            case .boolean: code = 90 // Z
            case .byte: code = 66 // B
            case .char: code = 67 // C
            case .short: code = 83 // S
            case .int: code = 73 // I
            case .long: code = 74 // J
            case .float: code = 70 // F
            case .double: code = 68 // D
            }
            let arr = fresh("%arr")
            emit("  \(arr) = call ptr @spacebound_new_primitive_array(i32 \(code), i32 \(len))")
            pushPtr(arr, depth: &depth)
        case .constantPool(let index):
            let entry = try poolEntry(index)
            guard case .class(let nameIndex) = entry else { throw fail("anewarray of non-class constant") }
            let name = try utf8(at: nameIndex)
            if name.first == "[" {
                // `anewarray` of an array type is one dimension of a nested
                // array (`new char[n][]` is anewarray of `[C`). The runtime
                // already knows how to add one array dimension.
                let (label, length) = stringConstant(name, prefix: ".anew")
                let elem = fresh("%em")
                emit("  \(elem) = call ptr @spacebound_array_class(ptr \(constPtr(label, length)))")
                let arr = fresh("%arr")
                emit("  \(arr) = call ptr @spacebound_array_new_instance(ptr \(elem), i32 \(len))")
                pushPtr(arr, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            let elemMeta: String
            if let builtin = builtinClassMetaGlobal(name, in: context.hierarchy) {
                elemMeta = builtin
            } else if context.hierarchy.isLoaded(name) {
                elemMeta = "@\(mangleClassMeta(className: name))"
                if name != classFile.thisClass {
                    fieldGlobals[mangleClassMeta(className: name)] = "@\(mangleClassMeta(className: name)) = external global %spacebound_class_t"
                }
            } else if name == "java/nio/file/attribute/FileAttribute" || name == "java/nio/file/OpenOption" {
                // Without the JDK's classes. The array has no elements there.
                elemMeta = "@spacebound_Object_class"
            } else if isUnimplementedClass(caller: classFile.thisClass, name: name) {
                emitUnimplementedJDKTrap(name, depth: &depth, offset: insn.offset)
                return
            } else {
                throw fail("cannot allocate array of unloaded class \(dotted(name))")
            }
            let arr = fresh("%arr")
            emit("  \(arr) = call ptr @spacebound_new_objarray(ptr \(elemMeta), i32 \(len))")
            pushPtr(arr, depth: &depth)
        default:
            throw fail("internal error")
        }
        emitPendingCheck(at: insn.offset)
    }

    mutating func emitMultiNewArray(insn: Instruction, depth: inout Int, offset: Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        guard case .multiArray(let index, let ndims) = insn.operand else {
            throw fail("internal error")
        }
        guard ndims > 0 else { throw fail("multianewarray with zero dimensions") }
        guard depth >= ndims else { throw fail("operand stack underflow") }
        var dimVals: [String] = []
        for _ in 0 ..< ndims {
            depth -= 1
            let raw = fresh("%n")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            let t = fresh("%t")
            emit("  \(t) = trunc i64 \(raw) to i32")
            dimVals.append(t)
        }
        dimVals.reverse()
        let entry = try poolEntry(index)
        guard case .class(let nameIndex) = entry else {
            throw fail("multianewarray of non-class constant")
        }
        let desc = try utf8(at: nameIndex)
        let (label, length) = stringConstant(desc, prefix: ".mna")
        let dimsArr = fresh("%dims")
        emit("  \(dimsArr) = alloca i32, i32 \(ndims)")
        for (i, d) in dimVals.enumerated() {
            let slotp = fresh("%ds")
            emit("  \(slotp) = getelementptr i32, ptr \(dimsArr), i32 \(i)")
            emit("  store i32 \(d), ptr \(slotp)")
        }
        syncLine(at: offset)
        let arr = fresh("%marr")
        emit(
            "  \(arr) = call ptr @spacebound_multianewarray(ptr \(constPtr(label, length)), i32 \(ndims), ptr \(dimsArr))"
        )
        pushPtr(arr, depth: &depth)
        emitPendingCheck(at: offset)
    }

    /// Null + bounds checked array address computation. Returns the element
    /// pointer and its size.
    mutating func emitArrayAddress(
        opcode: Opcode, depth: inout Int, offset: Int
    ) throws -> (ptr: String, elemSize: Int, isRef: Bool) {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        let size = try arrayElementSize(opcode: opcode, offset: offset)
        let isRef = opcode == .aaload || opcode == .aastore
        guard depth >= 2 else { throw fail("operand stack underflow") }
        depth -= 1
        let rawIdx = fresh("%i")
        emit("  \(rawIdx) = load i64, ptr \(slot(depth))")
        let idx = fresh("%idx")
        emit("  \(idx) = trunc i64 \(rawIdx) to i32")
        depth -= 1
        let rawArr = fresh("%a")
        emit("  \(rawArr) = load i64, ptr \(slot(depth))")
        let arr = try emitNullCheck(
            rawArr, offset: offset,
            message: nullActionMessage(
                at: offset, action: "Cannot load from \(arrayKind(opcode)) array",
                receiverFromTop: 1))
        let lenp = fresh("%lenp")
        emit("  \(lenp) = getelementptr i8, ptr \(arr), i64 8")
        let len = fresh("%len")
        emit("  \(len) = load i32, ptr \(lenp)")
        let bad = fresh("%bad")
        let ok = fresh("%ok")
        let neg = fresh("%neg")
        emit("  \(neg) = icmp slt i32 \(idx), 0")
        let oob = fresh("%oob")
        emit("  \(oob) = icmp sge i32 \(idx), \(len)")
        emit("  \(bad) = or i1 \(neg), \(oob)")
        emit("  br i1 \(bad), label \(trapOut(offset: offset, tag: "OOB")), label \(ok)")
        emit("\(String(trapOut(offset: offset, tag: "OOB").dropFirst())):")
        emitThrowIndexOutOfBounds(index: idx, length: len, offset: offset)
        emit("\(String(ok.dropFirst())):")
        return (elementAddress(array: arr, index: idx, size: size), size, isRef)
    }

    /// The address of an element whose index is in range.
    mutating func elementAddress(array: String, index: String, size: Int) -> String {
        let base = fresh("%base")
        emit("  \(base) = getelementptr i8, ptr \(array), i64 16")
        let wide = fresh("%sc")
        emit("  \(wide) = zext i32 \(index) to i64")
        let element = fresh("%elem")
        emit("  \(element) = getelementptr i\(size * 8), ptr \(base), i64 \(wide)")
        return element
    }

    func trapOut(offset: Int, tag: String) -> String {
        "%Trap.\(tag).\(offset)"
    }

    /// ArrayIndexOutOfBoundsException with the JVM's
    /// "Index i out of bounds for length n" message.
    mutating func emitThrowIndexOutOfBounds(index: String, length: String, offset: Int) {
        syncLine(at: offset)
        emit("  call void @spacebound_throw_aioobe(i32 \(index), i32 \(length))")
        emitPendingCheck(at: offset, noreturn: true)
    }

    mutating func emitArrayLength(frame _: inout Frame, depth: inout Int, offset: Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        guard depth > 0 else { throw fail("operand stack underflow") }
        depth -= 1
        let raw = fresh("%a")
        emit("  \(raw) = load i64, ptr \(slot(depth))")
        let arr = try emitNullCheck(
            raw, offset: offset,
            message: nullActionMessage(
                at: offset, action: "Cannot read the array length", receiverFromTop: 0))
        let lenp = fresh("%lenp")
        emit("  \(lenp) = getelementptr i8, ptr \(arr), i64 8")
        let len = fresh("%len")
        emit("  \(len) = load i32, ptr \(lenp)")
        let e = fresh("%e")
        emit("  \(e) = sext i32 \(len) to i64")
        emit("  store i64 \(e), ptr \(slot(depth))")
        depth += 1
    }

    mutating func emitArrayLoad(opcode: Opcode, frame _: inout Frame, depth: inout Int, offset: Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        let (ptr, size, isRef) = try emitArrayAddress(opcode: opcode, depth: &depth, offset: offset)
        if isRef {
            let v = fresh("%v")
            emit("  \(v) = load ptr, ptr \(ptr)")
            pushPtr(v, depth: &depth)
            return
        }
        let v = fresh("%v")
        emit("  \(v) = load i\(size * 8), ptr \(ptr)")
        switch opcode {
        case .iaload, .laload, .faload, .daload:
            if size == 8 {
                emit("  store i64 \(v), ptr \(slot(depth))")
            } else if opcode == .faload {
                let e = fresh("%e")
                emit("  \(e) = zext i32 \(v) to i64")
                emit("  store i64 \(e), ptr \(slot(depth))")
            } else {
                let e = fresh("%e")
                emit("  \(e) = sext i32 \(v) to i64")
                emit("  store i64 \(e), ptr \(slot(depth))")
            }
        case .baload, .saload:
            let e = fresh("%e")
            emit("  \(e) = sext i\(size * 8) \(v) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
        case .caload:
            let e = fresh("%e")
            emit("  \(e) = zext i16 \(v) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
        default:
            throw fail("internal error")
        }
        depth += 1
    }

    mutating func emitArrayStore(opcode: Opcode, frame _: inout Frame, depth: inout Int, offset: Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: offset, message: message)
        }
        let isRef = opcode == .aastore
        let size = try arrayElementSize(opcode: opcode, offset: offset)
        guard depth >= 3 else { throw fail("operand stack underflow") }
        depth -= 1
        let rawV = fresh("%v")
        emit("  \(rawV) = load i64, ptr \(slot(depth))")
        depth -= 1
        let rawIdx = fresh("%i")
        emit("  \(rawIdx) = load i64, ptr \(slot(depth))")
        let idx = fresh("%idx")
        emit("  \(idx) = trunc i64 \(rawIdx) to i32")
        depth -= 1
        let rawArr = fresh("%a")
        emit("  \(rawArr) = load i64, ptr \(slot(depth))")
        let arr = try emitNullCheck(
            rawArr, offset: offset,
            message: nullActionMessage(
                at: offset, action: "Cannot store to \(arrayKind(opcode)) array",
                receiverFromTop: 2))
        // Bounds check.
        let lenp = fresh("%lenp")
        emit("  \(lenp) = getelementptr i8, ptr \(arr), i64 8")
        let len = fresh("%len")
        emit("  \(len) = load i32, ptr \(lenp)")
        let neg = fresh("%neg")
        emit("  \(neg) = icmp slt i32 \(idx), 0")
        let oob = fresh("%oob")
        emit("  \(oob) = icmp sge i32 \(idx), \(len)")
        let bad = fresh("%bad")
        emit("  \(bad) = or i1 \(neg), \(oob)")
        let trap = fresh("%Trap")
        let cont = fresh("%Cont")
        emit("  br i1 \(bad), label \(trap), label \(cont)")
        emit("\(String(trap.dropFirst())):")
        emitThrowIndexOutOfBounds(index: idx, length: len, offset: offset)
        emit("\(String(cont.dropFirst())):")
        // Element address.
        let elem = elementAddress(array: arr, index: idx, size: size)
        if isRef {
            let p = fresh("%p")
            emit("  \(p) = inttoptr i64 \(rawV) to ptr")
            emit("  call void @spacebound_check_astore(ptr \(arr), ptr \(p))")
            emitPendingCheck(at: offset)
            emit("  store ptr \(p), ptr \(elem)")
            emitCard(at: elem)
            return
        }
        switch opcode {
        case .iastore, .fastore:
            let t = fresh("%t")
            emit("  \(t) = trunc i64 \(rawV) to i32")
            emit("  store i32 \(t), ptr \(elem)")
        case .bastore:
            let byte = fresh("%n")
            emit("  \(byte) = trunc i64 \(rawV) to i8")
            // The same instruction stores into arrays of booleans. A value
            // that is a boolean needs no look at the class of the array.
            if isBoolean(before: offset) {
                emit("  store i8 \(byte), ptr \(elem)")
                return
            }
            let cls = fresh("%cls")
            emit("  \(cls) = load ptr, ptr \(arr)")
            let booleans = fresh("%z")
            emit("  \(booleans) = icmp eq ptr \(cls), @spacebound_boolean_array_class")
            let bit = fresh("%n")
            emit("  \(bit) = and i8 \(byte), 1")
            let n = fresh("%n")
            emit("  \(n) = select i1 \(booleans), i8 \(bit), i8 \(byte)")
            emit("  store i8 \(n), ptr \(elem)")
        case .castore, .sastore:
            let n = fresh("%n")
            emit("  \(n) = trunc i64 \(rawV) to i16")
            emit("  store i16 \(n), ptr \(elem)")
        case .lastore, .dastore:
            emit("  store i64 \(rawV), ptr \(elem)")
        default:
            throw fail("internal error")
        }
    }

    // MARK: - checks and casts

    /// instanceof / checkcast against a binary or array type name.
    mutating func emitCheckCast(insn: Instruction, frame _: inout Frame, depth: inout Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        guard case .constantPool(let index) = insn.operand else { throw fail("internal error") }
        let entry = try poolEntry(index)
        guard case .class(let nameIndex) = entry else { throw fail("check of non-class constant") }
        let target = try utf8(at: nameIndex)
        if target == "java/lang/Object" {
            // Everything is an Object; checkcast is a no-op, instanceof is true.
            if insn.opcode == .instanceof {
                guard depth > 0 else { throw fail("operand stack underflow") }
                depth -= 1
                let raw = fresh("%o")
                emit("  \(raw) = load i64, ptr \(slot(depth))")
                let isNull = fresh("%z")
                emit("  \(isNull) = icmp eq i64 \(raw), 0")
                let r = fresh("%r")
                emit("  \(r) = select i1 \(isNull), i32 0, i32 1")
                let e = fresh("%e")
                emit("  \(e) = sext i32 \(r) to i64")
                emit("  store i64 \(e), ptr \(slot(depth))")
                depth += 1
            }
            return
        }
        let (label, length) = stringConstant(target, prefix: ".cast")
        if insn.opcode == .instanceof {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let raw = fresh("%o")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            let obj = fresh("%p")
            emit("  \(obj) = inttoptr i64 \(raw) to ptr")
            let r = fresh("%r")
            emit("  \(r) = call i32 @spacebound_instanceof(ptr \(obj), ptr \(constPtr(label, length)))")
            let e = fresh("%e")
            emit("  \(e) = sext i32 \(r) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
            depth += 1
        } else {
            // checkcast leaves the reference on the stack. Depth is the
            // pre-instruction count, so the value lives at depth - 1.
            guard depth > 0 else { throw fail("operand stack underflow") }
            let raw = fresh("%o")
            emit("  \(raw) = load i64, ptr \(slot(depth - 1))")
            let obj = fresh("%p")
            emit("  \(obj) = inttoptr i64 \(raw) to ptr")
            syncLine(at: insn.offset)
            emit("  call void @spacebound_check_cast(ptr \(obj), ptr \(constPtr(label, length)))")
            emitPendingCheck(at: insn.offset)
        }
    }

    // MARK: - objects

    /// Class token for `ldc` of a class constant. Array descriptors intern
    /// the same metadata `anewarray` uses. Object, String, and StringBuilder
    /// are their builtin metas. Any class present in the compile-time
    /// hierarchy uses that class's metadata global, the pointer `getClass`
    /// would return for an instance of it. Unloaded names still fail.
    mutating func emitClassToken(_ name: String) throws -> String? {
        if name.hasPrefix("[") {
            let (label, length) = stringConstant(name, prefix: ".arrcls")
            let p = fresh("%ac")
            emit("  \(p) = call ptr @spacebound_array_class(ptr \(constPtr(label, length)))")
            return p
        }
        if let builtin = builtinClassMetaGlobal(name, in: context.hierarchy) {
            return builtin
        }
        guard context.hierarchy.isLoaded(name) else {
            // The runtime has their methods, and makes the class when asked.
            if name == varHandleOwner || !isIntrinsicException(name) && name != "java/lang/Enum" && classesWithMembers.contains(name) {
                let (label, length) = stringConstant(name, prefix: ".rtcls")
                let found = fresh("%rc")
                declares.insert("declare ptr @spacebound_runtime_class(ptr)")
                emit("  \(found) = call ptr @spacebound_runtime_class(ptr \(constPtr(label, length)))")
                return found
            }
            // The runtime has the common exceptions. Every module declares the
            // first four.
            guard isIntrinsicException(name) || name == "java/lang/Enum", let meta = builtinUnloadedSuperMeta(name) else { return nil }
            if !["Throwable", "Exception", "RuntimeException", "Error"].contains(name.dropFirst("java/lang/".count)) {
                fieldGlobals[meta] = "@\(meta) = external global %spacebound_class_t"
            }
            return "@\(meta)"
        }
        let meta = mangleClassMeta(className: name)
        if name != classFile.thisClass {
            fieldGlobals[meta] = "@\(meta) = external global %spacebound_class_t"
        }
        return "@\(meta)"
    }

    func runtimeStubNew(name: String) -> String? {
        switch name {
        case "java/lang/Integer": return "spacebound_integer_new"
        case "java/util/concurrent/atomic/AtomicInteger": return "spacebound_atomic_int_new"
        case "java/util/concurrent/atomic/AtomicBoolean": return "spacebound_atomic_boolean_new"
        case "java/util/concurrent/atomic/AtomicLong": return "spacebound_atomic_long_new"
        case "java/util/concurrent/atomic/AtomicReference": return "spacebound_atomic_ref_new"
        case stringBufferClass: return "spacebound_string_buffer_new"
        case localeOwner where !context.hierarchy.isLoaded(name): return "spacebound_locale_new"
        case _ where isRuntimeSocket(name) && context.hierarchy.isLoaded(name): return nil
        case "java/net/ServerSocket": return "spacebound_server_socket_new"
        case "java/net/Socket": return "spacebound_socket_new"
        case "java/net/InetSocketAddress": return "spacebound_inet_socket_address_new"
        case "java/lang/Thread": return "spacebound_thread_new_empty"
        default: return nil
        }
    }

    /// Fills a box that `new` allocated. Primitive values go straight into
    /// offset 8; text parses through the same runtime routine as `valueOf`.
    mutating func emitBoxConstructor(owner: String, descriptor: String, depth: inout Int, offset: Int) throws {
        if descriptor == "(Ljava/lang/String;)V" {
            let text = try popRefSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            let kind: Int
            switch owner {
            case "java/lang/Byte": kind = 0
            case "java/lang/Short": kind = 1
            case "java/lang/Integer": kind = 2
            case "java/lang/Long": kind = 3
            case "java/lang/Float": kind = 4
            case "java/lang/Double": kind = 5
            default: throw fail("internal error: no box text constructor for \(owner)", at: offset)
            }
            declares.insert("declare void @spacebound_box_init_text(ptr, ptr, i32)")
            emit("  call void @spacebound_box_init_text(ptr \(recv), ptr \(text), i32 \(kind))")
            emitPendingCheck(at: offset)
            return
        }
        if owner == "java/lang/Float", descriptor == "(D)V" {
            let bits = try popLongSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            declares.insert("declare void @spacebound_box_init_float_double(ptr, i64)")
            emit("  call void @spacebound_box_init_float_double(ptr \(recv), i64 \(bits))")
            return
        }
        let bits: String
        switch descriptor {
        case "(J)V", "(D)V":
            bits = try popLongSlot(depth: &depth)
        case "(B)V", "(S)V", "(C)V", "(I)V", "(F)V":
            let value = try popIntSlot(depth: &depth)
            let extended = fresh("%bsext")
            emit("  \(extended) = sext i32 \(value) to i64")
            bits = extended
        default:
            throw fail("internal error: no box constructor \(owner)\(descriptor)", at: offset)
        }
        let recv = try popRefSlot(depth: &depth)
        let address = fresh("%bxv")
        emit("  \(address) = getelementptr i8, ptr \(recv), i64 8")
        emit("  store i64 \(bits), ptr \(address)")
    }

    /// `new`: intrinsic exceptions and StringBuilder allocate via the
    /// runtime; loaded classes allocate instance structs with metadata.
    mutating func emitNew(insn: Instruction, depth: inout Int) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        guard case .constantPool(let index) = insn.operand else { throw fail("internal error") }
        let entry = try poolEntry(index)
        guard case .class(let nameIndex) = entry else { throw fail("new of non-class constant") }
        let name = try utf8(at: nameIndex)
        if isIntrinsicException(name) {
            let (label, length) = stringConstant(name, prefix: ".excnew")
            let obj = fresh("%o")
            emit("  \(obj) = call ptr @spacebound_new_builtin_exception(ptr \(constPtr(label, length)))")
            pushPtr(obj, depth: &depth)
            return
        }
        if name == "java/lang/StringBuilder" {
            let obj = fresh("%o")
            emit("  \(obj) = call ptr @spacebound_sb_new()")
            pushPtr(obj, depth: &depth)
            return
        }
        if isUnimplementedClass(caller: classFile.thisClass, name: name),
            !isIgnoredObject(caller: classFile.thisClass, name: name)
        {
            emitUnimplementedJDKTrap(name, depth: &depth, offset: insn.offset)
            return
        }
        if isPropertiesDate(caller: classFile.thisClass, name: name) {
            let text = fresh("%o")
            declares.insert("declare ptr @spacebound_formatted_timestamp()")
            emit("  \(text) = call ptr @spacebound_formatted_timestamp()")
            pushPtr(text, depth: &depth)
            return
        }
        if isHeaderDate(caller: classFile.thisClass, name: name) {
            let date = fresh("%o")
            declares.insert("declare ptr @spacebound_header_date_new()")
            emit("  \(date) = call ptr @spacebound_header_date_new()")
            pushPtr(date, depth: &depth)
            return
        }
        // The constructor of a class that `isNameOnlyClass` describes aborts,
        // and so does that of `PrintStream`.
        if isIgnoredObject(caller: classFile.thisClass, name: name) || isNameOnlyClass(name)
            || name == printStreamClass && !hasJDKVersion(name)
        {
            pushPtr("null", depth: &depth)
            return
        }
        if name == "java/lang/Module" {
            let module = fresh("%o")
            declares.insert("declare ptr @spacebound_module_new()")
            emit("  \(module) = call ptr @spacebound_module_new()")
            pushPtr(module, depth: &depth)
            return
        }
        if isRuntimeBox(name), let meta = builtinClassMetaGlobal(name, in: context.hierarchy) {
            // A box holds its class pointer and one value, which its
            // constructor fills. Cached valueOf boxes stay immutable.
            let mem = fresh("%m")
            emit("  \(mem) = call ptr @spacebound_alloc(i64 16)")
            emit("  store ptr \(meta), ptr \(mem)")
            pushPtr(mem, depth: &depth)
            return
        }
        if let stub = runtimeStubNew(name: name) {
            let obj = fresh("%o")
            emit("  \(obj) = call ptr @\(stub)()")
            pushPtr(obj, depth: &depth)
            return
        }
        if name == "java/lang/String" {
            // The constructor rewrites the dummy pointer this allocates,
            // including the dup javac leaves behind while it evaluates the
            // arguments. The other constructors have no runtime hook.
            if let descriptor = try nextStringInitDescriptor(after: insn.offset),
                isIntrinsic(owner: name, name: "<init>", descriptor: descriptor, isStatic: false)
            {
                let obj = fresh("%o")
                emit("  \(obj) = call ptr @spacebound_alloc(i64 8)")
                pushPtr(obj, depth: &depth)
                return
            }
            throw fail("use literals or concatenation instead of new String")
        }
        if name == "java/lang/Object" {
            // Object has no instance fields. The header is the builtin meta.
            let mem = fresh("%m")
            emit("  \(mem) = call ptr @spacebound_alloc(i64 8)")
            emit("  store ptr @spacebound_Object_class, ptr \(mem)")
            pushPtr(mem, depth: &depth)
            return
        }
        guard let loaded = context.hierarchy.classes[name] else {
            throw fail("cannot compile new \(dotted(name)): no implementation")
        }
        if loaded.accessFlags & 0x0200 != 0 || loaded.accessFlags & 0x0400 != 0 {
            throw fail("cannot instantiate \(abstractKind(loaded.accessFlags)) \(dotted(name))")
        }
        let layout = try instanceLayout(of: name, hierarchy: context.hierarchy, context: methodContext)
        let meta = mangleClassMeta(className: name)
        if name != classFile.thisClass {
            fieldGlobals[meta] = "@\(meta) = external global %spacebound_class_t"
        }
        try emitGuard(for: name, at: insn.offset)
        let mem = fresh("%m")
        if extendsThread(name, hierarchy: context.hierarchy) {
            declares.insert("declare ptr @spacebound_thread_new(ptr, i64)")
            emit("  \(mem) = call ptr @spacebound_thread_new(ptr @\(meta), i64 \(layout.size))")
        } else {
            emit("  \(mem) = call ptr @spacebound_alloc(i64 \(layout.size))")
            emit("  store ptr @\(meta), ptr \(mem)")
        }
        pushPtr(mem, depth: &depth)
    }

    /// Slot of an interface method that the runtime calls back into.
    /// -1 when nothing in the image declares it: no object can implement it,
    /// so the runtime only ever sees a null callback there.
    func callbackSlot(_ name: String, _ descriptor: String) -> Int {
        vtableIndex(of: name, descriptor: descriptor, in: context) ?? -1
    }

    // MARK: - intrinsics

    /// JDK methods with runtime implementations: println, String,
    /// StringBuilder, valueOf, exception construction, getMessage.
    mutating func emitIntrinsic(
        insn: Instruction, owner: String, name: String, descriptor: String,
        parsed: ParsedMethodDescriptor, depth: inout Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        syncLine(at: insn.offset)
        if insn.opcode != .invokestatic, owner == "java/lang/Object", name == "<init>", descriptor == "()V" {
            _ = try popRefSlot(depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, isBoxConstructor(owner: owner, name: name, descriptor: descriptor) {
            try emitBoxConstructor(owner: owner, descriptor: descriptor, depth: &depth, offset: insn.offset)
            return
        }
        if owner == stringBufferClass {
            try emitStringBufferCall(insn: insn, name: name, descriptor: descriptor, parsed: parsed, depth: &depth)
            return
        }
        if owner == "java/io/PrintStream", name == "println" || name == "print" {
            try emitPrintln(descriptor: descriptor, depth: &depth, offset: insn.offset, newline: name == "println")
            return
        }
        if owner == "java/io/PrintStream", name == "flush", descriptor == "()V" {
            let stream = try popPrintStream(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_print_flush(i32 \(stream))")
            return
        }
        if insn.opcode != .invokestatic, unloadedWrapperBinaries.contains(owner),
            name == "hashCode", descriptor == "()I"
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let h = fresh("%bh")
            emit("  \(h) = call i32 @spacebound_object_hash(ptr \(recv))")
            pushIntValue(h, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, unloadedWrapperBinaries.contains(owner),
            owner != "java/lang/Integer", name == "equals", descriptor == "(Ljava/lang/Object;)Z"
        {
            let other = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let eq = fresh("%beq")
            emit("  \(eq) = call i32 @spacebound_object_equals(ptr \(recv), ptr \(other))")
            pushIntValue(eq, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == loggingLevelOwner, name == "intValue",
            descriptor == "()I"
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%lvi")
            emit("  \(r) = call i32 @spacebound_level_intvalue(ptr \(recv))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == loggingLevelOwner,
            (name == "getName" || name == "toString"), descriptor == "()Ljava/lang/String;"
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%lvn")
            emit("  \(r) = call ptr @spacebound_level_get_name(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "org/apache/commons/logging/LogFactory",
            name == "getLog",
            descriptor == "(Ljava/lang/Class;)Lorg/apache/commons/logging/Log;"
                || descriptor == "(Ljava/lang/String;)Lorg/apache/commons/logging/Log;"
        {
            let key = try popRefSlot(depth: &depth)
            let r = fresh("%jcl")
            emit("  \(r) = call ptr @spacebound_log_get_log(ptr \(key))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "org/apache/commons/logging/Log",
            descriptor == "()Z",
            name == "isDebugEnabled" || name == "isInfoEnabled" || name == "isWarnEnabled"
                || name == "isErrorEnabled" || name == "isFatalEnabled" || name == "isTraceEnabled"
        {
            _ = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            pushIntValue("0", depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "org/apache/commons/logging/Log",
            descriptor == "(Ljava/lang/Object;)V",
            name == "debug" || name == "info" || name == "warn"
                || name == "error" || name == "fatal" || name == "trace"
        {
            _ = try popRefSlot(depth: &depth)
            _ = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "org/apache/commons/logging/Log",
            descriptor == "(Ljava/lang/Object;Ljava/lang/Throwable;)V",
            name == "debug" || name == "info" || name == "warn"
                || name == "error" || name == "fatal" || name == "trace"
        {
            _ = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            _ = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Boolean", name == "valueOf",
            descriptor == "(Z)Ljava/lang/Boolean;"
        {
            let v = try popIntSlot(depth: &depth)
            let o = fresh("%bbox")
            emit("  \(o) = call ptr @spacebound_boolean_valueof(i32 \(v))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Boolean", name == "valueOf",
            descriptor == "(Ljava/lang/String;)Ljava/lang/Boolean;"
        {
            let s = try popRefSlot(depth: &depth)
            let o = fresh("%bstr")
            emit("  \(o) = call ptr @spacebound_boolean_valueof_str(ptr \(s))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Boolean", name == "booleanValue",
            descriptor == "()Z"
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%bz")
            emit("  \(r) = call i32 @spacebound_boolean_boolean_value(ptr \(recv))")
            let z = fresh("%zb")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%zext")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Enum", name == "valueOf",
            descriptor == "(Ljava/lang/Class;Ljava/lang/String;)Ljava/lang/Enum;"
        {
            let nameArg = try popRefSlot(depth: &depth)
            let clsArg = try popRefSlot(depth: &depth)
            let r = fresh("%evo")
            emit("  \(r) = call ptr @spacebound_enum_value_of(ptr \(clsArg), ptr \(nameArg))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double" {
            switch (name, descriptor) {
            case ("doubleToRawLongBits", "(D)J"), ("longBitsToDouble", "(J)D"):
                // The slot is already the IEEE bits. Reinterpret in place.
                let bits = try popSlot(depth: &depth)
                emit("  store i64 \(bits), ptr \(slot(depth))")
                depth += 1
                return
            default:
                break
            }
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Float" {
            switch (name, descriptor) {
            case ("floatToRawIntBits", "(F)I"):
                let bits = try popIntSlot(depth: &depth)
                pushIntValue(bits, depth: &depth)
                return
            case ("intBitsToFloat", "(I)F"):
                let bits = try popIntSlot(depth: &depth)
                let e = fresh("%e")
                emit("  \(e) = zext i32 \(bits) to i64")
                emit("  store i64 \(e), ptr \(slot(depth))")
                depth += 1
                return
            default:
                break
            }
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Object" {
            switch (name, descriptor) {
            case ("toString", "()Ljava/lang/String;"), ("hashCode", "()I"),
                ("equals", "(Ljava/lang/Object;)Z"):
                if insn.opcode == .invokespecial, let function = vtableDefault(name: name, descriptor: descriptor) {
                    try emitObjectDefault(
                        insn: insn, name: name, parsed: parsed, runtimeFn: function, depth: &depth)
                    emitPendingCheck(at: insn.offset)
                    return
                }
                // Statically Object, dynamically anything: route by runtime
                // class (String/Builder/array fast paths, else the vtable).
                try emitObjectDynamicDispatch(
                    name: name, descriptor: descriptor, parsed: parsed,
                    depth: &depth, offset: insn.offset)
                return
            case ("getClass", "()Ljava/lang/Class;"):
                try emitGetClass(depth: &depth, offset: insn.offset)
                return
            default:
                break
            }
        }
        if insn.opcode != .invokestatic, name == "getClass", descriptor == "()Ljava/lang/Class;" {
            try emitGetClass(depth: &depth, offset: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/String", name == "copyValueOf",
            descriptor == "([C)Ljava/lang/String;" {
            let chars = try popRefSlot(depth: &depth)
            let s = fresh("%cvo")
            emit("  \(s) = call ptr @spacebound_string_valueof_chars(ptr \(chars))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/String", name == "copyValueOf",
            descriptor == "([CII)Ljava/lang/String;" {
            let count = try popIntSlot(depth: &depth)
            let offset = try popIntSlot(depth: &depth)
            let chars = try popRefSlot(depth: &depth)
            let s = fresh("%cvr")
            emit("  \(s) = call ptr @spacebound_string_valueof_chars_range(ptr \(chars), i32 \(offset), i32 \(count))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/String", name == "valueOf",
            descriptor == "([CII)Ljava/lang/String;" {
            let count = try popIntSlot(depth: &depth)
            let offset = try popIntSlot(depth: &depth)
            let chars = try popRefSlot(depth: &depth)
            let s = fresh("%vcr")
            emit("  \(s) = call ptr @spacebound_string_valueof_chars_range(ptr \(chars), i32 \(offset), i32 \(count))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if owner == "java/lang/String", name == "valueOf", descriptor.hasSuffix(")Ljava/lang/String;") {
            guard depth > 0 else { throw fail("operand stack underflow") }
            depth -= 1
            let raw = fresh("%a")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            let param = String(descriptor.dropFirst().prefix(while: { $0 != ")" }))
            switch param {
            case "I":
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_int(i32 \(t))")
                pushPtr(s, depth: &depth)
            case "J":
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_long(i64 \(raw))")
                pushPtr(s, depth: &depth)
            case "Z":
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                let b = fresh("%b")
                emit("  \(b) = and i32 \(t), 1")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_bool(i32 \(b))")
                pushPtr(s, depth: &depth)
            case "C":
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_char(i32 \(t))")
                pushPtr(s, depth: &depth)
            case "[C":
                let o = fresh("%o")
                emit("  \(o) = inttoptr i64 \(raw) to ptr")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_chars(ptr \(o))")
                pushPtr(s, depth: &depth)
                emitPendingCheck(at: insn.offset)
            case "F":
                let t = fresh("%t")
                emit("  \(t) = trunc i64 \(raw) to i32")
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_float(i32 \(t))")
                pushPtr(s, depth: &depth)
            case "D":
                let s = fresh("%s")
                emit("  \(s) = call ptr @spacebound_string_valueof_double(i64 \(raw))")
                pushPtr(s, depth: &depth)
            default:
                let o = fresh("%o")
                emit("  \(o) = inttoptr i64 \(raw) to ptr")
                pushPtr(try emitValueOfObject(o, offset: insn.offset), depth: &depth)
            }
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/String",
            name == "newStringWithLatin1Bytes", descriptor == "([B)Ljava/lang/String;" {
            let bytes = try popRefSlot(depth: &depth)
            let s = fresh("%s")
            emit("  \(s) = call ptr @spacebound_string_from_latin1_bytes(ptr \(bytes))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if isStringFormat(owner: owner, name: name) {
            try emitStringFormat(name: name, descriptor: descriptor, depth: &depth, offset: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "jdk/internal/access/JavaLangAccess",
            name == "uncheckedNewStringWithLatin1Bytes", descriptor == "([B)Ljava/lang/String;" {
            // SharedSecrets.getJavaLangAccess returns null. The bytes are
            // the string; the receiver is not a real access object.
            let bytes = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            let s = fresh("%s")
            emit("  \(s) = call ptr @spacebound_string_from_latin1_bytes(ptr \(bytes))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic,
            let factory = trustedListFactory(owner: owner, name: name, descriptor: descriptor) {
            let array = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            pushPtr(array, depth: &depth)
            try emitDirectCall(
                insn: insn, definingClass: factory.className, name: name, descriptor: descriptor,
                parsed: try parseMethodDescriptor(descriptor), isStatic: true, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == javaLangAccess, name == "newStringNoRepl" {
            // HexFormat, with ASCII bytes and the ISO 8859-1 charset.
            let charset = try popRefSlot(depth: &depth)
            let bytes = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            let s = fresh("%s")
            declares.insert("declare ptr @spacebound_string_decode_cs(ptr, ptr)")
            emit("  \(s) = call ptr @spacebound_string_decode_cs(ptr \(bytes), ptr \(charset))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "jdk/internal/access/JavaLangAccess",
            name == "uncheckedPutCharUTF16", descriptor == "([BII)V" {
            _ = try popIntSlot(depth: &depth)
            _ = try popIntSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_reject_utf16()")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "jdk/internal/access/JavaLangAccess",
            name == "uncheckedGetUTF16Char", descriptor == "([BI)C" {
            _ = try popIntSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_reject_utf16()")
            pushIntValue("0", depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "jdk/internal/access/JavaLangAccess",
            name == "join",
            descriptor == "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;I)Ljava/lang/String;" {
            let count = try popIntSlot(depth: &depth)
            let elts = try popRefSlot(depth: &depth)
            let delim = try popRefSlot(depth: &depth)
            let suffix = try popRefSlot(depth: &depth)
            let prefix = try popRefSlot(depth: &depth)
            _ = try popRefSlot(depth: &depth)
            let s = fresh("%jn")
            emit("  \(s) = call ptr @spacebound_string_join(ptr \(prefix), ptr \(suffix), ptr \(delim), ptr \(elts), i32 \(count))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic,
            owner == "java/lang/Math" || owner == "java/lang/StrictMath",
            name == "floor" || name == "ceil" || name == "log", descriptor == "(D)D" {
            let bits = try popLongSlot(depth: &depth)
            let d = fresh("%fd")
            emit("  \(d) = bitcast i64 \(bits) to double")
            let r = fresh("%fr")
            emit("  \(r) = call double @\(name)(double \(d))")
            let out = fresh("%fo")
            emit("  \(out) = bitcast double \(r) to i64")
            emit("  store i64 \(out), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Math" || owner == "java/lang/StrictMath" {
            if name == "abs", descriptor == "(I)I" {
                let v = try popIntSlot(depth: &depth)
                let r = fresh("%abs")
                emit("  \(r) = call i32 @spacebound_math_abs_i(i32 \(v))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "abs", descriptor == "(J)J" {
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%absl")
                emit("  \(r) = call i64 @spacebound_math_abs_l(i64 \(v))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "abs", descriptor == "(F)F" {
                let v = try popIntSlot(depth: &depth)
                let r = fresh("%absf")
                emit("  \(r) = call i32 @spacebound_math_abs_f(i32 \(v))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "abs", descriptor == "(D)D" {
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%absd")
                emit("  \(r) = call i64 @spacebound_math_abs_d(i64 \(v))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if (name == "min" || name == "max"), descriptor == "(II)I" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let r = fresh("%mm")
                let fn = name == "min" ? "spacebound_math_min_i" : "spacebound_math_max_i"
                emit("  \(r) = call i32 @\(fn)(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                return
            }
            if (name == "min" || name == "max"), descriptor == "(JJ)J" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%mml")
                let fn = name == "min" ? "spacebound_math_min_l" : "spacebound_math_max_l"
                emit("  \(r) = call i64 @\(fn)(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if (name == "min" || name == "max"), descriptor == "(DD)D" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%mmd")
                let fn = name == "min" ? "spacebound_math_min_d" : "spacebound_math_max_d"
                emit("  \(r) = call i64 @\(fn)(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "sqrt", descriptor == "(D)D" {
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%sq")
                emit("  \(r) = call i64 @spacebound_math_sqrt(i64 \(v))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "pow", descriptor == "(DD)D" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%pw")
                emit("  \(r) = call i64 @spacebound_math_pow(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "round", descriptor == "(D)J" {
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%rd")
                emit("  \(r) = call i64 @spacebound_math_round_d(i64 \(v))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "round", descriptor == "(F)I" {
                let v = try popIntSlot(depth: &depth)
                let r = fresh("%rf")
                emit("  \(r) = call i32 @spacebound_math_round_f(i32 \(v))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "signum", descriptor == "(F)F" {
                let v = try popIntSlot(depth: &depth)
                let r = fresh("%sf")
                emit("  \(r) = call i32 @spacebound_math_signum_f(i32 \(v))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "copySign", descriptor == "(DD)D" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%cs")
                emit("  \(r) = call i64 @spacebound_math_copysign(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "scalb", descriptor == "(DI)D" {
                let scale = try popIntSlot(depth: &depth)
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%sc")
                emit("  \(r) = call i64 @spacebound_math_scalb(i64 \(v), i32 \(scale))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if (name == "floorDiv" || name == "floorMod"), descriptor == "(II)I" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let r = fresh("%fd")
                let fn = name == "floorDiv" ? "spacebound_math_floor_div_i" : "spacebound_math_floor_mod_i"
                emit("  \(r) = call i32 @\(fn)(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "floorDiv" || name == "floorMod"), descriptor == "(JJ)J" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%fdl")
                let fn = name == "floorDiv" ? "spacebound_math_floor_div_l" : "spacebound_math_floor_mod_l"
                emit("  \(r) = call i64 @\(fn)(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "multiplyExact", descriptor == "(II)I" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let r = fresh("%mx")
                emit("  \(r) = call i32 @spacebound_math_mul_exact_i(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "multiplyExact", descriptor == "(JJ)J" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%mxl")
                emit("  \(r) = call i64 @spacebound_math_mul_exact_l(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "addExact" || name == "subtractExact"), descriptor == "(II)I" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let fn = name == "addExact" ? "spacebound_math_add_exact_i" : "spacebound_math_sub_exact_i"
                let r = fresh("%ex")
                emit("  \(r) = call i32 @\(fn)(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "addExact" || name == "subtractExact"), descriptor == "(JJ)J" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let fn = name == "addExact" ? "spacebound_math_add_exact_l" : "spacebound_math_sub_exact_l"
                let r = fresh("%exl")
                emit("  \(r) = call i64 @\(fn)(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "toIntExact", descriptor == "(J)I" {
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%tie")
                emit("  \(r) = call i32 @spacebound_math_to_int_exact(i64 \(v))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "absExact", descriptor == "(I)I" {
                let v = try popIntSlot(depth: &depth)
                let r = fresh("%ae")
                emit("  \(r) = call i32 @spacebound_math_abs_exact_i(i32 \(v))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "absExact", descriptor == "(J)J" {
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%ael")
                emit("  \(r) = call i64 @spacebound_math_abs_exact_l(i64 \(v))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "incrementExact" || name == "decrementExact" || name == "negateExact"),
                descriptor == "(I)I" {
                let v = try popIntSlot(depth: &depth)
                let fn = name == "incrementExact" ? "spacebound_math_inc_exact_i"
                    : name == "decrementExact" ? "spacebound_math_dec_exact_i" : "spacebound_math_neg_exact_i"
                let r = fresh("%idn")
                emit("  \(r) = call i32 @\(fn)(i32 \(v))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "incrementExact" || name == "decrementExact" || name == "negateExact"),
                descriptor == "(J)J" {
                let v = try popLongSlot(depth: &depth)
                let fn = name == "incrementExact" ? "spacebound_math_inc_exact_l"
                    : name == "decrementExact" ? "spacebound_math_dec_exact_l" : "spacebound_math_neg_exact_l"
                let r = fresh("%idnl")
                emit("  \(r) = call i64 @\(fn)(i64 \(v))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "ceilDiv" || name == "ceilMod"), descriptor == "(II)I" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let fn = name == "ceilDiv" ? "spacebound_math_ceil_div_i" : "spacebound_math_ceil_mod_i"
                let r = fresh("%cdv")
                emit("  \(r) = call i32 @\(fn)(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "clamp", descriptor == "(JII)I" {
                let hi = try popIntSlot(depth: &depth)
                let lo = try popIntSlot(depth: &depth)
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%clp")
                emit("  \(r) = call i32 @spacebound_math_clamp_lii(i64 \(v), i32 \(lo), i32 \(hi))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "copySign", descriptor == "(FF)F" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let r = fresh("%csf")
                emit("  \(r) = call i32 @spacebound_math_copysign_f(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                return
            }
            if (name == "rint" || name == "ulp" || name == "nextUp" || name == "nextDown"),
                descriptor == "(D)D" {
                let v = try popLongSlot(depth: &depth)
                let fn = name == "rint" ? "spacebound_math_rint"
                    : name == "ulp" ? "spacebound_math_ulp"
                    : name == "nextUp" ? "spacebound_math_next_up" : "spacebound_math_next_down"
                let r = fresh("%mdu")
                emit("  \(r) = call i64 @\(fn)(i64 \(v))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "getExponent", descriptor == "(D)I" {
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%gex")
                emit("  \(r) = call i32 @spacebound_math_get_exponent(i64 \(v))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "nextAfter" || name == "IEEEremainder", descriptor == "(DD)D" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let fn = name == "nextAfter" ? "spacebound_math_next_after" : "spacebound_math_ieee_rem"
                let r = fresh("%mdb")
                emit("  \(r) = call i64 @\(fn)(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "fma", descriptor == "(DDD)D" {
                let c = try popLongSlot(depth: &depth)
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%fma")
                emit("  \(r) = call i64 @spacebound_math_fma(i64 \(a), i64 \(b), i64 \(c))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "fma", descriptor == "(FFF)F" {
                let c = try popIntSlot(depth: &depth)
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let r = fresh("%fmaf")
                emit("  \(r) = call i32 @spacebound_math_fma_f(i32 \(a), i32 \(b), i32 \(c))")
                pushIntValue(r, depth: &depth)
                return
            }
            if (name == "min" || name == "max"), descriptor == "(FF)F" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let fn = name == "min" ? "spacebound_math_min_f" : "spacebound_math_max_f"
                let r = fresh("%mmf")
                emit("  \(r) = call i32 @\(fn)(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "clamp", descriptor == "(JJJ)J" {
                let hi = try popLongSlot(depth: &depth)
                let lo = try popLongSlot(depth: &depth)
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%clpl")
                emit("  \(r) = call i64 @spacebound_math_clamp_lll(i64 \(v), i64 \(lo), i64 \(hi))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "clamp", descriptor == "(DDD)D" {
                let hi = try popLongSlot(depth: &depth)
                let lo = try popLongSlot(depth: &depth)
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%clpd")
                emit("  \(r) = call i64 @spacebound_math_clamp_ddd(i64 \(v), i64 \(lo), i64 \(hi))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "clamp", descriptor == "(FFF)F" {
                let hi = try popIntSlot(depth: &depth)
                let lo = try popIntSlot(depth: &depth)
                let v = try popIntSlot(depth: &depth)
                let r = fresh("%clpf")
                emit("  \(r) = call i32 @spacebound_math_clamp_fff(i32 \(v), i32 \(lo), i32 \(hi))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "floorDiv" || name == "ceilDiv"), descriptor == "(JI)J" {
                let b32 = try popIntSlot(depth: &depth)
                let b = fresh("%dib")
                emit("  \(b) = sext i32 \(b32) to i64")
                let a = try popLongSlot(depth: &depth)
                let fn = name == "floorDiv" ? "spacebound_math_floor_div_l" : "spacebound_math_ceil_div_l"
                let r = fresh("%fdji")
                emit("  \(r) = call i64 @\(fn)(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "floorMod" || name == "ceilMod"), descriptor == "(JI)I" {
                let b32 = try popIntSlot(depth: &depth)
                let b = fresh("%mib")
                emit("  \(b) = sext i32 \(b32) to i64")
                let a = try popLongSlot(depth: &depth)
                let fn = name == "floorMod" ? "spacebound_math_floor_mod_l" : "spacebound_math_ceil_mod_l"
                let wide = fresh("%fmji")
                emit("  \(wide) = call i64 @\(fn)(i64 \(a), i64 \(b))")
                let r = fresh("%fmjt")
                emit("  \(r) = trunc i64 \(wide) to i32")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if (name == "ceilDiv" || name == "ceilMod"), descriptor == "(JJ)J" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let fn = name == "ceilDiv" ? "spacebound_math_ceil_div_l" : "spacebound_math_ceil_mod_l"
                let r = fresh("%cdjl")
                emit("  \(r) = call i64 @\(fn)(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "multiplyExact", descriptor == "(JI)J" {
                let b = try popIntSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%mxli")
                emit("  \(r) = call i64 @spacebound_math_mul_exact_li(i64 \(a), i32 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "multiplyFull", descriptor == "(II)J" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let r = fresh("%mulf")
                emit("  \(r) = call i64 @spacebound_math_mul_full(i32 \(a), i32 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "multiplyHigh", descriptor == "(JJ)J" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%mulh")
                emit("  \(r) = call i64 @spacebound_math_mul_high(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "divideExact", descriptor == "(II)I" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let r = fresh("%dx")
                emit("  \(r) = call i32 @spacebound_math_div_exact_i(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "divideExact", descriptor == "(JJ)J" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%dxl")
                emit("  \(r) = call i64 @spacebound_math_div_exact_l(i64 \(a), i64 \(b))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "floorDivExact" || name == "ceilDivExact", descriptor == "(II)I" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let fn = name == "floorDivExact"
                    ? "spacebound_math_floor_div_exact_i" : "spacebound_math_ceil_div_exact_i"
                let r = fresh("%dxe")
                emit("  \(r) = call i32 @\(fn)(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "ulp", descriptor == "(F)F" {
                let v = try popIntSlot(depth: &depth)
                let r = fresh("%ulpf")
                emit("  \(r) = call i32 @spacebound_math_ulp_f(i32 \(v))")
                pushIntValue(r, depth: &depth)
                return
            }
            let unary: [String: Int] = [
                "sin": 1, "cos": 2, "tan": 3, "log10": 4, "exp": 5, "cbrt": 6, "signum": 7,
                "toRadians": 8, "toDegrees": 9, "asin": 10, "acos": 11, "atan": 12,
                "sinh": 13, "cosh": 14, "tanh": 15,
            ]
            if let op = unary[name], descriptor == "(D)D" {
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%mu")
                emit("  \(r) = call i64 @spacebound_math_unary(i64 \(v), i32 \(op))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if (name == "hypot" || name == "atan2"), descriptor == "(DD)D" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%mb")
                let op = name == "hypot" ? 1 : 2
                emit("  \(r) = call i64 @spacebound_math_binary(i64 \(a), i64 \(b), i32 \(op))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
        }
        if insn.opcode != .invokestatic, owner.hasPrefix("["), name == "clone",
            descriptor == "()Ljava/lang/Object;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let copy = fresh("%cl")
            emit("  \(copy) = call ptr @spacebound_array_clone(ptr \(recv))")
            pushPtr(copy, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if owner == "java/lang/String" {
            switch (name, descriptor) {
            case ("length", "()I"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_length(ptr \(recv))")
                pushIntValue(r, depth: &depth)
            case ("charAt", "(I)C"):
                let idx = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_charat(ptr \(recv), i32 \(idx))")
                pushIntValue(r, depth: &depth)
            case ("concat", "(Ljava/lang/String;)Ljava/lang/String;"):
                let arg = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_concat(ptr \(recv), ptr \(arg))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
            case ("equals", "(Ljava/lang/Object;)Z"):
                let arg = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_equals(ptr \(recv), ptr \(arg))")
                pushIntValue(r, depth: &depth)
            case ("isEmpty", "()Z"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let n = fresh("%n")
                emit("  \(n) = call i32 @spacebound_string_length(ptr \(recv))")
                let r = fresh("%r")
                emit("  \(r) = icmp eq i32 \(n), 0")
                let e = fresh("%e")
                emit("  \(e) = zext i1 \(r) to i32")
                pushIntValue(e, depth: &depth)
            case ("isBlank", "()Z"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_isblank(ptr \(recv))")
                pushIntValue(r, depth: &depth)
            case ("hashCode", "()I"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_hash(ptr \(recv))")
                pushIntValue(r, depth: &depth)
            case ("toString", "()Ljava/lang/String;"):
                // A String is already a String: return the receiver itself.
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                pushPtr(recv, depth: &depth)
            case ("indexOf", "(I)I"):
                let ch = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_indexof(ptr \(recv), i32 \(ch), i32 0)")
                pushIntValue(r, depth: &depth)
            case ("indexOf", "(II)I"):
                let from = try popIntSlot(depth: &depth)
                let ch = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_indexof(ptr \(recv), i32 \(ch), i32 \(from))")
                pushIntValue(r, depth: &depth)
            case ("substring", "(I)Ljava/lang/String;"):
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let n = fresh("%n")
                emit("  \(n) = call i32 @spacebound_string_length(ptr \(recv))")
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_substring(ptr \(recv), i32 \(begin), i32 \(n))")
                pushPtr(r, depth: &depth)
            case ("substring", "(II)Ljava/lang/String;"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_substring(ptr \(recv), i32 \(begin), i32 \(end))")
                pushPtr(r, depth: &depth)
            case ("toCharArray", "()[C"):
                // JDK toCharArray reads String.value. Spacebound strings are
                // UTF-8, so the char[] is decoded from that representation.
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_to_chars(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("startsWith", "(Ljava/lang/String;)Z"):
                let prefix = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_starts_with(ptr \(recv), ptr \(prefix), i32 0)")
                pushIntValue(r, depth: &depth)
            case ("startsWith", "(Ljava/lang/String;I)Z"):
                let offset = try popIntSlot(depth: &depth)
                let prefix = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_starts_with(ptr \(recv), ptr \(prefix), i32 \(offset))")
                pushIntValue(r, depth: &depth)
            case ("endsWith", "(Ljava/lang/String;)Z"):
                let suffix = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_ends_with(ptr \(recv), ptr \(suffix))")
                pushIntValue(r, depth: &depth)
            case ("contains", "(Ljava/lang/CharSequence;)Z"):
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_contains(ptr \(recv), ptr \(part))")
                pushIntValue(r, depth: &depth)
            case ("compareTo", "(Ljava/lang/String;)I"):
                let other = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_compare(ptr \(recv), ptr \(other))")
                pushIntValue(r, depth: &depth)
            case ("equalsIgnoreCase", "(Ljava/lang/String;)Z"):
                let other = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_equals_ignore_case(ptr \(recv), ptr \(other))")
                pushIntValue(r, depth: &depth)
            case ("compareToIgnoreCase", "(Ljava/lang/String;)I"):
                let other = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_compare_ignore_case(ptr \(recv), ptr \(other))")
                pushIntValue(r, depth: &depth)
            case ("trim", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_trim(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("strip", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_strip(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("toLowerCase", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_lower(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("toUpperCase", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_upper(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("indexOf", "(Ljava/lang/String;)I"):
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_indexof_str(ptr \(recv), ptr \(part), i32 0)")
                pushIntValue(r, depth: &depth)
            case ("indexOf", "(Ljava/lang/String;I)I"):
                let from = try popIntSlot(depth: &depth)
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_indexof_str(ptr \(recv), ptr \(part), i32 \(from))")
                pushIntValue(r, depth: &depth)
            case ("lastIndexOf", "(Ljava/lang/String;)I"):
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call i32 @spacebound_string_last_indexof_str(ptr \(recv), ptr \(part))")
                pushIntValue(r, depth: &depth)
            case ("lastIndexOf", "(I)I"):
                let ch = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%lic")
                emit("  \(r) = call i32 @spacebound_string_last_indexof_char(ptr \(recv), i32 \(ch), i32 2147483647)")
                pushIntValue(r, depth: &depth)
            case ("lastIndexOf", "(II)I"):
                let from = try popIntSlot(depth: &depth)
                let ch = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%lif")
                emit("  \(r) = call i32 @spacebound_string_last_indexof_char(ptr \(recv), i32 \(ch), i32 \(from))")
                pushIntValue(r, depth: &depth)
            case ("replace", "(CC)Ljava/lang/String;"):
                let newCh = try popIntSlot(depth: &depth)
                let oldCh = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_replace_char(ptr \(recv), i32 \(oldCh), i32 \(newCh))")
                pushPtr(r, depth: &depth)
            case ("replace", "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Ljava/lang/String;"):
                let repl = try popRefSlot(depth: &depth)
                let target = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_replace_seq(ptr \(recv), ptr \(target), ptr \(repl))")
                pushPtr(r, depth: &depth)
            case ("split", "(Ljava/lang/String;)[Ljava/lang/String;"):
                let regex = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sp")
                emit("  \(r) = call ptr @spacebound_string_split(ptr \(recv), ptr \(regex), i32 0)")
                pushPtr(r, depth: &depth)
            case ("split", "(Ljava/lang/String;I)[Ljava/lang/String;"):
                let limit = try popIntSlot(depth: &depth)
                let regex = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%spl")
                emit("  \(r) = call ptr @spacebound_string_split(ptr \(recv), ptr \(regex), i32 \(limit))")
                pushPtr(r, depth: &depth)
            case ("getBytes", "()[B"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%gb")
                emit("  \(r) = call ptr @spacebound_string_get_bytes(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("contentEquals", "(Ljava/lang/CharSequence;)Z"):
                let other = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ce")
                emit("  \(r) = call i32 @spacebound_string_content_equals(ptr \(recv), ptr \(other))")
                pushIntValue(r, depth: &depth)
            case ("regionMatches", "(ILjava/lang/String;II)Z"):
                let len = try popIntSlot(depth: &depth)
                let ooff = try popIntSlot(depth: &depth)
                let other = try popRefSlot(depth: &depth)
                let toff = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%rm")
                emit("  \(r) = call i32 @spacebound_string_region_matches(ptr \(recv), i32 \(toff), ptr \(other), i32 \(ooff), i32 \(len))")
                pushIntValue(r, depth: &depth)
            case ("regionMatches", "(ZILjava/lang/String;II)Z"):
                let len = try popIntSlot(depth: &depth)
                let ooff = try popIntSlot(depth: &depth)
                let other = try popRefSlot(depth: &depth)
                let toff = try popIntSlot(depth: &depth)
                let ignore = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%rmf")
                emit("  \(r) = call i32 @spacebound_string_region_matches_fold(ptr \(recv), i32 \(ignore), i32 \(toff), ptr \(other), i32 \(ooff), i32 \(len))")
                pushIntValue(r, depth: &depth)
            case ("indent", "(I)Ljava/lang/String;"):
                let n = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ind")
                emit("  \(r) = call ptr @spacebound_string_indent(ptr \(recv), i32 \(n))")
                pushPtr(r, depth: &depth)
            case ("stripLeading", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sl")
                emit("  \(r) = call ptr @spacebound_string_strip_leading(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("stripTrailing", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%st")
                emit("  \(r) = call ptr @spacebound_string_strip_trailing(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("codePointAt", "(I)I"):
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%cp")
                emit("  \(r) = call i32 @spacebound_string_code_point_at(ptr \(recv), i32 \(index))")
                pushIntValue(r, depth: &depth)
            case ("codePointBefore", "(I)I"):
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%cpb")
                emit("  \(r) = call i32 @spacebound_string_code_point_before(ptr \(recv), i32 \(index))")
                pushIntValue(r, depth: &depth)
            case ("codePointCount", "(II)I"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%cpc")
                emit("  \(r) = call i32 @spacebound_string_code_point_count(ptr \(recv), i32 \(begin), i32 \(end))")
                pushIntValue(r, depth: &depth)
            case ("offsetByCodePoints", "(II)I"):
                let offset = try popIntSlot(depth: &depth)
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%obc")
                emit("  \(r) = call i32 @spacebound_string_offset_by_cp(ptr \(recv), i32 \(index), i32 \(offset))")
                pushIntValue(r, depth: &depth)
            case ("intern", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%inr")
                emit("  \(r) = call ptr @spacebound_string_intern(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("matches", "(Ljava/lang/String;)Z"):
                let regex = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%mch")
                emit("  \(r) = call i32 @spacebound_string_matches(ptr \(recv), ptr \(regex))")
                pushIntValue(r, depth: &depth)
            case ("replaceAll", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"):
                let repl = try popRefSlot(depth: &depth)
                let regex = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%rpa")
                emit("  \(r) = call ptr @spacebound_string_replace_all(ptr \(recv), ptr \(regex), ptr \(repl))")
                pushPtr(r, depth: &depth)
            case ("replaceFirst", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"):
                let repl = try popRefSlot(depth: &depth)
                let regex = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%rpf")
                emit("  \(r) = call ptr @spacebound_string_replace_first(ptr \(recv), ptr \(regex), ptr \(repl))")
                pushPtr(r, depth: &depth)
            case ("getBytes", "(Ljava/lang/String;)[B"):
                let charset = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%gbc")
                emit("  \(r) = call ptr @spacebound_string_get_bytes_charset(ptr \(recv), ptr \(charset))")
                pushPtr(r, depth: &depth)
            case ("getBytes", "(Ljava/nio/charset/Charset;)[B"):
                let charset = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%gbcs")
                emit("  \(r) = call ptr @spacebound_string_get_bytes_cs(ptr \(recv), ptr \(charset))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
            case ("stripIndent", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sid")
                emit("  \(r) = call ptr @spacebound_string_strip_indent(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("translateEscapes", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%tes")
                emit("  \(r) = call ptr @spacebound_string_translate_escapes(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("transform", "(Ljava/util/function/Function;)Ljava/lang/Object;"):
                let fn = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let slot = vtableIndex(
                    of: "apply", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", in: context) ?? -1
                let r = fresh("%xfm")
                emit("  \(r) = call ptr @spacebound_string_transform(ptr \(recv), ptr \(fn), i32 \(slot))")
                pushPtr(r, depth: &depth)
            case ("join", "(Ljava/lang/CharSequence;[Ljava/lang/CharSequence;)Ljava/lang/String;"):
                let parts = try popRefSlot(depth: &depth)
                let delim = try popRefSlot(depth: &depth)
                let r = fresh("%jn")
                emit("  \(r) = call ptr @spacebound_string_join_seq(ptr \(delim), ptr \(parts))")
                pushPtr(r, depth: &depth)
            case ("repeat", "(I)Ljava/lang/String;"):
                // JDK repeat reads String.value. Repeat the UTF-8 bytes instead.
                let count = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_repeat(ptr \(recv), i32 \(count))")
                pushPtr(r, depth: &depth)
            case ("getChars", "(II[CI)V"):
                let dstBegin = try popIntSlot(depth: &depth)
                let dst = try popRefSlot(depth: &depth)
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_string_get_chars(ptr \(recv), i32 \(begin), i32 \(end), ptr \(dst), i32 \(dstBegin))")
            case ("subSequence", "(II)Ljava/lang/CharSequence;"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ssq")
                emit("  \(r) = call ptr @spacebound_string_substring(ptr \(recv), i32 \(begin), i32 \(end))")
                pushPtr(r, depth: &depth)
            case ("lastIndexOf", "(Ljava/lang/String;I)I"):
                let from = try popIntSlot(depth: &depth)
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%lifr")
                emit("  \(r) = call i32 @spacebound_string_last_indexof_from(ptr \(recv), ptr \(part), i32 \(from))")
                pushIntValue(r, depth: &depth)
            case ("indexOf", "(Ljava/lang/String;II)I"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ior")
                emit("  \(r) = call i32 @spacebound_string_indexof_range(ptr \(recv), ptr \(part), i32 \(begin), i32 \(end))")
                pushIntValue(r, depth: &depth)
            case ("indexOf", "(III)I"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let ch = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ioc")
                emit("  \(r) = call i32 @spacebound_string_indexof_cp_range(ptr \(recv), i32 \(ch), i32 \(begin), i32 \(end))")
                pushIntValue(r, depth: &depth)
            case ("splitWithDelimiters", "(Ljava/lang/String;I)[Ljava/lang/String;"):
                let limit = try popIntSlot(depth: &depth)
                let regex = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%swd")
                emit("  \(r) = call ptr @spacebound_string_split_delims(ptr \(recv), ptr \(regex), i32 \(limit))")
                pushPtr(r, depth: &depth)
            case ("contentEquals", "(Ljava/lang/StringBuffer;)Z"):
                let other = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%ceb")
                emit("  \(r) = call i32 @spacebound_string_content_equals(ptr \(recv), ptr \(other))")
                pushIntValue(r, depth: &depth)
            case ("<init>", "([BB)V"):
                // Coder 0 copies the byte array. Coder 1 throws: packed
                // UTF-16 does not fit a length-prefixed byte string.
                let coder = try popIntSlot(depth: &depth)
                let bytes = try popRefSlot(depth: &depth)
                let dummy = try popRefSlot(depth: &depth)
                let real = fresh("%ns")
                emit("  \(real) = call ptr @spacebound_string_from_bytes_and_coder(ptr \(bytes), i32 \(coder))")
                try replaceUninitializedString(dummy, with: real, depth: depth, at: insn.offset)
            case ("<init>", "([C)V"), ("<init>", "([CII)V"):
                // A fresh string, never an interned or shared one.
                let real = fresh("%ns")
                if descriptor == "([CII)V" {
                    let count = try popIntSlot(depth: &depth)
                    let start = try popIntSlot(depth: &depth)
                    let chars = try popRefSlot(depth: &depth)
                    emit("  \(real) = call ptr @spacebound_string_valueof_chars_range(ptr \(chars), i32 \(start), i32 \(count))")
                } else {
                    let chars = try popRefSlot(depth: &depth)
                    emit("  \(real) = call ptr @spacebound_string_valueof_chars(ptr \(chars))")
                }
                let dummy = try popRefSlot(depth: &depth)
                try replaceUninitializedString(dummy, with: real, depth: depth, at: insn.offset)
            case ("<init>", _):
                try emitStringInit(descriptor: descriptor, parsed: parsed, depth: &depth, offset: insn.offset)
            case ("toLowerCase", "(Ljava/util/Locale;)Ljava/lang/String;"),
                ("toUpperCase", "(Ljava/util/Locale;)Ljava/lang/String;"):
                let locale = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_string_case_locale(ptr \(recv), ptr \(locale), i32 \(name == "toUpperCase" ? 1 : 0))")
                pushPtr(r, depth: &depth)
            default:
                throw fail("unsupported String method \(name)\(descriptor)")
            }
            emitPendingCheck(at: insn.offset)
            return
        }
        if owner == "java/lang/StringBuilder" {
            switch (name, descriptor) {
            case ("<init>", "()V"):
                _ = try popSlot(depth: &depth) // fresh receiver, already allocated
            case ("<init>", "(I)V"):
                let cap = try popIntSlot(depth: &depth)
                let recv = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_sb_init_capacity(ptr \(recv), i32 \(cap))")
            case ("<init>", "(Ljava/lang/String;)V"):
                let arg = try popRefSlot(depth: &depth)
                let recv = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_sb_init_string(ptr \(recv), ptr \(arg))")
            case ("append", "(Ljava/lang/String;)Ljava/lang/StringBuilder;"):
                let arg = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_string(ptr \(recv), ptr \(arg))")
                pushPtr(recv, depth: &depth)
            case ("append", "(I)Ljava/lang/StringBuilder;"):
                let a = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_int(ptr \(recv), i32 \(a))")
                pushPtr(recv, depth: &depth)
            case ("append", "(J)Ljava/lang/StringBuilder;"):
                let a = try popLongSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_long(ptr \(recv), i64 \(a))")
                pushPtr(recv, depth: &depth)
            case ("append", "(F)Ljava/lang/StringBuilder;"):
                let bits = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let text = fresh("%sf")
                emit("  \(text) = call ptr @spacebound_string_valueof_float(i32 \(bits))")
                emit("  call void @spacebound_sb_append_string(ptr \(recv), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("append", "(D)Ljava/lang/StringBuilder;"):
                let bits = try popLongSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let text = fresh("%sd")
                emit("  \(text) = call ptr @spacebound_string_valueof_double(i64 \(bits))")
                emit("  call void @spacebound_sb_append_string(ptr \(recv), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("append", "(Z)Ljava/lang/StringBuilder;"):
                let a = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let b = fresh("%b")
                emit("  \(b) = and i32 \(a), 1")
                emit("  call void @spacebound_sb_append_bool(ptr \(recv), i32 \(b))")
                pushPtr(recv, depth: &depth)
            case ("append", "(C)Ljava/lang/StringBuilder;"):
                let a = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_char(ptr \(recv), i32 \(a))")
                pushPtr(recv, depth: &depth)
            case ("append", "(Ljava/lang/Object;)Ljava/lang/StringBuilder;"):
                let a = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let s = try emitValueOfObject(a, offset: insn.offset)
                emit("  call void @spacebound_sb_append_string(ptr \(recv), ptr \(s))")
                pushPtr(recv, depth: &depth)
            case ("append", "(Ljava/lang/CharSequence;)Ljava/lang/StringBuilder;"),
                ("append", "(Ljava/lang/StringBuffer;)Ljava/lang/StringBuilder;"),
                ("append", "(Ljava/lang/CharSequence;)Ljava/lang/Appendable;"):
                let cs = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_charsequence(ptr \(recv), ptr \(cs))")
                pushPtr(recv, depth: &depth)
            case ("append", "([C)Ljava/lang/StringBuilder;"):
                let chars = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_chars(ptr \(recv), ptr \(chars))")
                pushPtr(recv, depth: &depth)
            case ("append", "([CII)Ljava/lang/StringBuilder;"):
                let len = try popIntSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let chars = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_chars_range(ptr \(recv), ptr \(chars), i32 \(offset), i32 \(len))")
                pushPtr(recv, depth: &depth)
            case ("append", "(Ljava/lang/CharSequence;II)Ljava/lang/StringBuilder;"):
                let end = try popIntSlot(depth: &depth)
                let start = try popIntSlot(depth: &depth)
                let cs = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_subsequence(ptr \(recv), ptr \(cs), i32 \(start), i32 \(end))")
                pushPtr(recv, depth: &depth)
            case ("length", "()I"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let n = fresh("%n")
                emit("  \(n) = call i32 @spacebound_sb_length(ptr \(recv))")
                pushIntValue(n, depth: &depth)
            case ("setLength", "(I)V"):
                let newLen = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_set_length(ptr \(recv), i32 \(newLen))")
            case ("charAt", "(I)C"):
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let ch = fresh("%ch")
                emit("  \(ch) = call i32 @spacebound_sb_charat(ptr \(recv), i32 \(index))")
                pushIntValue(ch, depth: &depth)
            case ("setCharAt", "(IC)V"):
                let ch = try popIntSlot(depth: &depth)
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_set_charat(ptr \(recv), i32 \(index), i32 \(ch))")
            case ("repeat", "(II)Ljava/lang/StringBuilder;"):
                let count = try popIntSlot(depth: &depth)
                let codePoint = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_repeat(ptr \(recv), i32 \(codePoint), i32 \(count))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(ILjava/lang/String;)Ljava/lang/StringBuilder;"):
                let text = try popRefSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_insert_string(ptr \(recv), i32 \(offset), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(IC)Ljava/lang/StringBuilder;"):
                let ch = try popIntSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_insert_char(ptr \(recv), i32 \(offset), i32 \(ch))")
                pushPtr(recv, depth: &depth)
            case ("appendCodePoint", "(I)Ljava/lang/StringBuilder;"):
                let cp = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_code_point(ptr \(recv), i32 \(cp))")
                pushPtr(recv, depth: &depth)
            case ("deleteCharAt", "(I)Ljava/lang/StringBuilder;"):
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_delete_char(ptr \(recv), i32 \(index))")
                pushPtr(recv, depth: &depth)
            case ("reverse", "()Ljava/lang/StringBuilder;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_reverse(ptr \(recv))")
                pushPtr(recv, depth: &depth)
            case ("substring", "(I)Ljava/lang/String;"):
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let n = fresh("%sbn")
                emit("  \(n) = call i32 @spacebound_sb_length(ptr \(recv))")
                let r = fresh("%sbs")
                emit("  \(r) = call ptr @spacebound_sb_substring(ptr \(recv), i32 \(begin), i32 \(n))")
                pushPtr(r, depth: &depth)
            case ("substring", "(II)Ljava/lang/String;"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbs2")
                emit("  \(r) = call ptr @spacebound_sb_substring(ptr \(recv), i32 \(begin), i32 \(end))")
                pushPtr(r, depth: &depth)
            case ("indexOf", "(Ljava/lang/String;)I"):
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbi")
                emit("  \(r) = call i32 @spacebound_sb_indexof(ptr \(recv), ptr \(part))")
                pushIntValue(r, depth: &depth)
            case ("delete", "(II)Ljava/lang/StringBuilder;"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_delete(ptr \(recv), i32 \(begin), i32 \(end))")
                pushPtr(recv, depth: &depth)
            case ("replace", "(IILjava/lang/String;)Ljava/lang/StringBuilder;"):
                let text = try popRefSlot(depth: &depth)
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_replace(ptr \(recv), i32 \(begin), i32 \(end), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(II)Ljava/lang/StringBuilder;"):
                let value = try popIntSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_insert_int(ptr \(recv), i32 \(offset), i32 \(value))")
                pushPtr(recv, depth: &depth)
            case ("capacity", "()I"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbc")
                emit("  \(r) = call i32 @spacebound_sb_capacity(ptr \(recv))")
                pushIntValue(r, depth: &depth)
            case ("lastIndexOf", "(Ljava/lang/String;)I"):
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbl")
                emit("  \(r) = call i32 @spacebound_sb_last_indexof(ptr \(recv), ptr \(part))")
                pushIntValue(r, depth: &depth)
            case ("indexOf", "(Ljava/lang/String;I)I"):
                let from = try popIntSlot(depth: &depth)
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbf")
                emit("  \(r) = call i32 @spacebound_sb_indexof_from(ptr \(recv), ptr \(part), i32 \(from))")
                pushIntValue(r, depth: &depth)
            case ("compareTo", "(Ljava/lang/StringBuilder;)I"), ("compareTo", "(Ljava/lang/Object;)I"):
                let other = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbcp")
                emit("  \(r) = call i32 @spacebound_sb_compare(ptr \(recv), ptr \(other))")
                pushIntValue(r, depth: &depth)
            case ("toString", "()Ljava/lang/String;"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%r")
                emit("  \(r) = call ptr @spacebound_sb_tostring(ptr \(recv))")
                pushPtr(r, depth: &depth)
            case ("<init>", "(Ljava/lang/CharSequence;)V"):
                let cs = try popRefSlot(depth: &depth)
                let recv = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_sb_init_cs(ptr \(recv), ptr \(cs))")
            case ("ensureCapacity", "(I)V"):
                let minimum = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_ensure_capacity(ptr \(recv), i32 \(minimum))")
            case ("trimToSize", "()V"):
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_trim(ptr \(recv))")
            case ("getChars", "(II[CI)V"):
                let dstBegin = try popIntSlot(depth: &depth)
                let dst = try popRefSlot(depth: &depth)
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_get_chars(ptr \(recv), i32 \(begin), i32 \(end), ptr \(dst), i32 \(dstBegin))")
            case ("subSequence", "(II)Ljava/lang/CharSequence;"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbsq")
                emit("  \(r) = call ptr @spacebound_sb_substring(ptr \(recv), i32 \(begin), i32 \(end))")
                pushPtr(r, depth: &depth)
            case ("lastIndexOf", "(Ljava/lang/String;I)I"):
                let from = try popIntSlot(depth: &depth)
                let part = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sblf")
                emit("  \(r) = call i32 @spacebound_sb_last_indexof_from(ptr \(recv), ptr \(part), i32 \(from))")
                pushIntValue(r, depth: &depth)
            case ("repeat", "(Ljava/lang/CharSequence;I)Ljava/lang/StringBuilder;"):
                let count = try popIntSlot(depth: &depth)
                let cs = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_repeat_cs(ptr \(recv), ptr \(cs), i32 \(count))")
                pushPtr(recv, depth: &depth)
            case ("codePointAt", "(I)I"):
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbcp")
                emit("  \(r) = call i32 @spacebound_sb_code_point_at(ptr \(recv), i32 \(index))")
                pushIntValue(r, depth: &depth)
            case ("codePointBefore", "(I)I"):
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbcpb")
                emit("  \(r) = call i32 @spacebound_sb_code_point_before(ptr \(recv), i32 \(index))")
                pushIntValue(r, depth: &depth)
            case ("codePointCount", "(II)I"):
                let end = try popIntSlot(depth: &depth)
                let begin = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbcpc")
                emit("  \(r) = call i32 @spacebound_sb_code_point_count(ptr \(recv), i32 \(begin), i32 \(end))")
                pushIntValue(r, depth: &depth)
            case ("offsetByCodePoints", "(II)I"):
                let offset = try popIntSlot(depth: &depth)
                let index = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%sbobc")
                emit("  \(r) = call i32 @spacebound_sb_offset_by_cp(ptr \(recv), i32 \(index), i32 \(offset))")
                pushIntValue(r, depth: &depth)
            case ("insert", "(ILjava/lang/Object;)Ljava/lang/StringBuilder;"):
                let obj = try popRefSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let text = try emitValueOfObject(obj, offset: insn.offset)
                emit("  call void @spacebound_sb_insert_text(ptr \(recv), i32 \(offset), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(IZ)Ljava/lang/StringBuilder;"):
                let value = try popIntSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let bit = fresh("%ib")
                emit("  \(bit) = and i32 \(value), 1")
                let text = fresh("%ibt")
                emit("  \(text) = call ptr @spacebound_string_valueof_bool(i32 \(bit))")
                emit("  call void @spacebound_sb_insert_text(ptr \(recv), i32 \(offset), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(IJ)Ljava/lang/StringBuilder;"):
                let value = try popLongSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let text = fresh("%ilt")
                emit("  \(text) = call ptr @spacebound_string_valueof_long(i64 \(value))")
                emit("  call void @spacebound_sb_insert_text(ptr \(recv), i32 \(offset), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(IF)Ljava/lang/StringBuilder;"):
                let bits = try popIntSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let text = fresh("%ift")
                emit("  \(text) = call ptr @spacebound_string_valueof_float(i32 \(bits))")
                emit("  call void @spacebound_sb_insert_text(ptr \(recv), i32 \(offset), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(ID)Ljava/lang/StringBuilder;"):
                let bits = try popLongSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let text = fresh("%idt")
                emit("  \(text) = call ptr @spacebound_string_valueof_double(i64 \(bits))")
                emit("  call void @spacebound_sb_insert_text(ptr \(recv), i32 \(offset), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(I[C)Ljava/lang/StringBuilder;"):
                let chars = try popRefSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_insert_chars(ptr \(recv), i32 \(offset), ptr \(chars), i32 0, i32 0, i32 0)")
                pushPtr(recv, depth: &depth)
            case ("insert", "(I[CII)Ljava/lang/StringBuilder;"):
                let len = try popIntSlot(depth: &depth)
                let start = try popIntSlot(depth: &depth)
                let chars = try popRefSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_insert_chars(ptr \(recv), i32 \(offset), ptr \(chars), i32 \(start), i32 \(len), i32 1)")
                pushPtr(recv, depth: &depth)
            case ("insert", "(ILjava/lang/CharSequence;)Ljava/lang/StringBuilder;"):
                let text = try emitValueOfObject(try popRefSlot(depth: &depth), offset: insn.offset)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_insert_string(ptr \(recv), i32 \(offset), ptr \(text))")
                pushPtr(recv, depth: &depth)
            case ("insert", "(ILjava/lang/CharSequence;II)Ljava/lang/StringBuilder;"):
                let end = try popIntSlot(depth: &depth)
                let start = try popIntSlot(depth: &depth)
                let cs = try popRefSlot(depth: &depth)
                let offset = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_insert_cs_range(ptr \(recv), i32 \(offset), ptr \(cs), i32 \(start), i32 \(end))")
                pushPtr(recv, depth: &depth)
            default:
                throw fail("unsupported StringBuilder method \(name)\(descriptor)")
            }
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/CharSequence", name == "length", descriptor == "()I" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let n = fresh("%n")
            emit("  \(n) = call i32 @spacebound_cs_length(ptr \(recv))")
            pushIntValue(n, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/CharSequence", name == "charAt", descriptor == "(I)C" {
            let index = try popIntSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let ch = fresh("%ch")
            emit("  \(ch) = call i32 @spacebound_cs_charat(ptr \(recv), i32 \(index))")
            pushIntValue(ch, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/CharSequence", name == "toString",
            descriptor == "()Ljava/lang/String;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let s = fresh("%ts")
            emit("  \(s) = call ptr @spacebound_cs_tostring(ptr \(recv))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/CharSequence", name == "subSequence",
            descriptor == "(II)Ljava/lang/CharSequence;" {
            let end = try popIntSlot(depth: &depth)
            let start = try popIntSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let s = fresh("%ss")
            emit("  \(s) = call ptr @spacebound_cs_subsequence(ptr \(recv), i32 \(start), i32 \(end))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Appendable", name == "append" {
            if descriptor == "(Ljava/lang/CharSequence;)Ljava/lang/Appendable;" {
                let cs = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_charsequence(ptr \(recv), ptr \(cs))")
                pushPtr(recv, depth: &depth)
            } else if descriptor == "(Ljava/lang/CharSequence;II)Ljava/lang/Appendable;" {
                let end = try popIntSlot(depth: &depth)
                let start = try popIntSlot(depth: &depth)
                let cs = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit(
                    "  call void @spacebound_sb_append_subsequence(ptr \(recv), ptr \(cs), i32 \(start), i32 \(end))"
                )
                pushPtr(recv, depth: &depth)
            } else if descriptor == "(C)Ljava/lang/Appendable;" {
                let ch = try popIntSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                emit("  call void @spacebound_sb_append_appendable_char(ptr \(recv), i32 \(ch))")
                pushPtr(recv, depth: &depth)
            } else {
                throw fail("unsupported Appendable method \(name)\(descriptor)")
            }
            emitPendingCheck(at: insn.offset)
            return
        }
        if isIntrinsicException(owner), name == "<init>" {
            if descriptor == "()V" {
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
            } else if descriptor == "(Ljava/lang/String;)V" {
                let msg = try popRefSlot(depth: &depth)
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr \(msg))")
            } else if descriptor == "(Ljava/lang/String;Ljava/lang/Throwable;)V" {
                let cause = try popRefSlot(depth: &depth)
                let msg = try popRefSlot(depth: &depth)
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr \(msg))")
                emit("  call void @spacebound_exception_set_cause(ptr \(recv), ptr \(cause))")
            } else if descriptor == "(Ljava/lang/String;Ljava/lang/Throwable;ZZ)V" {
                let isTraced = try popIntSlot(depth: &depth)
                let isSuppressible = try popIntSlot(depth: &depth)
                let cause = try popRefSlot(depth: &depth)
                let msg = try popRefSlot(depth: &depth)
                let recv = try popRefSlot(depth: &depth)
                declares.insert("declare void @spacebound_exception_init_flags(ptr, i32, i32)")
                emit(
                    "  call void @spacebound_exception_init_flags(ptr \(recv), i32 \(isSuppressible), i32 \(isTraced))")
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr \(msg))")
                emit("  call void @spacebound_exception_set_cause(ptr \(recv), ptr \(cause))")
            } else if descriptor == "(J)V", owner == "java/lang/AssertionError" {
                // AssertionError(long) stores String.valueOf(detailMessage).
                let bits = try popLongSlot(depth: &depth)
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                let msg = fresh("%m")
                emit("  \(msg) = call ptr @spacebound_string_valueof_long(i64 \(bits))")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr \(msg))")
            } else if descriptor == "(I)V", owner == "java/lang/AssertionError" {
                // AssertionError(int) stores String.valueOf(detailMessage).
                let bits = try popIntSlot(depth: &depth)
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                let msg = fresh("%m")
                emit("  \(msg) = call ptr @spacebound_string_valueof_int(i32 \(bits))")
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr \(msg))")
            } else if descriptor == "(Ljava/lang/Object;)V", owner == "java/lang/AssertionError" {
                let arg = try popRefSlot(depth: &depth)
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                let msg = try emitValueOfObject(arg, offset: insn.offset)
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr \(msg))")
            } else if isIndexConstructor(owner: owner, descriptor: descriptor) {
                let index: String
                if descriptor == "(I)V" {
                    index = fresh("%ix")
                    emit("  \(index) = sext i32 \(try popIntSlot(depth: &depth)) to i64")
                } else {
                    index = try popLongSlot(depth: &depth)
                }
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                emit("  call void @spacebound_index_exception_init(ptr \(recv), i64 \(index))")
            } else if owner == invocationTargetException, descriptor == "(Ljava/lang/Throwable;Ljava/lang/String;)V" {
                let msg = try popRefSlot(depth: &depth)
                let cause = try popRefSlot(depth: &depth)
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr \(msg))")
                emit("  call void @spacebound_exception_set_cause(ptr \(recv), ptr \(cause))")
            } else if owner == invocationTargetException || owner == "java/lang/ExceptionInInitializerError",
                descriptor == "(Ljava/lang/Throwable;)V"
            {
                // Unlike other exceptions, they have no message.
                let cause = try popRefSlot(depth: &depth)
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                emit("  call void @spacebound_exception_set_cause(ptr \(recv), ptr \(cause))")
            } else if descriptor == "(Ljava/lang/Throwable;)V" {
                // Throwable(Throwable) sets the message to cause.toString(),
                // or null when the cause is null.
                let cause = try popRefSlot(depth: &depth)
                let rawRecv = try popSlot(depth: &depth)
                let recv = fresh("%o")
                emit("  \(recv) = inttoptr i64 \(rawRecv) to ptr")
                let isNull = fresh("%cz")
                emit("  \(isNull) = icmp eq ptr \(cause), null")
                let nullMsg = fresh("%NMsg")
                let hasCause = fresh("%HCause")
                let initDone = fresh("%IDone")
                emit("  call void @spacebound_exception_fill_trace(ptr \(recv))")
                emit("  br i1 \(isNull), label \(nullMsg), label \(hasCause)")
                emit("\(String(nullMsg.dropFirst())):")
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr null)")
                emit("  call void @spacebound_exception_set_cause(ptr \(recv), ptr null)")
                emit("  br label \(initDone)")
                emit("\(String(hasCause.dropFirst())):")
                pushPtr(cause, depth: &depth)
                let toString = try parseMethodDescriptor("()Ljava/lang/String;")
                try emitObjectDynamicDispatch(
                    name: "toString", descriptor: "()Ljava/lang/String;", parsed: toString,
                    depth: &depth, offset: insn.offset)
                let msg = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_exception_init_msg(ptr \(recv), ptr \(msg))")
                emit("  call void @spacebound_exception_set_cause(ptr \(recv), ptr \(cause))")
                emit("  br label \(initDone)")
                emit("\(String(initDone.dropFirst())):")
            } else {
                throw fail("unsupported exception \(name)\(descriptor)")
            }
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, isIntrinsicException(owner),
            let method = ThrowableMethod(name: name, descriptor: descriptor)
        {
            try emitThrowableCall(method, insn: insn, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, name == "fillInStackTrace",
            descriptor == "()Ljava/lang/Throwable;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fist")
            let isSuper = insn.opcode == .invokespecial
            if !isSuper { declares.insert("declare ptr @spacebound_virtual_fill_trace(ptr)") }
            emit("  \(r) = call ptr @\(isSuper ? "spacebound_throwable_fill" : "spacebound_virtual_fill_trace")(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, name == "compareTo", descriptor == "(Ljava/lang/Enum;)I" {
            let other = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ecmp")
            emit("  \(r) = call i32 @spacebound_enum_compare(ptr \(recv), ptr \(other))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        // Enum member classes report their declaring class. Field, Method,
        // Constructor and Executable have their own hooks; routing them here
        // would answer with the member object's class instead.
        if insn.opcode != .invokestatic, name == "getDeclaringClass",
            descriptor == "()Ljava/lang/Class;", !owner.hasPrefix("java/lang/reflect/"), owner != "java/lang/Class" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%edc")
            emit("  \(r) = call ptr @spacebound_enum_declaring_class(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if name == "getSuppressed", descriptor == "()[Ljava/lang/Throwable;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%gsup")
            emit("  \(r) = call ptr @spacebound_get_suppressed(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getComponentType",
            descriptor == "()Ljava/lang/Class;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let comp = fresh("%ct")
            emit("  \(comp) = call ptr @spacebound_class_component(ptr \(recv))")
            pushPtr(comp, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        // componentType is the modern cover for getComponentType.
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "componentType",
            descriptor == "()Ljava/lang/Class;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let comp = fresh("%ct2")
            emit("  \(comp) = call ptr @spacebound_class_component(ptr \(recv))")
            pushPtr(comp, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "isArray",
            descriptor == "()Z" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cia")
            emit("  \(r) = call i32 @spacebound_is_array_class(ptr \(recv))")
            let z = fresh("%ciab")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%ciaz")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "isAssignableFrom",
            descriptor == "(Ljava/lang/Class;)Z" {
            let other = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%caf")
            emit("  \(r) = call i32 @spacebound_class_is_assignable_from(ptr \(recv), ptr \(other))")
            let z = fresh("%cafb")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%cafz")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "isInterface",
            descriptor == "()Z" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cif")
            emit("  \(r) = call i32 @spacebound_class_is_interface(ptr \(recv))")
            let z = fresh("%cifb")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%cifz")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "isAnnotation",
            descriptor == "()Z" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%can")
            emit("  \(r) = call i32 @spacebound_class_is_annotation(ptr \(recv))")
            let z = fresh("%canb")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%canz")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "isPrimitive",
            descriptor == "()Z" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cpr")
            emit("  \(r) = call i32 @spacebound_class_is_primitive(ptr \(recv))")
            let z = fresh("%cprb")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%cprz")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getModifiers",
            descriptor == "()I" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cmo")
            emit("  \(r) = call i32 @spacebound_class_get_modifiers(ptr \(recv))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getSuperclass",
            descriptor == "()Ljava/lang/Class;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let sup = fresh("%csp")
            emit("  \(sup) = call ptr @spacebound_class_superclass(ptr \(recv))")
            pushPtr(sup, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "arrayType",
            descriptor == "()Ljava/lang/Class;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let arr = fresh("%cat")
            emit("  \(arr) = call ptr @spacebound_class_array_type(ptr \(recv))")
            pushPtr(arr, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getPackageName",
            descriptor == "()Ljava/lang/String;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let pkg = fresh("%cpk")
            emit("  \(pkg) = call ptr @spacebound_class_get_package_name(ptr \(recv))")
            pushPtr(pkg, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getTypeName",
            descriptor == "()Ljava/lang/String;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let tn = fresh("%ctn")
            emit("  \(tn) = call ptr @spacebound_class_get_type_name(ptr \(recv))")
            pushPtr(tn, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getCanonicalName",
            descriptor == "()Ljava/lang/String;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let cn = fresh("%ccn")
            emit("  \(cn) = call ptr @spacebound_class_get_canonical_name(ptr \(recv))")
            pushPtr(cn, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getInterfaces",
            descriptor == "()[Ljava/lang/Class;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let ivs = fresh("%civ")
            emit("  \(ivs) = call ptr @spacebound_class_get_interfaces(ptr \(recv))")
            pushPtr(ivs, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getTypeParameters",
            descriptor == "()[Ljava/lang/reflect/TypeVariable;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let tvs = fresh("%ctv")
            emit("  \(tvs) = call ptr @spacebound_class_get_type_parameters(ptr \(recv))")
            pushPtr(tvs, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "cast",
            descriptor == "(Ljava/lang/Object;)Ljava/lang/Object;" {
            let obj = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let c = fresh("%cca")
            emit("  \(c) = call ptr @spacebound_class_cast(ptr \(recv), ptr \(obj))")
            pushPtr(c, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        // From the flags of the class file, which the reflect bundle has.
        if insn.opcode != .invokestatic, owner == "java/lang/Class",
            name == "isSynthetic", descriptor == "()Z" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let m = fresh("%ces")
            emit("  \(m) = call i32 @spacebound_class_get_modifiers(ptr \(recv))")
            let a = fresh("%cesa")
            emit("  \(a) = and i32 \(m), 4096")
            let z = fresh("%cesb")
            emit("  \(z) = icmp ne i32 \(a), 0")
            let ext = fresh("%cesz")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "hashCode",
            descriptor == "()I" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%chl")
            emit("  \(r) = call i32 @spacebound_object_hash(ptr \(recv))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "equals",
            descriptor == "(Ljava/lang/Object;)Z" {
            let other = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%che")
            emit("  \(r) = call i32 @spacebound_object_equals(ptr \(recv), ptr \(other))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "toString",
            descriptor == "()Ljava/lang/String;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cts")
            emit("  \(r) = call ptr @spacebound_class_to_string(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "asSubclass",
            descriptor == "(Ljava/lang/Class;)Ljava/lang/Class;" {
            let bound = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cas")
            emit("  \(r) = call ptr @spacebound_class_as_subclass(ptr \(recv), ptr \(bound))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getClassLoader0",
            descriptor == "()Ljava/lang/ClassLoader;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let cl = fresh("%cl0")
            emit("  \(cl) = call ptr @spacebound_class_get_class_loader(ptr \(recv))")
            pushPtr(cl, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getDeclaredAnnotation",
            descriptor == "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;" {
            let tok = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%gda")
            emit("  \(r) = call ptr @spacebound_class_get_declared_annotation(ptr \(recv), ptr \(tok))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        // Closed-image dead ends (protection domains,
        // signer tables, nest/outer metadata, generic signatures, enum
        // constant tables): compile, then abort loudly naming the method.
        if insn.opcode != .invokestatic, owner == "java/lang/Class",
            name == "setSigners", descriptor == "([Ljava/lang/Object;)V" {
            _ = try popRefSlot(depth: &depth)
            _ = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let (label, length) = stringConstant("java/lang/Class.setSigners", prefix: ".unjdk")
            emit("  call void @spacebound_trap_unimplemented_jdk(ptr \(constPtr(label, length)))")
            emitPendingCheck(at: insn.offset, noreturn: true)
            return
        }
        // Modifier bit tests are pure integer ops: no class metadata needed.
        if insn.opcode == .invokestatic, owner == "java/lang/reflect/Modifier",
            descriptor == "(I)Z" {
            let mask: Int?
            switch name {
            case "isPublic": mask = 0x0001
            case "isPrivate": mask = 0x0002
            case "isProtected": mask = 0x0004
            case "isStatic": mask = 0x0008
            case "isFinal": mask = 0x0010
            case "isSynchronized": mask = 0x0020
            case "isVolatile": mask = 0x0040
            case "isTransient": mask = 0x0080
            case "isNative": mask = 0x0100
            case "isInterface": mask = 0x0200
            case "isAbstract": mask = 0x0400
            case "isStrict": mask = 0x0800
            default: mask = nil
            }
            if let mask {
                let v = try popIntSlot(depth: &depth)
                let a = fresh("%mod")
                emit("  \(a) = and i32 \(v), \(mask)")
                let z = fresh("%modb")
                emit("  \(z) = icmp ne i32 \(a), 0")
                let ext = fresh("%modz")
                emit("  \(ext) = zext i1 \(z) to i64")
                emit("  store i64 \(ext), ptr \(slot(depth))")
                depth += 1
                return
            }
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getSimpleName",
            descriptor == "()Ljava/lang/String;" {
            // The receiver is a class token, not an object. Do not load a vtable.
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let simple = fresh("%sn")
            emit("  \(simple) = call ptr @spacebound_class_simple_name(ptr \(recv))")
            pushPtr(simple, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getName",
            descriptor == "()Ljava/lang/String;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let nm = fresh("%gn")
            emit("  \(nm) = call ptr @spacebound_class_get_name(ptr \(recv))")
            pushPtr(nm, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "isInstance",
            descriptor == "(Ljava/lang/Object;)Z"
        {
            let obj = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cii")
            emit("  \(r) = call i32 @spacebound_class_is_instance(ptr \(recv), ptr \(obj))")
            let z = fresh("%ciib")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%ciiz")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getClassLoader",
            descriptor == "()Ljava/lang/ClassLoader;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let cl = fresh("%cl")
            emit("  \(cl) = call ptr @spacebound_class_get_class_loader(ptr \(recv))")
            pushPtr(cl, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getGenericInterfaces",
            descriptor == "()[Ljava/lang/reflect/Type;" {
            let cls = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let types = fresh("%cgi")
            declares.insert("declare ptr @spacebound_class_generic_interfaces(ptr)")
            emit("  \(types) = call ptr @spacebound_class_generic_interfaces(ptr \(cls))")
            pushPtr(types, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getGenericSuperclass",
            descriptor == "()Ljava/lang/reflect/Type;" {
            let cls = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let type = fresh("%cgs")
            declares.insert("declare ptr @spacebound_class_generic_superclass(ptr)")
            emit("  \(type) = call ptr @spacebound_class_generic_superclass(ptr \(cls))")
            pushPtr(type, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        // x86-64 and arm64 read a number from any address.
        if insn.opcode != .invokestatic, owner == "jdk/internal/misc/Unsafe", name == "unalignedAccess" {
            _ = try popRefSlot(depth: &depth)
            pushIntValue("1", depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "jdk/internal/misc/Unsafe", name == "isBigEndian",
            descriptor == "()Z" {
            // Platform fact, not VM state: answer from a byte-order probe. The
            // receiver may be the null from getUnsafe above, so no null check.
            _ = try popRefSlot(depth: &depth)
            let r = fresh("%be")
            emit("  \(r) = call i32 @spacebound_is_big_endian()")
            let z = fresh("%beb")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%bez")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/StringUTF16", name == "isBigEndian",
            descriptor == "()Z" {
            // Native with no body; the clinits that call it need the platform
            // fact to initialize HI/LO_BYTE_SHIFT correctly.
            let r = fresh("%be")
            emit("  \(r) = call i32 @spacebound_is_big_endian()")
            let z = fresh("%beb")
            emit("  \(z) = icmp ne i32 \(r), 0")
            let ext = fresh("%bez")
            emit("  \(ext) = zext i1 \(z) to i64")
            emit("  store i64 \(ext), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Class", name == "forName",
            descriptor == "(Ljava/lang/String;)Ljava/lang/Class;" {
            let nameArg = try popRefSlot(depth: &depth)
            let cls = fresh("%fn")
            emit("  \(cls) = call ptr @spacebound_class_for_name_initialized(ptr \(nameArg))")
            pushPtr(cls, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Class", name == "forName",
            descriptor == "(Ljava/lang/String;Z)Ljava/lang/Class;" {
            _ = try popIntSlot(depth: &depth)
            let nameArg = try popRefSlot(depth: &depth)
            let cls = fresh("%fn")
            emit("  \(cls) = call ptr @spacebound_class_for_name(ptr \(nameArg))")
            pushPtr(cls, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getDeclaredMethods",
            descriptor == "()[Ljava/lang/reflect/Method;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%dm")
            emit("  \(r) = call ptr @spacebound_class_get_declared_methods(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getDeclaredConstructors",
            descriptor == "()[Ljava/lang/reflect/Constructor;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%dc")
            emit("  \(r) = call ptr @spacebound_class_get_declared_constructors(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getDeclaredFields",
            descriptor == "()[Ljava/lang/reflect/Field;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%df")
            emit("  \(r) = call ptr @spacebound_class_get_declared_fields(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getDeclaredMethod",
            descriptor == "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;" {
            let params = try popRefSlot(depth: &depth)
            let nm = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            // `null` stands for no parameters.
            let len = fresh("%plen")
            emit("  \(len) = call i32 @spacebound_array_length_or_zero(ptr \(params))")
            let r = fresh("%gm")
            emit(
                "  \(r) = call ptr @spacebound_class_get_declared_method(ptr \(recv), ptr \(nm), ptr \(params), i32 \(len))"
            )
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "newInstance",
            descriptor == "()Ljava/lang/Object;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cni")
            emit("  \(r) = call ptr @spacebound_class_new_instance(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getDeclaredConstructor",
            descriptor == "([Ljava/lang/Class;)Ljava/lang/reflect/Constructor;" {
            let params = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            // `null` stands for no parameters.
            let len = fresh("%plen")
            emit("  \(len) = call i32 @spacebound_array_length_or_zero(ptr \(params))")
            let r = fresh("%gc")
            emit(
                "  \(r) = call ptr @spacebound_class_get_declared_constructor(ptr \(recv), ptr \(params), i32 \(len))"
            )
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getMethod",
            descriptor == "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;" {
            let params = try popRefSlot(depth: &depth)
            let nm = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            // `null` stands for no parameters.
            let len = fresh("%plen")
            emit("  \(len) = call i32 @spacebound_array_length_or_zero(ptr \(params))")
            let r = fresh("%gm2")
            emit(
                "  \(r) = call ptr @spacebound_class_get_method(ptr \(recv), ptr \(nm), ptr \(params), i32 \(len))"
            )
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getMethods",
            descriptor == "()[Ljava/lang/reflect/Method;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%dm2")
            emit("  \(r) = call ptr @spacebound_class_get_methods(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getConstructor",
            descriptor == "([Ljava/lang/Class;)Ljava/lang/reflect/Constructor;" {
            let params = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            // `null` stands for no parameters.
            let len = fresh("%plen")
            emit("  \(len) = call i32 @spacebound_array_length_or_zero(ptr \(params))")
            let r = fresh("%gc2")
            emit(
                "  \(r) = call ptr @spacebound_class_get_constructor(ptr \(recv), ptr \(params), i32 \(len))"
            )
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getConstructors",
            descriptor == "()[Ljava/lang/reflect/Constructor;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%dc2")
            emit("  \(r) = call ptr @spacebound_class_get_constructors(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "getModifiers",
            descriptor == "()I" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mm")
            emit("  \(r) = call i32 @spacebound_method_get_modifiers(ptr \(m))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "isVarArgs",
            descriptor == "()Z" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mv")
            emit("  \(r) = call i32 @spacebound_method_is_varargs(ptr \(m))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "getReturnType",
            descriptor == "()Ljava/lang/Class;" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mrt")
            emit("  \(r) = call ptr @spacebound_method_get_return_type(ptr \(m))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "getParameterTypes",
            descriptor == "()[Ljava/lang/Class;" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mpt")
            emit("  \(r) = call ptr @spacebound_method_get_parameter_types(ptr \(m))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "getExceptionTypes",
            descriptor == "()[Ljava/lang/Class;" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%met")
            emit("  \(r) = call ptr @spacebound_method_get_exception_types(ptr \(m))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "getParameterCount",
            descriptor == "()I" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mpc")
            emit("  \(r) = call i32 @spacebound_method_get_parameter_count(ptr \(m))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method",
            (name == "isBridge" || name == "isSynthetic"), descriptor == "()Z" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let fn = name == "isBridge" ? "spacebound_method_is_bridge" : "spacebound_method_is_synthetic"
            let r = fresh("%mbs")
            emit("  \(r) = call i32 @\(fn)(ptr \(m))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "isDefault",
            descriptor == "()Z" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mdf")
            emit("  \(r) = call i32 @spacebound_method_is_default(ptr \(m))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "equals",
            descriptor == "(Ljava/lang/Object;)Z" {
            let other = try popRefSlot(depth: &depth)
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%meq")
            emit("  \(r) = call i32 @spacebound_method_equals(ptr \(m), ptr \(other))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "hashCode",
            descriptor == "()I" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mha")
            emit("  \(r) = call i32 @spacebound_method_hash(ptr \(m))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "toString",
            descriptor == "()Ljava/lang/String;" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mts")
            emit("  \(r) = call ptr @spacebound_method_to_string(ptr \(m))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method",
            name == "getDeclaredAnnotation",
            descriptor == "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;" {
            let tok = try popRefSlot(depth: &depth)
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mga")
            emit("  \(r) = call ptr @spacebound_method_get_annotation(ptr \(m), ptr \(tok))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Constructor", name == "getName",
            descriptor == "()Ljava/lang/String;" {
            let c = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cgn")
            emit("  \(r) = call ptr @spacebound_ctor_get_name(ptr \(c))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Constructor",
            name == "getDeclaringClass", descriptor == "()Ljava/lang/Class;" {
            let c = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cgd")
            emit("  \(r) = call ptr @spacebound_ctor_get_declaring_class(ptr \(c))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Constructor", name == "getModifiers",
            descriptor == "()I" {
            let c = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cgm")
            emit("  \(r) = call i32 @spacebound_ctor_get_modifiers(ptr \(c))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Constructor",
            name == "getParameterTypes", descriptor == "()[Ljava/lang/Class;" {
            let c = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cpt")
            emit("  \(r) = call ptr @spacebound_ctor_get_parameter_types(ptr \(c))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Constructor",
            name == "getParameterCount", descriptor == "()I" {
            let c = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cpc")
            emit("  \(r) = call i32 @spacebound_ctor_get_parameter_count(ptr \(c))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Constructor",
            name == "getExceptionTypes", descriptor == "()[Ljava/lang/Class;" {
            let c = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cet")
            emit("  \(r) = call ptr @spacebound_ctor_get_exception_types(ptr \(c))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Constructor",
            (name == "isVarArgs" || name == "isSynthetic"), descriptor == "()Z" {
            let c = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let fn = name == "isVarArgs" ? "spacebound_ctor_is_varargs" : "spacebound_ctor_is_synthetic"
            let r = fresh("%cvs")
            emit("  \(r) = call i32 @\(fn)(ptr \(c))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "invoke",
            descriptor == "(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;" {
            let args = try popRefSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%inv")
            emit("  \(r) = call ptr @spacebound_reflect_method_invoke(ptr \(m), ptr \(recv), ptr \(args))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Constructor", name == "newInstance",
            descriptor == "([Ljava/lang/Object;)Ljava/lang/Object;" {
            let args = try popRefSlot(depth: &depth)
            let c = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ni")
            emit("  \(r) = call ptr @spacebound_reflect_ctor_newInstance(ptr \(c), ptr \(args))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        // Annotation queries (RUNTIME retention only; anything else stays
        // invisible).
        if insn.opcode != .invokestatic,
            (owner == "java/lang/Class" || owner == "java/lang/reflect/Method"
                || owner == "java/lang/reflect/Constructor" || owner == "java/lang/reflect/Field"),
            name == "getAnnotation", descriptor == "(Ljava/lang/Class;)Ljava/lang/annotation/Annotation;"
        {
            let fn: String
            switch owner {
            case "java/lang/Class": fn = "spacebound_class_get_annotation"
            case "java/lang/reflect/Method": fn = "spacebound_method_get_annotation"
            case "java/lang/reflect/Constructor": fn = "spacebound_ctor_get_annotation"
            default: fn = "spacebound_field_get_annotation"
            }
            let tok = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ga")
            emit("  \(r) = call ptr @\(fn)(ptr \(recv), ptr \(tok))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic,
            (owner == "java/lang/Class" || owner == "java/lang/reflect/Method"
                || owner == "java/lang/reflect/Constructor" || owner == "java/lang/reflect/Field"),
            (name == "getAnnotations" || name == "getDeclaredAnnotations"),
            descriptor == "()[Ljava/lang/annotation/Annotation;"
        {
            let fn: String
            switch owner {
            case "java/lang/Class":
                fn = name == "getAnnotations"
                    ? "spacebound_class_get_annotations" : "spacebound_class_get_declared_annotations"
            case "java/lang/reflect/Method": fn = "spacebound_method_get_annotations"
            case "java/lang/reflect/Constructor": fn = "spacebound_ctor_get_annotations"
            default: fn = "spacebound_field_get_annotations"
            }
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%gas")
            emit("  \(r) = call ptr @\(fn)(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic,
            (owner == "java/lang/Class" || owner == "java/lang/reflect/Method"
                || owner == "java/lang/reflect/Constructor" || owner == "java/lang/reflect/Field"),
            name == "isAnnotationPresent", descriptor == "(Ljava/lang/Class;)Z"
        {
            let fn: String
            switch owner {
            case "java/lang/Class": fn = "spacebound_class_is_annotation_present"
            case "java/lang/reflect/Method": fn = "spacebound_method_is_annotation_present"
            case "java/lang/reflect/Constructor": fn = "spacebound_ctor_is_annotation_present"
            default: fn = "spacebound_field_is_annotation_present"
            }
            let tok = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%gap")
            emit("  \(r) = call i32 @\(fn)(ptr \(recv), ptr \(tok))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "getName",
            descriptor == "()Ljava/lang/String;" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%mn")
            emit("  \(r) = call ptr @spacebound_method_get_name(ptr \(m))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Method", name == "getDeclaringClass",
            descriptor == "()Ljava/lang/Class;" {
            let m = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%md")
            emit("  \(r) = call ptr @spacebound_method_get_declaring_class(ptr \(m))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getDeclaredField",
            descriptor == "(Ljava/lang/String;)Ljava/lang/reflect/Field;" {
            let nm = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%gf")
            emit("  \(r) = call ptr @spacebound_class_get_declared_field(ptr \(recv), ptr \(nm))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getField",
            descriptor == "(Ljava/lang/String;)Ljava/lang/reflect/Field;" {
            let nm = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%gf2")
            emit("  \(r) = call ptr @spacebound_class_get_field(ptr \(recv), ptr \(nm))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "getFields",
            descriptor == "()[Ljava/lang/reflect/Field;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%gfs")
            emit("  \(r) = call ptr @spacebound_class_get_fields(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, (owner == "java/lang/reflect/AccessibleObject" || owner == "java/lang/reflect/Field" || owner == "java/lang/reflect/Method" || owner == "java/lang/reflect/Constructor"),
            name == "setAccessible", descriptor == "(Z)V" {
            let flag = try popIntSlot(depth: &depth)
            let o = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call i32 @spacebound_accessible_set_accessible(ptr \(o), i32 \(flag), ptr \(programCaller()), i32 0)")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, (owner == "java/lang/reflect/AccessibleObject" || owner == "java/lang/reflect/Field" || owner == "java/lang/reflect/Method" || owner == "java/lang/reflect/Constructor"),
            name == "trySetAccessible", descriptor == "()Z" {
            let o = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let done = fresh("%tsa")
            emit("  \(done) = call i32 @spacebound_accessible_set_accessible(ptr \(o), i32 1, ptr \(programCaller()), i32 1)")
            emitPendingCheck(at: insn.offset)
            pushIntValue(done, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, (owner == "java/lang/reflect/AccessibleObject" || owner == "java/lang/reflect/Field" || owner == "java/lang/reflect/Method" || owner == "java/lang/reflect/Constructor"),
            name == "canAccess", descriptor == "(Ljava/lang/Object;)Z" {
            let arg = try popRefSlot(depth: &depth)
            let o = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ca")
            emit("  \(r) = call i32 @spacebound_accessible_can_access(ptr \(o), ptr \(arg))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, (owner == "java/lang/reflect/AccessibleObject" || owner == "java/lang/reflect/Field" || owner == "java/lang/reflect/Method" || owner == "java/lang/reflect/Constructor"),
            name == "isAccessible", descriptor == "()Z" {
            let o = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ia")
            emit("  \(r) = call i32 @spacebound_accessible_is_accessible(ptr \(o))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field", name == "get",
            descriptor == "(Ljava/lang/Object;)Ljava/lang/Object;" {
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fg")
            emit("  \(r) = call ptr @spacebound_reflect_field_get(ptr \(f), ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field", name == "set",
            descriptor == "(Ljava/lang/Object;Ljava/lang/Object;)V" {
            let val = try popRefSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_reflect_field_set(ptr \(f), ptr \(recv), ptr \(val))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            ["getBoolean", "getByte", "getChar", "getShort", "getInt"].contains(name) {
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let fn: String
            switch name {
            case "getBoolean": fn = "spacebound_reflect_field_get_boolean"
            case "getByte": fn = "spacebound_reflect_field_get_byte"
            case "getChar": fn = "spacebound_reflect_field_get_char"
            case "getShort": fn = "spacebound_reflect_field_get_short"
            default: fn = "spacebound_reflect_field_get_int"
            }
            let r = fresh("%fgi")
            emit("  \(r) = call i32 @\(fn)(ptr \(f), ptr \(recv))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            name == "getLong", descriptor == "(Ljava/lang/Object;)J" {
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fgl")
            emit("  \(r) = call i64 @spacebound_reflect_field_get_long(ptr \(f), ptr \(recv))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            name == "getFloat", descriptor == "(Ljava/lang/Object;)F" {
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fgf")
            emit("  \(r) = call i32 @spacebound_reflect_field_get_float_bits(ptr \(f), ptr \(recv))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            name == "getDouble", descriptor == "(Ljava/lang/Object;)D" {
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fgd")
            emit("  \(r) = call i64 @spacebound_reflect_field_get_double_bits(ptr \(f), ptr \(recv))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            ["setBoolean", "setByte", "setChar", "setShort", "setInt"].contains(name) {
            let val = try popIntSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let fn: String
            switch name {
            case "setBoolean": fn = "spacebound_reflect_field_set_boolean"
            case "setByte": fn = "spacebound_reflect_field_set_byte"
            case "setChar": fn = "spacebound_reflect_field_set_char"
            case "setShort": fn = "spacebound_reflect_field_set_short"
            default: fn = "spacebound_reflect_field_set_int"
            }
            emit("  call void @\(fn)(ptr \(f), ptr \(recv), i32 \(val))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            name == "setLong", descriptor == "(Ljava/lang/Object;J)V" {
            let val = try popLongSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_reflect_field_set_long(ptr \(f), ptr \(recv), i64 \(val))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            name == "setFloat", descriptor == "(Ljava/lang/Object;F)V" {
            let val = try popIntSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_reflect_field_set_float_bits(ptr \(f), ptr \(recv), i32 \(val))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            name == "setDouble", descriptor == "(Ljava/lang/Object;D)V" {
            let val = try popLongSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_reflect_field_set_double_bits(ptr \(f), ptr \(recv), i64 \(val))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field", name == "getName",
            descriptor == "()Ljava/lang/String;" {
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fgn")
            emit("  \(r) = call ptr @spacebound_field_get_name(ptr \(f))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field", name == "getType",
            descriptor == "()Ljava/lang/Class;" {
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fgt")
            emit("  \(r) = call ptr @spacebound_field_get_type(ptr \(f))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field", name == "getModifiers",
            descriptor == "()I" {
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fgm")
            emit("  \(r) = call i32 @spacebound_field_get_modifiers(ptr \(f))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            name == "getDeclaringClass", descriptor == "()Ljava/lang/Class;" {
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%fgd")
            emit("  \(r) = call ptr @spacebound_field_get_declaring_class(ptr \(f))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/reflect/Field",
            (name == "isSynthetic" || name == "isEnumConstant"), descriptor == "()Z" {
            let f = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let fn = name == "isSynthetic"
                ? "spacebound_field_is_synthetic" : "spacebound_field_is_enum_constant"
            let r = fresh("%fgs")
            emit("  \(r) = call i32 @\(fn)(ptr \(f))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/reflect/Proxy", name == "newProxyInstance",
            descriptor == "(Ljava/lang/ClassLoader;[Ljava/lang/Class;Ljava/lang/reflect/InvocationHandler;)Ljava/lang/Object;" {
            let handler = try popRefSlot(depth: &depth)
            let ifaces = try popRefSlot(depth: &depth)
            let loader = try popRefSlot(depth: &depth)
            let r = fresh("%prx")
            emit(
                "  \(r) = call ptr @spacebound_proxy_new_instance(ptr \(loader), ptr \(ifaces), ptr \(handler))"
            )
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "desiredAssertionStatus",
            descriptor == "()Z" {
            // Beta runs with assertions disabled, matching the JVM default.
            _ = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            pushIntValue("0", depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Class", name == "getPrimitiveClass",
            descriptor == "(Ljava/lang/String;)Ljava/lang/Class;" {
            let nameArg = try popRefSlot(depth: &depth)
            let cls = fresh("%pc")
            emit("  \(cls) = call ptr @spacebound_primitive_class(ptr \(nameArg))")
            pushPtr(cls, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "jdk/internal/util/DecimalDigits",
            name == "uncheckedPutCharLatin1", descriptor == "([BII)V" {
            let value = try popIntSlot(depth: &depth)
            let index = try popIntSlot(depth: &depth)
            let array = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_digits_put_latin1(ptr \(array), i32 \(index), i32 \(value))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "jdk/internal/access/SharedSecrets",
            name == "getJavaLangAccess", descriptor == "()Ljdk/internal/access/JavaLangAccess;" {
            // No JavaLangAccess. DecimalDigits stores the result and the
            // Latin-1 writer does not read it.
            emit("  store i64 0, ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "jdk/internal/misc/Unsafe", name == "getUnsafe",
            descriptor == "()Ljdk/internal/misc/Unsafe;", !context.hierarchy.isLoaded(unsafeOwner) {
            // Unsafe operations are hooks that never read their receiver.
            emit("  store i64 0, ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "jdk/internal/misc/VM", name == "getSavedProperty",
            descriptor == "(Ljava/lang/String;)Ljava/lang/String;" {
            // No saved VM properties. IntegerCache.high stays at 127.
            _ = try popRefSlot(depth: &depth)
            emit("  store i64 0, ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "jdk/internal/misc/CDS",
            name == "initializeFromArchive", descriptor == "(Ljava/lang/Class;)V" {
            _ = try popRefSlot(depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "jdk/internal/misc/CDS",
            name == "getRandomSeedForDumping", descriptor == "()J" {
            emit("  store i64 0, ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "lineSeparator",
            descriptor == "()Ljava/lang/String;" {
            let s = fresh("%nl")
            emit("  \(s) = call ptr @spacebound_line_separator()")
            pushPtr(s, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "getProperty",
            descriptor == "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"
        {
            let def = try popRefSlot(depth: &depth)
            let key = try popRefSlot(depth: &depth)
            let r = fresh("%gp")
            emit("  \(r) = call ptr @spacebound_system_get_property(ptr \(key), ptr \(def))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "getProperty",
            descriptor == "(Ljava/lang/String;)Ljava/lang/String;"
        {
            let key = try popRefSlot(depth: &depth)
            let r = fresh("%gp0")
            emit("  \(r) = call ptr @spacebound_system_get_property0(ptr \(key))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "setProperty",
            descriptor == "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"
        {
            let value = try popRefSlot(depth: &depth)
            let key = try popRefSlot(depth: &depth)
            let r = fresh("%sp")
            emit("  \(r) = call ptr @spacebound_system_set_property(ptr \(key), ptr \(value))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "identityHashCode",
            descriptor == "(Ljava/lang/Object;)I" {
            let obj = try popRefSlot(depth: &depth)
            let h = fresh("%idh")
            emit("  \(h) = call i32 @spacebound_identity_hash_code(ptr \(obj))")
            pushIntValue(h, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Thread", name == "currentThread",
            descriptor == "()Ljava/lang/Thread;" {
            let t = fresh("%thr")
            emit("  \(t) = call ptr @spacebound_current_thread()")
            pushPtr(t, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "jdk/internal/reflect/Reflection",
            name == "getCallerClass", descriptor == "()Ljava/lang/Class;" {
            let c = fresh("%cc")
            emit("  \(c) = call ptr @spacebound_get_caller_class()")
            pushPtr(c, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/StackWalker", name == "getInstance", !hasJDKVersion(owner),
            descriptor == "(Ljava/lang/StackWalker$Option;)Ljava/lang/StackWalker;"
        {
            _ = try popRefSlot(depth: &depth)
            let w = fresh("%sw")
            emit("  \(w) = call ptr @spacebound_stackwalker_new()")
            pushPtr(w, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/StackWalker", name == "walk", !hasJDKVersion(owner),
            descriptor == "(Ljava/util/function/Function;)Ljava/lang/Object;"
        {
            _ = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%swk")
            emit("  \(r) = call ptr @spacebound_stackwalker_walk_empty(ptr \(recv), ptr null)")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Optional", name == "empty",
            descriptor == "()Ljava/util/Optional;"
        {
            let r = fresh("%oe")
            emit("  \(r) = call ptr @spacebound_optional_empty_ref()")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "orElse",
            descriptor == "(Ljava/lang/Object;)Ljava/lang/Object;"
        {
            let other = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%oor")
            emit("  \(r) = call ptr @spacebound_optional_or_else(ptr \(recv), ptr \(other))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Thread", name == "getName",
            descriptor == "()Ljava/lang/String;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let nameText = fresh("%tn")
            emit("  \(nameText) = call ptr @spacebound_thread_name(ptr \(recv))")
            pushPtr(nameText, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Thread", name == "isAlive",
            descriptor == "()Z" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let alive = fresh("%ta")
            emit("  \(alive) = call i32 @spacebound_thread_is_alive(ptr \(recv))")
            pushIntValue(alive, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "nanoTime",
            descriptor == "()J" {
            let t = fresh("%ns")
            emit("  \(t) = call i64 @spacebound_nano_time()")
            emit("  store i64 \(t), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "currentTimeMillis",
            descriptor == "()J" {
            let t = fresh("%ms")
            emit("  \(t) = call i64 @spacebound_current_time_millis()")
            emit("  store i64 \(t), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == localeOwner, name == "getDefault",
            descriptor == "(Ljava/util/Locale$Category;)Ljava/util/Locale;"
        {
            _ = try popRefSlot(depth: &depth)
            let r = fresh("%locd")
            emit("  \(r) = call ptr @spacebound_locale_get_default()")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == localeOwner, name == "getDefault",
            descriptor == "()Ljava/util/Locale;"
        {
            let r = fresh("%locd")
            emit("  \(r) = call ptr @spacebound_locale_get_default()")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == localeOwner, name == "getLanguage",
            descriptor == "()Ljava/lang/String;"
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ll")
            emit("  \(r) = call ptr @spacebound_locale_get_language(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == localeOwner, name == "getCountry",
            descriptor == "()Ljava/lang/String;"
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%lct")
            emit("  \(r) = call ptr @spacebound_locale_get_country(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == localeOwner, name == "getVariant",
            descriptor == "()Ljava/lang/String;"
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%lv")
            emit("  \(r) = call ptr @spacebound_locale_get_variant(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == localeOwner, name == "toString",
            descriptor == "()Ljava/lang/String;"
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%lts")
            emit("  \(r) = call ptr @spacebound_locale_to_string(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "arraycopy",
            descriptor == "(Ljava/lang/Object;ILjava/lang/Object;II)V" {
            let length = try popIntSlot(depth: &depth)
            let dstPos = try popIntSlot(depth: &depth)
            let dst = try popRefSlot(depth: &depth)
            let srcPos = try popIntSlot(depth: &depth)
            let src = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_arraycopy(ptr \(src), i32 \(srcPos), ptr \(dst), i32 \(dstPos), i32 \(length))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "valueOf",
            descriptor == "(I)Ljava/lang/Integer;" {
            let v = try popIntSlot(depth: &depth)
            let o = fresh("%box")
            emit("  \(o) = call ptr @spacebound_integer_valueof(i32 \(v))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "parseInt",
            descriptor == "(Ljava/lang/String;)I" {
            let s = try popRefSlot(depth: &depth)
            let v = fresh("%pi")
            emit("  \(v) = call i32 @spacebound_integer_parse(ptr \(s))")
            pushIntValue(v, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "toString",
            descriptor == "(I)Ljava/lang/String;" {
            let v = try popIntSlot(depth: &depth)
            let s = fresh("%its")
            emit("  \(s) = call ptr @spacebound_integer_tostring(i32 \(v))")
            pushPtr(s, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "toHexString",
            descriptor == "(I)Ljava/lang/String;" {
            let v = try popIntSlot(depth: &depth)
            let s = fresh("%ihs")
            emit("  \(s) = call ptr @spacebound_integer_tohex(i32 \(v))")
            pushPtr(s, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "parseLong",
            descriptor == "(Ljava/lang/String;)J" {
            let s = try popRefSlot(depth: &depth)
            let v = fresh("%pl")
            emit("  \(v) = call i64 @spacebound_long_parse(ptr \(s))")
            emit("  store i64 \(v), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Boolean", name == "parseBoolean",
            descriptor == "(Ljava/lang/String;)Z" {
            let s = try popRefSlot(depth: &depth)
            let v = fresh("%pb")
            emit("  \(v) = call i32 @spacebound_boolean_parse(ptr \(s))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Float", name == "floatToIntBits",
            descriptor == "(F)I" {
            let bits = try popIntSlot(depth: &depth)
            let v = fresh("%fib")
            emit("  \(v) = call i32 @spacebound_float_to_int_bits(i32 \(bits))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Float", name == "isNaN",
            descriptor == "(F)Z" {
            let bits = try popIntSlot(depth: &depth)
            let v = fresh("%fnan")
            emit("  \(v) = call i32 @spacebound_float_is_nan(i32 \(bits))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double", name == "doubleToLongBits",
            descriptor == "(D)J" {
            let bits = try popLongSlot(depth: &depth)
            let v = fresh("%dlb")
            emit("  \(v) = call i64 @spacebound_double_to_long_bits(i64 \(bits))")
            emit("  store i64 \(v), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double", name == "isNaN",
            descriptor == "(D)Z" {
            let bits = try popLongSlot(depth: &depth)
            let v = fresh("%dnan")
            emit("  \(v) = call i32 @spacebound_double_is_nan(i64 \(bits))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double", name == "isInfinite",
            descriptor == "(D)Z" {
            let bits = try popLongSlot(depth: &depth)
            let v = fresh("%dinf")
            emit("  \(v) = call i32 @spacebound_double_is_infinite(i64 \(bits))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Integer", name == "intValue", descriptor == "()I" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let v = fresh("%iv")
            emit("  \(v) = call i32 @spacebound_integer_intvalue(ptr \(recv))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Integer", name == "equals",
            descriptor == "(Ljava/lang/Object;)Z"
        {
            let other = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let v = fresh("%ieq")
            emit("  \(v) = call i32 @spacebound_integer_equals(ptr \(recv), ptr \(other))")
            pushIntValue(v, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "valueOf",
            descriptor == "(J)Ljava/lang/Long;" {
            depth -= 1
            let raw = fresh("%lv")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            let o = fresh("%lbox")
            emit("  \(o) = call ptr @spacebound_long_valueof(i64 \(raw))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Long", name == "longValue", descriptor == "()J" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let v = fresh("%lv")
            emit("  \(v) = call i64 @spacebound_long_longvalue(ptr \(recv))")
            emit("  store i64 \(v), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Byte", name == "valueOf",
            descriptor == "(B)Ljava/lang/Byte;" {
            let v = try popIntSlot(depth: &depth)
            let o = fresh("%bbox")
            emit("  \(o) = call ptr @spacebound_byte_valueof(i32 \(v))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Byte", name == "byteValue", descriptor == "()B" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let v = fresh("%bv")
            emit("  \(v) = call i32 @spacebound_byte_bytevalue(ptr \(recv))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Short", name == "valueOf",
            descriptor == "(S)Ljava/lang/Short;" {
            let v = try popIntSlot(depth: &depth)
            let o = fresh("%sbox")
            emit("  \(o) = call ptr @spacebound_short_valueof(i32 \(v))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Short", name == "shortValue", descriptor == "()S" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let v = fresh("%sv")
            emit("  \(v) = call i32 @spacebound_short_shortvalue(ptr \(recv))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character", name == "valueOf",
            descriptor == "(C)Ljava/lang/Character;" {
            let v = try popIntSlot(depth: &depth)
            let o = fresh("%cbox")
            emit("  \(o) = call ptr @spacebound_character_valueof(i32 \(v))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Character", name == "charValue", descriptor == "()C" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let v = fresh("%cv")
            emit("  \(v) = call i32 @spacebound_character_charvalue(ptr \(recv))")
            pushIntValue(v, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Float", name == "valueOf",
            descriptor == "(F)Ljava/lang/Float;" {
            let bits = try popIntSlot(depth: &depth)
            let o = fresh("%fbox")
            emit("  \(o) = call ptr @spacebound_float_valueof(i32 \(bits))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Float", name == "floatValue", descriptor == "()F" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let v = fresh("%fv")
            emit("  \(v) = call i32 @spacebound_float_floatvalue(ptr \(recv))")
            let e = fresh("%fe")
            emit("  \(e) = zext i32 \(v) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double", name == "valueOf",
            descriptor == "(D)Ljava/lang/Double;" {
            depth -= 1
            let raw = fresh("%dv")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            let o = fresh("%dbox")
            emit("  \(o) = call ptr @spacebound_double_valueof(i64 \(raw))")
            pushPtr(o, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Double", name == "doubleValue", descriptor == "()D" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let v = fresh("%dv")
            emit("  \(v) = call i64 @spacebound_double_doublevalue(ptr \(recv))")
            emit("  store i64 \(v), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "requireNonNull",
            descriptor == "(Ljava/lang/Object;)Ljava/lang/Object;" {
            let o = try popRefSlot(depth: &depth)
            let r = fresh("%rnn")
            emit("  \(r) = call ptr @spacebound_object_require_nonnull(ptr \(o))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "requireNonNull",
            descriptor == "(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/Object;" {
            let msg = try popRefSlot(depth: &depth)
            let o = try popRefSlot(depth: &depth)
            let r = fresh("%rnnm")
            emit("  \(r) = call ptr @spacebound_object_require_nonnull_msg(ptr \(o), ptr \(msg))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "hashCode",
            descriptor == "(Ljava/lang/Object;)I" {
            let o = try popRefSlot(depth: &depth)
            let h = fresh("%oh")
            emit("  \(h) = call i32 @spacebound_objects_hash(ptr \(o))")
            pushIntValue(h, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "toString",
            descriptor == "(Ljava/lang/Object;)Ljava/lang/String;"
                || descriptor == "(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/String;"
        {
            // Objects.toString calls the receiver's toString. Null uses "null",
            // or the fallback when the two-argument overload is used.
            let hasFallback = descriptor == "(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/String;"
            let fallback = hasFallback ? try popRefSlot(depth: &depth) : "null"
            let o = try popRefSlot(depth: &depth)
            let isNull = fresh("%otn")
            emit("  \(isNull) = icmp eq ptr \(o), null")
            let nullL = fresh("%OTNull")
            let objL = fresh("%OTObj")
            let done = fresh("%OTDone")
            let slot = fresh("%ots")
            emit("  \(slot) = alloca ptr")
            emit("  br i1 \(isNull), label \(nullL), label \(objL)")
            emit("\(String(nullL.dropFirst())):")
            if hasFallback {
                emit("  store ptr \(fallback), ptr \(slot)")
            } else {
                let n = fresh("%otns")
                emit("  \(n) = call ptr @spacebound_string_null()")
                emit("  store ptr \(n), ptr \(slot)")
            }
            emit("  br label \(done)")
            let base = depth
            emit("\(String(objL.dropFirst())):")
            let text = try emitValueOfObject(o, offset: insn.offset)
            emit("  store ptr \(text), ptr \(slot)")
            emit("  br label \(done)")
            depth = base
            emit("\(String(done.dropFirst())):")
            let r = fresh("%otr")
            emit("  \(r) = load ptr, ptr \(slot)")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "equals",
            descriptor == "(Ljava/lang/Object;Ljava/lang/Object;)Z" {
            // (a == b) || (a != null && a.equals(b)), with equals dispatched
            // like any Object receiver so overrides run.
            let b = try popRefSlot(depth: &depth)
            let a = try popRefSlot(depth: &depth)
            let base = depth
            let same = fresh("%oeqs")
            let isNull = fresh("%oeqn")
            let decided = fresh("%oeqd")
            emit("  \(same) = icmp eq ptr \(a), \(b)")
            emit("  \(isNull) = icmp eq ptr \(a), null")
            emit("  \(decided) = or i1 \(same), \(isNull)")
            let short = fresh("%OEqShort")
            let call = fresh("%OEqCall")
            let join = fresh("%OEqJoin")
            emit("  br i1 \(decided), label \(short), label \(call)")
            emit("\(String(short.dropFirst())):")
            let r = fresh("%oeq")
            emit("  \(r) = zext i1 \(same) to i32")
            pushIntValue(r, depth: &depth)
            emit("  br label \(join)")
            depth = base
            emit("\(String(call.dropFirst())):")
            pushPtr(a, depth: &depth)
            pushPtr(b, depth: &depth)
            let equalsDescriptor = "(Ljava/lang/Object;)Z"
            try emitObjectDynamicDispatch(
                name: "equals", descriptor: equalsDescriptor,
                parsed: try parseMethodDescriptor(equalsDescriptor), depth: &depth, offset: insn.offset)
            emit("  br label \(join)")
            emit("\(String(join.dropFirst())):")
            return
        }
        if insn.opcode != .invokestatic,
            name == "addSuppressed", descriptor == "(Ljava/lang/Throwable;)V"
        {
            // javac emits this from try-with-resources. The runtime keeps
            // the suppressed throwable so an uncaught trace can print it.
            let exc = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_add_suppressed(ptr \(recv), ptr \(exc))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Thread", name == "join", descriptor == "()V" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_thread_join(ptr \(recv))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Thread", name == "yield",
            descriptor == "()V" {
            emit("  call void @spacebound_thread_yield()")
            return
        }
        if isPlatformHook(
            owner: owner, name: name, descriptor: descriptor, isStatic: insn.opcode == .invokestatic)
        {
            try emitPlatformHook(
                owner: owner, name: name, descriptor: descriptor, parsed: parsed,
                isStatic: insn.opcode == .invokestatic, depth: &depth, offset: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, isReferenceNative(owner: owner, name: name) {
            try emitReferenceNative(name: name, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "jdk/internal/misc/VM", name == "addFinalRefCount" {
            _ = try popIntSlot(depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/concurrent/ThreadLocalRandom" {
            try emitProbe(name: name, depth: &depth)
            return
        }
        if isComparableClassFor(owner: owner, name: name, descriptor: descriptor) {
            let key = try popRefSlot(depth: &depth)
            let r = fresh("%ccf")
            emit("  \(r) = call ptr @spacebound_comparable_class_for(ptr \(key))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == lockSupportOwner {
            try emitLockSupport(name: name, descriptor: descriptor, depth: &depth, offset: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Class", name == "descriptorString" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cds")
            emit("  \(r) = call ptr @spacebound_class_descriptor(ptr \(recv))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/reflect/Array" {
            try emitReflectArray(name: name, descriptor: descriptor, depth: &depth, offset: insn.offset)
            return
        }
        if insn.opcode != .invokestatic,
            let operation = unsafeOperation(owner: owner, name: name, descriptor: descriptor)
        {
            try emitUnsafe(operation, inSession: owner == scopedMemoryAccess, insn: insn, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Thread", name == "onSpinWait",
            descriptor == "()V" {
            // A spin hint with no semantics: nothing to emit.
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Thread", name == "interrupted",
            descriptor == "()Z" {
            let r = fresh("%tintd")
            emit("  \(r) = call i32 @spacebound_thread_interrupted()")
            pushIntValue(r, depth: &depth)
            return
        }
        // Owner-agnostic like addSuppressed: an app method literally named
        // wait/notify with these descriptors would collide, but no Beta
        // probe does, and Object.wait is the only hierarchy provider.
        if insn.opcode != .invokestatic, name == "wait",
            descriptor == "()V" || descriptor == "(J)V" || descriptor == "(JI)V" {
            var nanos = "0"
            var millis = "0"
            if descriptor != "()V" {
                if descriptor == "(JI)V" {
                    nanos = try popIntSlot(depth: &depth)
                }
                millis = try popLongSlot(depth: &depth)
            }
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_monitor_wait(ptr \(recv), i64 \(millis), i32 \(nanos))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, name == "notify", descriptor == "()V" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_monitor_notify(ptr \(recv), i32 0)")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, name == "notifyAll", descriptor == "()V" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_monitor_notify(ptr \(recv), i32 1)")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, name == "printStackTrace", descriptor == "()V",
            !hasJDKVersion(printStreamClass)
        {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_exception_print_stack(ptr \(recv), i32 1)")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, name == "printStackTrace",
            descriptor == "(Ljava/io/PrintStream;)V" || descriptor == "()V" {
            let target: String
            if descriptor == "()V" {
                target = fresh("%std")
                emit("  \(target) = ptrtoint ptr \(standardStream("err")) to i64")
            } else {
                target = try popSlot(depth: &depth)
            }
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let stream = try emitNullCheck(target, offset: insn.offset)
            guard hasJDKVersion(printStreamClass) else {
                emit("  call void @spacebound_exception_print_stack(ptr \(recv), i32 \(printStreamNumber(stream)))")
                emitPendingCheck(at: insn.offset)
                return
            }
            try emitForPrintStream(stream) { emitter in
                let number = emitter.printStreamNumber(stream)
                emitter.emit("  call void @spacebound_exception_print_stack(ptr \(recv), i32 \(number))")
                emitter.emitPendingCheck(at: insn.offset)
            } made: { emitter in
                let text = emitter.fresh("%pst")
                emitter.declares.insert("declare ptr @spacebound_exception_stack_text(ptr)")
                emitter.emit("  \(text) = call ptr @spacebound_exception_stack_text(ptr \(recv))")
                var depth = depth
                emitter.reserveSlots(depth + 2)
                emitter.pushPtr(stream, depth: &depth)
                emitter.pushPtr(text, depth: &depth)
                let println = "(Ljava/lang/String;)V"
                try emitter.emitVirtualCall(
                    insn: insn, owner: printStreamClass, name: "println", descriptor: println,
                    parsed: try parseMethodDescriptor(println), depth: &depth)
            }
            return
        }
        if insn.opcode != .invokestatic, name == "printStackTrace", descriptor == "(Ljava/io/PrintWriter;)V" {
            // The writer prints the text, so that a subclass can change how.
            let writer = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let text = fresh("%pst")
            declares.insert("declare ptr @spacebound_exception_stack_text(ptr)")
            emit("  \(text) = call ptr @spacebound_exception_stack_text(ptr \(recv))")
            pushPtr(writer, depth: &depth)
            pushPtr(text, depth: &depth)
            let println = stackTraceWriterMethod
            try emitVirtualCall(
                insn: insn, owner: println.className, name: println.name, descriptor: println.descriptor,
                parsed: try parseMethodDescriptor(println.descriptor), depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/String", name == "join",
            descriptor == "(Ljava/lang/CharSequence;[Ljava/lang/CharSequence;)Ljava/lang/String;" {
            let parts = try popRefSlot(depth: &depth)
            let delim = try popRefSlot(depth: &depth)
            let r = fresh("%jn2")
            emit("  \(r) = call ptr @spacebound_string_join_seq(ptr \(delim), ptr \(parts))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Arrays" {
            if name == "toString" {
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%ats")
                emit("  \(r) = call ptr @spacebound_arrays_tostring(ptr \(arr))")
                pushPtr(r, depth: &depth)
                return
            }
            if name == "equals", descriptor == "([III[III)Z" {
                let b1 = try popIntSlot(depth: &depth)
                let b0 = try popIntSlot(depth: &depth)
                let b = try popRefSlot(depth: &depth)
                let a1 = try popIntSlot(depth: &depth)
                let a0 = try popIntSlot(depth: &depth)
                let a = try popRefSlot(depth: &depth)
                let r = fresh("%aeqr")
                emit("  \(r) = call i32 @spacebound_arrays_equals_range_int(ptr \(a), i32 \(a0), i32 \(a1), ptr \(b), i32 \(b0), i32 \(b1))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "equals" {
                let b = try popRefSlot(depth: &depth)
                let a = try popRefSlot(depth: &depth)
                let r = fresh("%aeq")
                emit("  \(r) = call i32 @spacebound_arrays_equals(ptr \(a), ptr \(b))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "copyOf" {
                let n = try popIntSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%acp")
                emit("  \(r) = call ptr @spacebound_arrays_copyof(ptr \(arr), i32 \(n))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "copyOfRange", descriptor == "([III)[I" {
                let to = try popIntSlot(depth: &depth)
                let from = try popIntSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%acr")
                emit("  \(r) = call ptr @spacebound_arrays_copy_range_int(ptr \(arr), i32 \(from), i32 \(to))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "copyOfRange" {
                let to = try popIntSlot(depth: &depth)
                let from = try popIntSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%acrx")
                emit("  \(r) = call ptr @spacebound_arrays_copy_range(ptr \(arr), i32 \(from), i32 \(to))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "sort", descriptor == "([J)V" {
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_sort_long(ptr \(arr))")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "equals", descriptor == "([D[D)Z" {
                let b = try popRefSlot(depth: &depth)
                let a = try popRefSlot(depth: &depth)
                let r = fresh("%aed")
                emit("  \(r) = call i32 @spacebound_arrays_equals_double(ptr \(a), ptr \(b))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "fill", descriptor == "([II)V" {
                let v = try popIntSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_fill_int(ptr \(arr), i32 \(v))")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "sort", descriptor == "([I)V" {
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_sort_int(ptr \(arr))")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "binarySearch", descriptor == "([II)I" {
                let key = try popIntSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%absr")
                emit("  \(r) = call i32 @spacebound_arrays_binary_search_int(ptr \(arr), i32 \(key))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "hashCode" {
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%ahc")
                emit("  \(r) = call i32 @spacebound_arrays_hash(ptr \(arr))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "sort", descriptor == "([B)V" {
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_sort_byte(ptr \(arr))")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "binarySearch", descriptor == "([JJ)I" {
                let key = try popLongSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%absl")
                emit("  \(r) = call i32 @spacebound_arrays_binary_search_long(ptr \(arr), i64 \(key))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "compare" {
                let b = try popRefSlot(depth: &depth)
                let a = try popRefSlot(depth: &depth)
                let r = fresh("%acmp")
                emit("  \(r) = call i32 @spacebound_arrays_compare(ptr \(a), ptr \(b))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "mismatch" {
                let b = try popRefSlot(depth: &depth)
                let a = try popRefSlot(depth: &depth)
                let r = fresh("%amis")
                emit("  \(r) = call i32 @spacebound_arrays_mismatch(ptr \(a), ptr \(b))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "fill", descriptor == "([IIII)V" {
                let v = try popIntSlot(depth: &depth)
                let to = try popIntSlot(depth: &depth)
                let from = try popIntSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_fill_range_int(ptr \(arr), i32 \(from), i32 \(to), i32 \(v))")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "deepEquals", descriptor == "([Ljava/lang/Object;[Ljava/lang/Object;)Z" {
                let b = try popRefSlot(depth: &depth)
                let a = try popRefSlot(depth: &depth)
                let r = fresh("%ade")
                emit("  \(r) = call i32 @spacebound_arrays_deep_equals(ptr \(a), ptr \(b))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "deepHashCode", descriptor == "([Ljava/lang/Object;)I" {
                let a = try popRefSlot(depth: &depth)
                let r = fresh("%adh")
                emit("  \(r) = call i32 @spacebound_arrays_deep_hash(ptr \(a))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "deepToString", descriptor == "([Ljava/lang/Object;)Ljava/lang/String;" {
                let a = try popRefSlot(depth: &depth)
                let r = fresh("%adt")
                emit("  \(r) = call ptr @spacebound_arrays_deep_tostring(ptr \(a))")
                pushPtr(r, depth: &depth)
                return
            }
            if name == "sort", descriptor == "([III)V" {
                let to = try popIntSlot(depth: &depth)
                let from = try popIntSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_sort_range_int(ptr \(arr), i32 \(from), i32 \(to))")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "sort" {
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_sort(ptr \(arr))")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "binarySearch", descriptor == "([Ljava/lang/Object;Ljava/lang/Object;)I" {
                let key = try popRefSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%abso")
                emit("  \(r) = call i32 @spacebound_arrays_binary_search_obj(ptr \(arr), ptr \(key))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "binarySearch", descriptor == "([DD)I" {
                let key = try popLongSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                let r = fresh("%absd")
                emit("  \(r) = call i32 @spacebound_arrays_binary_search(ptr \(arr), i64 \(key), i32 68)")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "binarySearch" {
                let key32 = try popIntSlot(depth: &depth)
                let key = fresh("%absk")
                emit("  \(key) = zext i32 \(key32) to i64")
                let arr = try popRefSlot(depth: &depth)
                let kind = descriptor.hasPrefix("([S") ? 83 : descriptor.hasPrefix("([C") ? 67 : 70
                let r = fresh("%absx")
                emit("  \(r) = call i32 @spacebound_arrays_binary_search(ptr \(arr), i64 \(key), i32 \(kind))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "fill", descriptor == "([Ljava/lang/Object;Ljava/lang/Object;)V" {
                let value = try popRefSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_fill(ptr \(arr), i64 0, ptr \(value), i32 1)")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "fill", descriptor == "([JJ)V" || descriptor == "([DD)V" {
                let bits = try popLongSlot(depth: &depth)
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_fill(ptr \(arr), i64 \(bits), ptr null, i32 0)")
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "fill" {
                let bits32 = try popIntSlot(depth: &depth)
                let bits = fresh("%afb")
                emit("  \(bits) = zext i32 \(bits32) to i64")
                let arr = try popRefSlot(depth: &depth)
                emit("  call void @spacebound_arrays_fill(ptr \(arr), i64 \(bits), ptr null, i32 0)")
                emitPendingCheck(at: insn.offset)
                return
            }
        }
        if insn.opcode == .invokestatic, owner == "java/util/Optional",
            name == "of" || name == "ofNullable",
            descriptor == "(Ljava/lang/Object;)Ljava/util/Optional;" {
            let v = try popRefSlot(depth: &depth)
            let r = fresh("%oof")
            let nullable = name == "ofNullable" ? 1 : 0
            emit("  \(r) = call ptr @spacebound_optional_of(ptr \(v), i32 \(nullable))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "isPresent",
            descriptor == "()Z" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%oip")
            emit("  \(r) = call i32 @spacebound_optional_is_present(ptr \(recv))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "isEmpty",
            descriptor == "()Z" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%oie")
            emit("  \(r) = call i32 @spacebound_optional_is_empty(ptr \(recv))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "get",
            descriptor == "()Ljava/lang/Object;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%og")
            emit("  \(r) = call ptr @spacebound_optional_get(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "orElseThrow",
            descriptor == "()Ljava/lang/Object;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%oet")
            emit("  \(r) = call ptr @spacebound_optional_or_else_throw(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "map",
            descriptor == "(Ljava/util/function/Function;)Ljava/util/Optional;" {
            let mapper = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let slot = vtableIndex(
                of: "apply", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", in: context) ?? -1
            let r = fresh("%omap")
            emit("  \(r) = call ptr @spacebound_optional_map(ptr \(recv), ptr \(mapper), i32 \(slot))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "filter",
            descriptor == "(Ljava/util/function/Predicate;)Ljava/util/Optional;" {
            let predicate = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let slot = vtableIndex(
                of: "test", descriptor: "(Ljava/lang/Object;)Z", in: context) ?? -1
            let r = fresh("%ofil")
            emit("  \(r) = call ptr @spacebound_optional_filter(ptr \(recv), ptr \(predicate), i32 \(slot))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "ifPresent",
            descriptor == "(Ljava/util/function/Consumer;)V" {
            let action = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let slot = vtableIndex(
                of: "accept", descriptor: "(Ljava/lang/Object;)V", in: context) ?? -1
            emit("  call void @spacebound_optional_if_present(ptr \(recv), ptr \(action), i32 \(slot))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "orElseGet",
            descriptor == "(Ljava/util/function/Supplier;)Ljava/lang/Object;" {
            let supplier = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let slot = vtableIndex(of: "get", descriptor: "()Ljava/lang/Object;", in: context) ?? -1
            let r = fresh("%oeg")
            emit("  \(r) = call ptr @spacebound_optional_or_else_get(ptr \(recv), ptr \(supplier), i32 \(slot))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "flatMap",
            descriptor == "(Ljava/util/function/Function;)Ljava/util/Optional;" {
            let mapper = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let slot = vtableIndex(
                of: "apply", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", in: context) ?? -1
            let r = fresh("%ofm")
            emit("  \(r) = call ptr @spacebound_optional_flat_map(ptr \(recv), ptr \(mapper), i32 \(slot))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "or",
            descriptor == "(Ljava/util/function/Supplier;)Ljava/util/Optional;" {
            let supplier = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let slot = vtableIndex(of: "get", descriptor: "()Ljava/lang/Object;", in: context) ?? -1
            let r = fresh("%oor")
            emit("  \(r) = call ptr @spacebound_optional_or(ptr \(recv), ptr \(supplier), i32 \(slot))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "ifPresentOrElse",
            descriptor == "(Ljava/util/function/Consumer;Ljava/lang/Runnable;)V" {
            let empty = try popRefSlot(depth: &depth)
            let action = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let actionSlot = vtableIndex(
                of: "accept", descriptor: "(Ljava/lang/Object;)V", in: context) ?? -1
            let emptySlot = vtableIndex(of: "run", descriptor: "()V", in: context) ?? -1
            emit("  call void @spacebound_optional_if_else(ptr \(recv), ptr \(action), i32 \(actionSlot), ptr \(empty), i32 \(emptySlot))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "equals",
            descriptor == "(Ljava/lang/Object;)Z" {
            let other = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%oeq")
            emit("  \(r) = call i32 @spacebound_optional_equals(ptr \(recv), ptr \(other))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "hashCode",
            descriptor == "()I" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ohc")
            emit("  \(r) = call i32 @spacebound_optional_hash(ptr \(recv))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "toString",
            descriptor == "()Ljava/lang/String;" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ots")
            emit("  \(r) = call ptr @spacebound_optional_tostring(ptr \(recv))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/util/Optional", name == "orElseThrow",
            descriptor == "(Ljava/util/function/Supplier;)Ljava/lang/Object;" {
            let supplier = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let slot = vtableIndex(of: "get", descriptor: "()Ljava/lang/Object;", in: context) ?? -1
            let r = fresh("%oets")
            emit("  \(r) = call ptr @spacebound_optional_or_else_throw_sup(ptr \(recv), ptr \(supplier), i32 \(slot))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Runtime", name == "getRuntime",
            descriptor == "()Ljava/lang/Runtime;" {
            let r = fresh("%rt")
            emit("  \(r) = call ptr @spacebound_runtime_get()")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Runtime", name == "availableProcessors",
            descriptor == "()I" {
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%rap")
            emit("  \(r) = call i32 @spacebound_runtime_available_processors(ptr \(recv))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "valueOf",
            descriptor == "(Ljava/lang/String;)Ljava/lang/Integer;" {
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%ivs")
            emit("  \(r) = call ptr @spacebound_integer_valueof_str(ptr \(s))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "bitCount",
            descriptor == "(I)I" {
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%ibc")
            emit("  \(r) = call i32 @spacebound_integer_bitcount(i32 \(v))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "toString",
            descriptor == "(J)Ljava/lang/String;" {
            let v = try popLongSlot(depth: &depth)
            let r = fresh("%lts")
            emit("  \(r) = call ptr @spacebound_long_tostring(i64 \(v))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double", name == "parseDouble",
            descriptor == "(Ljava/lang/String;)D" {
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%pd")
            emit("  \(r) = call double @spacebound_double_parse(ptr \(s))")
            let bits = fresh("%pdb")
            emit("  \(bits) = bitcast double \(r) to i64")
            emit("  store i64 \(bits), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Float", name == "parseFloat",
            descriptor == "(Ljava/lang/String;)F" {
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%pf")
            emit("  \(r) = call float @spacebound_float_parse(ptr \(s))")
            let bits = fresh("%pfb")
            emit("  \(bits) = bitcast float \(r) to i32")
            pushIntValue(bits, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Boolean", name == "toString",
            descriptor == "(Z)Ljava/lang/String;" {
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%bts")
            emit("  \(r) = call ptr @spacebound_boolean_tostring(i32 \(v))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character" {
            let fn: String?
            switch (name, descriptor) {
            case ("isDigit", "(C)Z"): fn = "spacebound_character_is_digit"
            case ("isLetter", "(C)Z"): fn = "spacebound_character_is_letter"
            case ("isWhitespace", "(C)Z"): fn = "spacebound_character_is_whitespace"
            case ("isUpperCase", "(C)Z"): fn = "spacebound_character_is_upper"
            case ("isLowerCase", "(C)Z"): fn = "spacebound_character_is_lower"
            case ("getNumericValue", "(C)I"): fn = "spacebound_character_numeric"
            case ("toUpperCase", "(C)C"): fn = "spacebound_character_upper"
            case ("toLowerCase", "(C)C"): fn = "spacebound_character_lower"
            case ("isSurrogate", "(C)Z"): fn = "spacebound_character_is_surrogate"
            case ("isLetterOrDigit", "(C)Z"): fn = "spacebound_character_is_letter_or_digit"
            case ("isDefined", "(C)Z"): fn = "spacebound_character_is_defined"
            case ("getType", "(C)I"), ("getType", "(I)I"): fn = "spacebound_character_get_type"
            case ("isJavaIdentifierStart", "(C)Z"), ("isJavaIdentifierStart", "(I)Z"): fn = "spacebound_character_is_id_start"
            case ("isJavaIdentifierPart", "(C)Z"), ("isJavaIdentifierPart", "(I)Z"): fn = "spacebound_character_is_id_part"
            case ("isSpaceChar", "(C)Z"): fn = "spacebound_character_is_space_char"
            case ("isTitleCase", "(C)Z"): fn = "spacebound_character_is_title"
            case ("toTitleCase", "(C)C"), ("toTitleCase", "(I)I"): fn = "spacebound_character_to_title"
            case ("toUpperCase", "(I)I"): fn = "spacebound_character_upper"
            case ("toLowerCase", "(I)I"): fn = "spacebound_character_lower"
            case ("isDigit", "(I)Z"): fn = "spacebound_character_is_digit"
            case ("isLetter", "(I)Z"): fn = "spacebound_character_is_letter"
            case ("isWhitespace", "(I)Z"): fn = "spacebound_character_is_whitespace"
            case ("isLowerCase", "(I)Z"): fn = "spacebound_character_is_lower"
            case ("isUpperCase", "(I)Z"): fn = "spacebound_character_is_upper"
            case ("isDefined", "(I)Z"): fn = "spacebound_character_is_defined"
            default: fn = nil
            }
            if let fn {
                let ch = try popIntSlot(depth: &depth)
                let r = fresh("%chx")
                emit("  \(r) = call i32 @\(fn)(i32 \(ch))")
                pushIntValue(r, depth: &depth)
                return
            }
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "gc", descriptor == "()V" {
            emit("  call void @spacebound_system_gc()")
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Thread", name == "sleep",
            descriptor == "(J)V" {
            let ms = try popLongSlot(depth: &depth)
            emit("  call void @spacebound_thread_sleep(i64 \(ms))")
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "parseInt",
            descriptor == "(Ljava/lang/String;I)I" {
            let radix = try popIntSlot(depth: &depth)
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%ipr")
            emit("  \(r) = call i32 @spacebound_integer_parse_radix(ptr \(s), i32 \(radix))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer",
            name == "toBinaryString" || name == "toOctalString",
            descriptor == "(I)Ljava/lang/String;" {
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%itr")
            let radix = name == "toBinaryString" ? 2 : 8
            let bits = fresh("%itu")
            emit("  \(bits) = zext i32 \(v) to i64")
            emit("  \(r) = call ptr @spacebound_long_to_radix(i64 \(bits), i32 \(radix))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer",
            name == "highestOneBit" || name == "numberOfLeadingZeros" || name == "signum" || name == "compare",
            descriptor == "(I)I" || descriptor == "(II)I" {
            if descriptor == "(II)I" {
                let b = try popIntSlot(depth: &depth)
                let a = try popIntSlot(depth: &depth)
                let r = fresh("%icmp")
                emit("  \(r) = call i32 @spacebound_integer_compare(i32 \(a), i32 \(b))")
                pushIntValue(r, depth: &depth)
            } else {
                let v = try popIntSlot(depth: &depth)
                let fn = name == "highestOneBit" ? "spacebound_integer_highest_one"
                    : name == "numberOfLeadingZeros" ? "spacebound_integer_nlz" : "spacebound_integer_signum"
                let r = fresh("%iun")
                emit("  \(r) = call i32 @\(fn)(i32 \(v))")
                pushIntValue(r, depth: &depth)
            }
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "parseLong",
            descriptor == "(Ljava/lang/String;I)J" {
            let radix = try popIntSlot(depth: &depth)
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%lpr")
            emit("  \(r) = call i64 @spacebound_long_parse_radix(ptr \(s), i32 \(radix))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double", name == "toString",
            descriptor == "(D)Ljava/lang/String;" {
            let v = try popLongSlot(depth: &depth)
            let r = fresh("%dts")
            emit("  \(r) = call ptr @spacebound_double_tostring(i64 \(v))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Float", name == "toString",
            descriptor == "(F)Ljava/lang/String;" {
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%fts")
            emit("  \(r) = call ptr @spacebound_float_tostring(i32 \(v))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double", name == "isFinite",
            descriptor == "(D)Z" {
            let v = try popLongSlot(depth: &depth)
            let r = fresh("%dfn")
            emit("  \(r) = call i32 @spacebound_double_is_finite(i64 \(v))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Boolean",
            name == "logicalAnd" || name == "logicalOr" || name == "logicalXor",
            descriptor == "(ZZ)Z" {
            let b = try popIntSlot(depth: &depth)
            let a = try popIntSlot(depth: &depth)
            let op = name == "logicalAnd" ? 1 : name == "logicalOr" ? 2 : 3
            let r = fresh("%blg")
            emit("  \(r) = call i32 @spacebound_boolean_logic(i32 \(a), i32 \(b), i32 \(op))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects",
            name == "isNull" || name == "nonNull",
            descriptor == "(Ljava/lang/Object;)Z" {
            let o = try popRefSlot(depth: &depth)
            let fn = name == "isNull" ? "spacebound_objects_isnull" : "spacebound_objects_nonnull"
            let r = fresh("%oin")
            emit("  \(r) = call i32 @\(fn)(ptr \(o))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "checkIndex",
            descriptor == "(II)I" {
            let length = try popIntSlot(depth: &depth)
            let index = try popIntSlot(depth: &depth)
            let r = fresh("%oci")
            emit("  \(r) = call i32 @spacebound_objects_check_index(i32 \(index), i32 \(length))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "toHexString",
            descriptor == "(J)Ljava/lang/String;" {
            let v = try popLongSlot(depth: &depth)
            let r = fresh("%lhx")
            emit("  \(r) = call ptr @spacebound_long_to_hex(i64 \(v))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "parseUnsignedInt",
            descriptor == "(Ljava/lang/String;)I" {
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%ipu")
            emit("  \(r) = call i32 @spacebound_integer_parse_unsigned(ptr \(s))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Double", name == "compare",
            descriptor == "(DD)I" {
            let b = try popLongSlot(depth: &depth)
            let a = try popLongSlot(depth: &depth)
            let r = fresh("%dcmp")
            emit("  \(r) = call i32 @spacebound_double_compare(i64 \(a), i64 \(b))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "hash",
            descriptor == "([Ljava/lang/Object;)I" {
            let arr = try popRefSlot(depth: &depth)
            let r = fresh("%ohs")
            emit("  \(r) = call i32 @spacebound_objects_hash_array(ptr \(arr))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character", name == "toString",
            descriptor == "(C)Ljava/lang/String;" {
            let ch = try popIntSlot(depth: &depth)
            let r = fresh("%cts")
            emit("  \(r) = call ptr @spacebound_character_tostring(i32 \(ch))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character", name == "toString",
            descriptor == "(I)Ljava/lang/String;" {
            let cp = try popIntSlot(depth: &depth)
            let r = fresh("%cti")
            emit("  \(r) = call ptr @spacebound_character_tostring_cp(i32 \(cp))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character",
            name == "charCount" || name == "isBmpCodePoint" || name == "isSupplementaryCodePoint"
                || name == "hashCode",
            descriptor == "(I)I" || descriptor == "(I)Z" || descriptor == "(C)I" {
            let v = try popIntSlot(depth: &depth)
            let fn = name == "charCount" ? "spacebound_character_char_count"
                : name == "isBmpCodePoint" ? "spacebound_character_is_bmp"
                : name == "isSupplementaryCodePoint" ? "spacebound_character_is_supp"
                : ""
            let r = fresh("%cch")
            if name == "hashCode" {
                emit("  \(r) = and i32 \(v), 65535")
            } else {
                emit("  \(r) = call i32 @\(fn)(i32 \(v))")
            }
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character", name == "compare",
            descriptor == "(CC)I" {
            let b = try popIntSlot(depth: &depth)
            let a = try popIntSlot(depth: &depth)
            let r = fresh("%ccmp")
            emit("  \(r) = call i32 @spacebound_character_compare(i32 \(a), i32 \(b))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character", name == "toChars",
            descriptor == "(I)[C" {
            let cp = try popIntSlot(depth: &depth)
            let r = fresh("%ctc")
            emit("  \(r) = call ptr @spacebound_character_to_chars(i32 \(cp))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/System", name == "getenv",
            descriptor == "(Ljava/lang/String;)Ljava/lang/String;" {
            let key = try popRefSlot(depth: &depth)
            let r = fresh("%genv")
            emit("  \(r) = call ptr @spacebound_system_getenv(ptr \(key))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "requireNonNullElse",
            descriptor == "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;" {
            let fallback = try popRefSlot(depth: &depth)
            let obj = try popRefSlot(depth: &depth)
            let r = fresh("%rne")
            emit("  \(r) = call ptr @spacebound_objects_require_else(ptr \(obj), ptr \(fallback))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects",
            name == "checkFromToIndex" || name == "checkFromIndexSize",
            descriptor == "(III)I" {
            let length = try popIntSlot(depth: &depth)
            let second = try popIntSlot(depth: &depth)
            let from = try popIntSlot(depth: &depth)
            let fn = name == "checkFromToIndex"
                ? "spacebound_objects_check_from_to" : "spacebound_objects_check_from_size"
            let r = fresh("%ocf")
            emit("  \(r) = call i32 @\(fn)(i32 \(from), i32 \(second), i32 \(length))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Float",
            name == "isInfinite" || name == "isFinite", descriptor == "(F)Z" {
            let bits = try popIntSlot(depth: &depth)
            let fn = name == "isInfinite" ? "spacebound_float_is_infinite" : "spacebound_float_is_finite"
            let r = fresh("%ffn")
            emit("  \(r) = call i32 @\(fn)(i32 \(bits))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Boolean", name == "compare",
            descriptor == "(ZZ)I" {
            let b = try popIntSlot(depth: &depth)
            let a = try popIntSlot(depth: &depth)
            let r = fresh("%bcmp")
            emit("  \(r) = call i32 @spacebound_boolean_compare(i32 \(a), i32 \(b))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, (owner == "java/lang/Integer" || owner == "java/lang/Long"),
            name == "toUnsignedString" {
            if owner == "java/lang/Integer" {
                let radix = descriptor == "(II)Ljava/lang/String;" ? try popIntSlot(depth: &depth) : "10"
                let v = try popIntSlot(depth: &depth)
                let r = fresh("%ius")
                emit("  \(r) = call ptr @spacebound_integer_to_unsigned(i32 \(v), i32 \(radix))")
                pushPtr(r, depth: &depth)
            } else {
                let radix = descriptor == "(JI)Ljava/lang/String;" ? try popIntSlot(depth: &depth) : "10"
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%lus")
                emit("  \(r) = call ptr @spacebound_long_to_unsigned(i64 \(v), i32 \(radix))")
                pushPtr(r, depth: &depth)
            }
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer",
            name == "compareUnsigned" || name == "divideUnsigned" || name == "remainderUnsigned"
                || name == "sum" || name == "max" || name == "min" || name == "rotateLeft" || name == "rotateRight",
            descriptor == "(II)I" {
            let b = try popIntSlot(depth: &depth)
            let a = try popIntSlot(depth: &depth)
            let r = fresh("%iop")
            switch name {
            case "compareUnsigned":
                emit("  \(r) = call i32 @spacebound_integer_compare_unsigned(i32 \(a), i32 \(b))")
            case "divideUnsigned":
                emit("  \(r) = call i32 @spacebound_integer_div_unsigned(i32 \(a), i32 \(b))")
            case "remainderUnsigned":
                emit("  \(r) = call i32 @spacebound_integer_rem_unsigned(i32 \(a), i32 \(b))")
            case "rotateLeft":
                emit("  \(r) = call i32 @spacebound_integer_rotate_left(i32 \(a), i32 \(b))")
            case "rotateRight":
                emit("  \(r) = call i32 @spacebound_integer_rotate_right(i32 \(a), i32 \(b))")
            case "sum":
                emit("  \(r) = add i32 \(a), \(b)")
            case "max":
                emit("  \(r) = call i32 @spacebound_math_max_i(i32 \(a), i32 \(b))")
            default:
                emit("  \(r) = call i32 @spacebound_math_min_i(i32 \(a), i32 \(b))")
            }
            pushIntValue(r, depth: &depth)
            if name == "divideUnsigned" || name == "remainderUnsigned" {
                emitPendingCheck(at: insn.offset)
            }
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer",
            name == "reverse" || name == "reverseBytes", descriptor == "(I)I" {
            let v = try popIntSlot(depth: &depth)
            let fn = name == "reverse" ? "spacebound_integer_reverse" : "spacebound_integer_reverse_bytes"
            let r = fresh("%irv")
            emit("  \(r) = call i32 @\(fn)(i32 \(v))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "toUnsignedLong",
            descriptor == "(I)J" {
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%iul")
            emit("  \(r) = call i64 @spacebound_integer_to_unsigned_long(i32 \(v))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "parseUnsignedInt",
            descriptor == "(Ljava/lang/String;I)I" {
            let radix = try popIntSlot(depth: &depth)
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%ipur")
            emit("  \(r) = call i32 @spacebound_integer_parse_unsigned_radix(ptr \(s), i32 \(radix))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "decode",
            descriptor == "(Ljava/lang/String;)Ljava/lang/Integer;" {
            let s = try popRefSlot(depth: &depth)
            let v = fresh("%idc")
            emit("  \(v) = call i32 @spacebound_integer_decode(ptr \(s))")
            let o = fresh("%idb")
            emit("  \(o) = call ptr @spacebound_integer_valueof(i32 \(v))")
            pushPtr(o, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "compareUnsigned",
            descriptor == "(JJ)I" {
            let b = try popLongSlot(depth: &depth)
            let a = try popLongSlot(depth: &depth)
            let r = fresh("%lcu")
            emit("  \(r) = call i32 @spacebound_long_compare_unsigned(i64 \(a), i64 \(b))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "parseUnsignedLong",
            descriptor == "(Ljava/lang/String;)J" {
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%lpu")
            emit("  \(r) = call i64 @spacebound_long_parse_unsigned(ptr \(s))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "bitCount",
            descriptor == "(J)I" {
            let v = try popLongSlot(depth: &depth)
            let r = fresh("%lbc")
            emit("  \(r) = call i32 @spacebound_long_bitcount(i64 \(v))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long", name == "reverse",
            descriptor == "(J)J" {
            let v = try popLongSlot(depth: &depth)
            let r = fresh("%lrv")
            emit("  \(r) = call i64 @spacebound_long_reverse(i64 \(v))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character", name == "forDigit",
            descriptor == "(II)C" {
            let radix = try popIntSlot(depth: &depth)
            let digit = try popIntSlot(depth: &depth)
            let r = fresh("%cfd")
            emit("  \(r) = call i32 @spacebound_character_for_digit(i32 \(digit), i32 \(radix))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Character", name == "digit",
            descriptor == "(CI)I" || descriptor == "(II)I" {
            let radix = try popIntSlot(depth: &depth)
            let ch = try popIntSlot(depth: &depth)
            let r = fresh("%cdg")
            emit("  \(r) = call i32 @spacebound_character_digit(i32 \(ch), i32 \(radix))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "toString",
            descriptor == "(II)Ljava/lang/String;" {
            let radix = try popIntSlot(depth: &depth)
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%itsr")
            emit("  \(r) = call ptr @spacebound_integer_to_radix(i32 \(v), i32 \(radix))")
            pushPtr(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer",
            name == "lowestOneBit" || name == "numberOfTrailingZeros" || name == "hashCode",
            descriptor == "(I)I" {
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%ibit")
            if name == "hashCode" {
                emit("  \(r) = add i32 \(v), 0")
            } else {
                let fn = name == "lowestOneBit" ? "spacebound_integer_lowest_one" : "spacebound_integer_ntz"
                emit("  \(r) = call i32 @\(fn)(i32 \(v))")
            }
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Integer", name == "valueOf",
            descriptor == "(Ljava/lang/String;I)Ljava/lang/Integer;" {
            let radix = try popIntSlot(depth: &depth)
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%ivr")
            emit("  \(r) = call ptr @spacebound_integer_valueof_radix(ptr \(s), i32 \(radix))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, owner == "java/lang/Integer" {
            if name == "compareTo", descriptor == "(Ljava/lang/Integer;)I" {
                let other = try popRefSlot(depth: &depth)
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let r = fresh("%icto")
                emit("  \(r) = call i32 @spacebound_integer_compare_to(ptr \(recv), ptr \(other))")
                pushIntValue(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "byteValue" || name == "shortValue", descriptor == "()B" || descriptor == "()S" {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let v = fresh("%inw")
                emit("  \(v) = call i32 @spacebound_integer_intvalue(ptr \(recv))")
                let narrowed = fresh("%inwn")
                if name == "byteValue" {
                    let t = fresh("%ib8")
                    emit("  \(t) = trunc i32 \(v) to i8")
                    emit("  \(narrowed) = sext i8 \(t) to i32")
                } else {
                    let t = fresh("%is16")
                    emit("  \(t) = trunc i32 \(v) to i16")
                    emit("  \(narrowed) = sext i16 \(t) to i32")
                }
                pushIntValue(narrowed, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "longValue", descriptor == "()J" {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let v = fresh("%ilv")
                emit("  \(v) = call i32 @spacebound_integer_intvalue(ptr \(recv))")
                let wide = fresh("%ilw")
                emit("  \(wide) = sext i32 \(v) to i64")
                emit("  store i64 \(wide), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "floatValue", descriptor == "()F" {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let v = fresh("%ifv")
                emit("  \(v) = call i32 @spacebound_integer_intvalue(ptr \(recv))")
                let f = fresh("%iff")
                emit("  \(f) = sitofp i32 \(v) to float")
                let bits = fresh("%ifb")
                emit("  \(bits) = bitcast float \(f) to i32")
                pushIntValue(bits, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "doubleValue", descriptor == "()D" {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let v = fresh("%idv")
                emit("  \(v) = call i32 @spacebound_integer_intvalue(ptr \(recv))")
                let d = fresh("%idd")
                emit("  \(d) = sitofp i32 \(v) to double")
                let bits = fresh("%idb")
                emit("  \(bits) = bitcast double \(d) to i64")
                emit("  store i64 \(bits), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "toString", descriptor == "()Ljava/lang/String;" {
                let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
                let v = fresh("%its")
                emit("  \(v) = call i32 @spacebound_integer_intvalue(ptr \(recv))")
                let r = fresh("%itss")
                emit("  \(r) = call ptr @spacebound_string_valueof_int(i32 \(v))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Long" {
            if name == "toString", descriptor == "(JI)Ljava/lang/String;" {
                let radix = try popIntSlot(depth: &depth)
                let v = try popLongSlot(depth: &depth)
                let r = fresh("%ltsr")
                emit("  \(r) = call ptr @spacebound_long_to_radix(i64 \(v), i32 \(radix))")
                pushPtr(r, depth: &depth)
                return
            }
            if name == "toOctalString" || name == "toBinaryString", descriptor == "(J)Ljava/lang/String;" {
                let v = try popLongSlot(depth: &depth)
                let radix = name == "toOctalString" ? 8 : 2
                let r = fresh("%luo")
                emit("  \(r) = call ptr @spacebound_long_to_unsigned(i64 \(v), i32 \(radix))")
                pushPtr(r, depth: &depth)
                return
            }
            if name == "parseUnsignedLong", descriptor == "(Ljava/lang/String;I)J" {
                let radix = try popIntSlot(depth: &depth)
                let s = try popRefSlot(depth: &depth)
                let r = fresh("%lpur")
                emit("  \(r) = call i64 @spacebound_long_parse_unsigned_radix(ptr \(s), i32 \(radix))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "valueOf", descriptor == "(Ljava/lang/String;)Ljava/lang/Long;"
                || descriptor == "(Ljava/lang/String;I)Ljava/lang/Long;" {
                let hasRadix = descriptor == "(Ljava/lang/String;I)Ljava/lang/Long;"
                let radix = hasRadix ? try popIntSlot(depth: &depth) : "10"
                let s = try popRefSlot(depth: &depth)
                let r = fresh("%lvs")
                emit("  \(r) = call ptr @spacebound_long_valueof_str(ptr \(s), i32 \(radix), i32 \(hasRadix ? 1 : 0))")
                pushPtr(r, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "decode", descriptor == "(Ljava/lang/String;)Ljava/lang/Long;" {
                let s = try popRefSlot(depth: &depth)
                let v = fresh("%ldc")
                emit("  \(v) = call i64 @spacebound_long_decode(ptr \(s))")
                let o = fresh("%ldb")
                emit("  \(o) = call ptr @spacebound_long_valueof(i64 \(v))")
                pushPtr(o, depth: &depth)
                emitPendingCheck(at: insn.offset)
                return
            }
            if name == "compare", descriptor == "(JJ)I" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%lcmp")
                emit("  \(r) = call i32 @spacebound_long_compare(i64 \(a), i64 \(b))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "highestOneBit" || name == "lowestOneBit" || name == "reverseBytes",
                descriptor == "(J)J" {
                let v = try popLongSlot(depth: &depth)
                let fn = name == "highestOneBit" ? "spacebound_long_highest_one"
                    : name == "lowestOneBit" ? "spacebound_long_lowest_one" : "spacebound_long_reverse_bytes"
                let r = fresh("%lbit")
                emit("  \(r) = call i64 @\(fn)(i64 \(v))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "numberOfLeadingZeros" || name == "numberOfTrailingZeros" || name == "signum"
                || name == "hashCode", descriptor == "(J)I" {
                let v = try popLongSlot(depth: &depth)
                let fn = name == "numberOfLeadingZeros" ? "spacebound_long_nlz"
                    : name == "numberOfTrailingZeros" ? "spacebound_long_ntz"
                    : name == "signum" ? "spacebound_long_signum" : "spacebound_long_hash"
                let r = fresh("%luni")
                emit("  \(r) = call i32 @\(fn)(i64 \(v))")
                pushIntValue(r, depth: &depth)
                return
            }
            if name == "rotateLeft" || name == "rotateRight", descriptor == "(JI)J" {
                let d = try popIntSlot(depth: &depth)
                let v = try popLongSlot(depth: &depth)
                let fn = name == "rotateLeft" ? "spacebound_long_rotate_left" : "spacebound_long_rotate_right"
                let r = fresh("%lrot")
                emit("  \(r) = call i64 @\(fn)(i64 \(v), i32 \(d))")
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                return
            }
            if name == "sum" || name == "max" || name == "min" || name == "divideUnsigned"
                || name == "remainderUnsigned", descriptor == "(JJ)J" {
                let b = try popLongSlot(depth: &depth)
                let a = try popLongSlot(depth: &depth)
                let r = fresh("%lop")
                switch name {
                case "sum":
                    emit("  \(r) = add i64 \(a), \(b)")
                case "max":
                    emit("  \(r) = call i64 @spacebound_math_max_l(i64 \(a), i64 \(b))")
                case "min":
                    emit("  \(r) = call i64 @spacebound_math_min_l(i64 \(a), i64 \(b))")
                case "divideUnsigned":
                    emit("  \(r) = call i64 @spacebound_long_div_unsigned(i64 \(a), i64 \(b))")
                default:
                    emit("  \(r) = call i64 @spacebound_long_rem_unsigned(i64 \(a), i64 \(b))")
                }
                emit("  store i64 \(r), ptr \(slot(depth))")
                depth += 1
                if name == "divideUnsigned" || name == "remainderUnsigned" {
                    emitPendingCheck(at: insn.offset)
                }
                return
            }
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Byte", name == "parseByte",
            descriptor == "(Ljava/lang/String;)B" {
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%bp")
            emit("  \(r) = call i32 @spacebound_byte_parse(ptr \(s))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Byte", name == "toUnsignedInt",
            descriptor == "(B)I" {
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%bu")
            emit("  \(r) = and i32 \(v), 255")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Short", name == "parseShort",
            descriptor == "(Ljava/lang/String;)S" {
            let s = try popRefSlot(depth: &depth)
            let r = fresh("%spv")
            emit("  \(r) = call i32 @spacebound_short_parse(ptr \(s))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Short", name == "toUnsignedInt",
            descriptor == "(S)I" {
            let v = try popIntSlot(depth: &depth)
            let r = fresh("%su")
            emit("  \(r) = and i32 \(v), 65535")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Float", name == "compare",
            descriptor == "(FF)I" {
            let b = try popIntSlot(depth: &depth)
            let a = try popIntSlot(depth: &depth)
            let r = fresh("%fcmp")
            emit("  \(r) = call i32 @spacebound_float_compare(i32 \(a), i32 \(b))")
            pushIntValue(r, depth: &depth)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/lang/Boolean", name == "getBoolean",
            descriptor == "(Ljava/lang/String;)Z" {
            let nameArg = try popRefSlot(depth: &depth)
            let r = fresh("%bgb")
            emit("  \(r) = call i32 @spacebound_boolean_get(ptr \(nameArg))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "deepEquals",
            descriptor == "(Ljava/lang/Object;Ljava/lang/Object;)Z" {
            let b = try popRefSlot(depth: &depth)
            let a = try popRefSlot(depth: &depth)
            let r = fresh("%ode")
            emit("  \(r) = call i32 @spacebound_objects_deep_equals(ptr \(a), ptr \(b))")
            pushIntValue(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "requireNonNullElseGet",
            descriptor == "(Ljava/lang/Object;Ljava/util/function/Supplier;)Ljava/lang/Object;" {
            let supplier = try popRefSlot(depth: &depth)
            let obj = try popRefSlot(depth: &depth)
            let slot = vtableIndex(of: "get", descriptor: "()Ljava/lang/Object;", in: context) ?? -1
            let r = fresh("%rneg")
            emit("  \(r) = call ptr @spacebound_objects_require_else_get(ptr \(obj), ptr \(supplier), i32 \(slot))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "requireNonNull",
            descriptor == "(Ljava/lang/Object;Ljava/util/function/Supplier;)Ljava/lang/Object;" {
            let supplier = try popRefSlot(depth: &depth)
            let obj = try popRefSlot(depth: &depth)
            let slot = vtableIndex(of: "get", descriptor: "()Ljava/lang/Object;", in: context) ?? -1
            let r = fresh("%rnns")
            emit("  \(r) = call ptr @spacebound_objects_require_msg_sup(ptr \(obj), ptr \(supplier), i32 \(slot))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode == .invokestatic, owner == "java/util/Objects", name == "checkIndex",
            descriptor == "(JJ)J" {
            let length = try popLongSlot(depth: &depth)
            let index = try popLongSlot(depth: &depth)
            let r = fresh("%ocil")
            emit("  \(r) = call i64 @spacebound_objects_check_index_l(i64 \(index), i64 \(length))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
            emitPendingCheck(at: insn.offset)
            return
        }
        if insn.opcode != .invokestatic, name == "initCause",
            descriptor == "(Ljava/lang/Throwable;)Ljava/lang/Throwable;" {
            let cause = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%ic")
            emit("  \(r) = call ptr @spacebound_exception_init_cause(ptr \(recv), ptr \(cause))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: insn.offset)
            return
        }
        try emitStubIntrinsic(
            insn: insn, owner: owner, name: name, descriptor: descriptor, parsed: parsed,
            depth: &depth)
    }

    mutating func emitStubIntrinsic(
        insn: Instruction, owner: String, name: String, descriptor: String,
        parsed: ParsedMethodDescriptor, depth: inout Int
    ) throws {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(context: methodContext, offset: insn.offset, message: message)
        }
        syncLine(at: insn.offset)
        switch (owner, name, descriptor) {
        case ("java/util/regex/Pattern", "compile", "(Ljava/lang/String;)Ljava/util/regex/Pattern;"):
            let regex = try popRefSlot(depth: &depth)
            let pattern = fresh("%pat")
            emit("  \(pattern) = call ptr @spacebound_pattern_compile(ptr \(regex))")
            pushPtr(pattern, depth: &depth)
        case ("java/util/regex/Pattern", "matches", "(Ljava/lang/String;Ljava/lang/CharSequence;)Z"):
            let input = try popRefSlot(depth: &depth)
            let regex = try popRefSlot(depth: &depth)
            let hit = fresh("%pmat")
            emit("  \(hit) = call i32 @spacebound_pattern_matches(ptr \(regex), ptr \(input))")
            pushIntValue(hit, depth: &depth)
        case ("java/util/regex/Pattern", "matcher", "(Ljava/lang/CharSequence;)Ljava/util/regex/Matcher;"):
            let input = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let matcher = fresh("%mch")
            emit("  \(matcher) = call ptr @spacebound_pattern_matcher(ptr \(recv), ptr \(input))")
            pushPtr(matcher, depth: &depth)
        case ("java/util/regex/Matcher", "find", "()Z"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let hit = fresh("%mfd")
            emit("  \(hit) = call i32 @spacebound_matcher_find(ptr \(recv))")
            pushIntValue(hit, depth: &depth)
        case ("java/util/regex/Matcher", "matches", "()Z"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let hit = fresh("%mmt")
            emit("  \(hit) = call i32 @spacebound_matcher_matches(ptr \(recv))")
            pushIntValue(hit, depth: &depth)
        case ("java/util/regex/Matcher", "start", "()I"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let n = fresh("%mst")
            emit("  \(n) = call i32 @spacebound_matcher_start(ptr \(recv))")
            pushIntValue(n, depth: &depth)
        case ("java/util/regex/Matcher", "end", "()I"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let n = fresh("%men")
            emit("  \(n) = call i32 @spacebound_matcher_end(ptr \(recv))")
            pushIntValue(n, depth: &depth)
        case ("java/util/regex/Matcher", "group", "()Ljava/lang/String;"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let g = fresh("%mgr")
            emit("  \(g) = call ptr @spacebound_matcher_group(ptr \(recv))")
            pushPtr(g, depth: &depth)
        case ("java/util/concurrent/atomic/AtomicInteger", "<init>", "()V"):
            _ = try popRefSlot(depth: &depth)
        case ("java/util/concurrent/atomic/AtomicInteger", "<init>", "(I)V"):
            let v = try popIntSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_atomic_int_init(ptr \(recv), i32 \(v))")
        case ("java/util/concurrent/atomic/AtomicInteger", "get", "()I"),
            ("java/util/concurrent/atomic/AtomicInteger", "incrementAndGet", "()I"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let fn = name == "get" ? "spacebound_atomic_int_get" : "spacebound_atomic_int_inc"
            let r = fresh("%ai")
            emit("  \(r) = call i32 @\(fn)(ptr \(recv))")
            pushIntValue(r, depth: &depth)
        case ("java/util/concurrent/atomic/AtomicInteger", "compareAndSet", "(II)Z"):
            let nw = try popIntSlot(depth: &depth)
            let exp = try popIntSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%cas")
            emit("  \(r) = call i32 @spacebound_atomic_int_cas(ptr \(recv), i32 \(exp), i32 \(nw))")
            pushIntValue(r, depth: &depth)
        case ("java/util/concurrent/atomic/AtomicLong", "<init>", "(J)V"):
            let v = try popLongSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_atomic_long_init(ptr \(recv), i64 \(v))")
        case ("java/util/concurrent/atomic/AtomicLong", "addAndGet", "(J)J"):
            let add = try popLongSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%al")
            emit("  \(r) = call i64 @spacebound_atomic_long_add(ptr \(recv), i64 \(add))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
        case ("java/util/concurrent/atomic/AtomicLong", "get", "()J"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%alg")
            emit("  \(r) = call i64 @spacebound_atomic_long_get(ptr \(recv))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
        case ("java/util/concurrent/atomic/AtomicLong", "compareAndSet", "(JJ)Z"):
            let nw = try popLongSlot(depth: &depth)
            let exp = try popLongSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%alc")
            emit("  \(r) = call i32 @spacebound_atomic_long_cas(ptr \(recv), i64 \(exp), i64 \(nw))")
            pushIntValue(r, depth: &depth)
        case ("java/util/concurrent/atomic/AtomicReference", "<init>", "(Ljava/lang/Object;)V"):
            let v = try popRefSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_atomic_ref_init(ptr \(recv), ptr \(v))")
        case ("java/util/concurrent/atomic/AtomicReference", "get", "()Ljava/lang/Object;"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%arg")
            emit("  \(r) = call ptr @spacebound_atomic_ref_get(ptr \(recv))")
            pushPtr(r, depth: &depth)
        case ("java/util/concurrent/atomic/AtomicReference", "compareAndSet",
            "(Ljava/lang/Object;Ljava/lang/Object;)Z"):
            let nw = try popRefSlot(depth: &depth)
            let exp = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%arc")
            emit("  \(r) = call i32 @spacebound_atomic_ref_cas(ptr \(recv), ptr \(exp), ptr \(nw))")
            pushIntValue(r, depth: &depth)
        case ("java/net/ServerSocket", "<init>", "(I)V"):
            let port = try popIntSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_server_socket_init(ptr \(recv), i32 \(port))")
            emitPendingCheck(at: insn.offset)
        case ("java/net/ServerSocket", "setSoTimeout", "(I)V"):
            let t = try popIntSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_server_socket_timeout(ptr \(recv), i32 \(t))")
        case ("java/net/ServerSocket", "getLocalPort", "()I"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%sport")
            emit("  \(r) = call i32 @spacebound_server_socket_local_port(ptr \(recv))")
            pushIntValue(r, depth: &depth)
        case ("java/net/ServerSocket", "accept", "()Ljava/net/Socket;"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let s = fresh("%sock")
            emit("  \(s) = call ptr @spacebound_server_socket_accept(ptr \(recv))")
            pushPtr(s, depth: &depth)
            emitPendingCheck(at: insn.offset)
        case ("java/net/ServerSocket", "close", "()V"),
            ("java/net/Socket", "close", "()V"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_socket_close(ptr \(recv))")
        case ("java/net/Socket", "<init>", "()V"):
            _ = try popRefSlot(depth: &depth)
        case ("java/net/Socket", "<init>", "(Ljava/lang/String;I)V"):
            let port = try popIntSlot(depth: &depth)
            let host = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let recv = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_socket_init_host(ptr \(recv), ptr \(host), i32 \(port))")
            emitPendingCheck(at: insn.offset)
        case ("java/net/Socket", "isConnected", "()Z"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%conn")
            emit("  \(r) = call i32 @spacebound_socket_is_connected(ptr \(recv))")
            pushIntValue(r, depth: &depth)
        case ("java/net/Socket", "getPort", "()I"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let r = fresh("%rport")
            emit("  \(r) = call i32 @spacebound_socket_remote_port(ptr \(recv))")
            pushIntValue(r, depth: &depth)
        case ("java/net/Socket", "connect", "(Ljava/net/SocketAddress;I)V"):
            let to = try popIntSlot(depth: &depth)
            let addr = try popRefSlot(depth: &depth)
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            emit("  call void @spacebound_socket_connect(ptr \(recv), ptr \(addr), i32 \(to))")
            emitPendingCheck(at: insn.offset)
        case ("java/net/Socket", "getOutputStream", "()Ljava/io/OutputStream;"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let o = fresh("%outs")
            emit("  \(o) = call ptr @spacebound_socket_output_stream(ptr \(recv))")
            pushPtr(o, depth: &depth)
        case ("java/net/Socket", "getInputStream", "()Ljava/io/InputStream;"):
            let recv = try popReceiverNonNull(depth: &depth, offset: insn.offset)
            let i = fresh("%ins")
            emit("  \(i) = call ptr @spacebound_socket_input_stream(ptr \(recv))")
            pushPtr(i, depth: &depth)
        case ("java/net/InetSocketAddress", "<init>", "(Ljava/lang/String;I)V"):
            let port = try popIntSlot(depth: &depth)
            let host = try popRefSlot(depth: &depth)
            let recv = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_inet_socket_address_init(ptr \(recv), ptr \(host), i32 \(port))")
        default:
            throw fail("internal error: unhandled intrinsic")
        }
        if parsed.returns != nil {
            emitPendingCheck(at: insn.offset)
        }
    }

    func poolEntry(_ index: Int) throws -> ConstantPoolEntry {
        do {
            return try classFile.pool.entry(at: index, source: source)
        } catch let error as ClassFileError {
            throw fail(error.message, at: nil)
        }
    }

    /// Checked integer division/remainder with JVM semantics:
    /// zero divisor throws `ArithmeticException: / by zero`, and
    /// `MIN_VALUE / -1` wraps instead of trapping.
    mutating func emitDiv(op: Opcode, a: String, b: String, is64: Bool, depth: Int, offset: Int) throws {
        let bits = is64 ? "i64" : "i32"
        syncLine(at: offset)
        let isz = fresh("%isz")
        let dz = fresh("%DivZero")
        let dok = fresh("%DivOk")
        emit("  \(isz) = icmp eq \(bits) \(b), 0")
        emit("  br i1 \(isz), label \(dz), label \(dok)")
        emit("\(String(dz.dropFirst())):")
        emitThrowBuiltin(className: "java/lang/ArithmeticException", message: "/ by zero", offset: offset)
        emit("\(String(dok.dropFirst())):")
        let isneg = fresh("%isneg")
        emit("  \(isneg) = icmp eq \(bits) \(b), -1")
        // `sdiv`/`srem` of MIN_VALUE by -1 is undefined behavior in LLVM even
        // when a later select discards the result, so never divide by -1.
        let safe = fresh("%safe")
        emit("  \(safe) = select i1 \(isneg), \(bits) 1, \(bits) \(b)")
        let result = fresh("%r")
        if op == .idiv || op == .ldiv {
            let n = fresh("%n")
            let q = fresh("%q")
            emit("  \(n) = sub \(bits) 0, \(a)")
            emit("  \(q) = sdiv \(bits) \(a), \(safe)")
            emit("  \(result) = select i1 \(isneg), \(bits) \(n), \(bits) \(q)")
        } else {
            let q = fresh("%q")
            emit("  \(q) = srem \(bits) \(a), \(safe)")
            emit("  \(result) = select i1 \(isneg), \(bits) 0, \(bits) \(q)")
        }
        if is64 {
            emit("  store i64 \(result), ptr \(slot(depth))")
        } else {
            let e = fresh("%e")
            emit("  \(e) = sext i32 \(result) to i64")
            emit("  store i64 \(e), ptr \(slot(depth))")
        }
    }

    // MARK: - metafactory

    /// Pop captures, push one closure. The trampoline is a separate
    /// function appended after this method. It does not push a frame and
    /// does not call `emitPendingCheck`: a pending exception returns a
    /// zero value so the caller's check unwinds.
    mutating func emitLambda(site: LambdaSite, at offset: Int, depth: inout Int) throws {
        let className =
            "spacebound/lambda/\(classFile.thisClass)$\(method.name)$\(method.descriptor)$\(offset)"
        let captureCount = site.captureDescriptors.count
        var caps: [String] = []
        for _ in 0 ..< captureCount {
            guard depth > 0 else { throw fail("operand stack underflow", at: offset) }
            depth -= 1
            let raw = fresh("%cap")
            emit("  \(raw) = load i64, ptr \(slot(depth))")
            caps.append(raw)
        }
        caps.reverse()
        let meta = mangleClassMeta(className: className)
        let obj = fresh("%lam")
        if captureCount == 0 {
            emit("  \(obj) = load ptr, ptr @\(mangleLambdaSingleton(className: className))")
        } else {
            let size = 8 + 8 * captureCount
            emit("  \(obj) = call ptr @spacebound_alloc(i64 \(size))")
            emit("  store ptr @\(meta), ptr \(obj)")
            for (i, cap) in caps.enumerated() {
                let addr = fresh("%cs")
                emit("  \(addr) = getelementptr i8, ptr \(obj), i64 \(8 + 8 * i)")
                emit("  store i64 \(cap), ptr \(addr)")
            }
        }
        pushPtr(obj, depth: &depth)
        var trampolines: [String: String] = [:]
        var functions: [String] = []
        for site in [site] + site.bridges where trampolines[site.samDescriptor] == nil {
            let trampoline = mangleMethod(className: className, name: site.samName, descriptor: site.samDescriptor)
            trampolines[site.samDescriptor] = trampoline
            functions.append(try lambdaTrampoline(
                site: site, className: className, trampoline: trampoline, at: offset))
        }
        emittedLambdas.append(EmittedLambda(
            className: className, interfaceName: site.interfaceName, markers: site.markers,
            samName: site.samName, trampolines: trampolines,
            captureDescriptors: site.captureDescriptors, functionIR: functions.joined(separator: "\n"),
            serialForm: serialForm(of: site)))
    }

    enum LambdaTarget {
        case direct(definingClass: String, isStatic: Bool, guardClass: String?)
        case missingNative(owner: String, isStatic: Bool)
        case virtual(slot: Int)
        case constructor(meta: String, size: Int, guardClass: String?, initMangled: String?)
    }

    mutating func lambdaTrampoline(
        site: LambdaSite, className _: String, trampoline: String, at offset: Int
    ) throws -> String {
        let target = try resolveLambdaTarget(site, at: offset)
        let samParsed = try parseMethodDescriptor(site.samDescriptor)
        let implParsed = try parseMethodDescriptor(site.implDescriptor)
        var ir = LambdaIR()
        let retZero = lambdaZeroReturn(samParsed)
        ir.emit(
            "define internal \(llvmReturn(samParsed.returns)) @\(trampoline)(\(llvmParamList(samParsed.parameters, isStatic: false))) nounwind {"
        )
        ir.emit("entry:")
        let prepared = try prepareLambdaOperands(site, ir: &ir, retZero: retZero)
        try emitLambdaCall(
            site, target: target, prepared: prepared, samParsed: samParsed,
            implParsed: implParsed, retZero: retZero, ir: &ir)
        ir.emit("}")
        return ir.text()
    }

    func lambdaZeroReturn(_ parsed: ParsedMethodDescriptor) -> String {
        switch parsed.returns {
        case .none: return "ret void"
        case .int, .float: return "ret i32 0"
        case .long, .double: return "ret i64 0"
        default: return "ret ptr null"
        }
    }

    mutating func resolveLambdaTarget(_ site: LambdaSite, at offset: Int) throws -> LambdaTarget {
        // An exception's vtable holds the runtime's version of these.
        let overridable = context.hierarchy.isLoaded(site.implOwner)
            && ThrowableMethod(name: site.implName, descriptor: site.implDescriptor) != nil
        let hookOwner = site.implIsStatic || overridable ? site.implOwner : runtimeOwner(
            owner: site.implOwner, name: site.implName, descriptor: site.implDescriptor,
            isSpecial: site.implKind == 7, hierarchy: context.hierarchy)
        if isIntrinsic(
            owner: hookOwner, name: site.implName, descriptor: site.implDescriptor,
            isStatic: site.implIsStatic, isLoaded: hasJDKVersion(hookOwner))
        {
            throw fail(
                "lambda target \(site.implOwner).\(site.implName)\(site.implDescriptor) is a runtime hook",
                at: offset)
        }
        if site.isConstructor {
            return try resolveLambdaConstructor(site, at: offset)
        }
        let direct =
            site.implIsStatic || site.implKind == 7 || lambdaImplIsPrivate(site)
        if direct {
            let kind: InvokeKind = site.implIsStatic ? .static : .special
            if case .found(let cls, let method) = context.hierarchy.method(
                in: site.implOwner, name: site.implName, descriptor: site.implDescriptor, kind: kind),
                method.code == nil, method.accessFlags & 0x0100 != 0,
                !libImplements(className: cls, accessFlags: method.accessFlags, libs: context.libs),
                hasNoNativeLibrary(cls)
            {
                return .missingNative(owner: cls, isStatic: site.implIsStatic)
            }
            let (cls, _) = try requireLambdaBody(site, kind: kind, at: offset)
            let parsed = try parseMethodDescriptor(site.implDescriptor)
            let mangled = mangleMethod(
                className: cls, name: site.implName, descriptor: site.implDescriptor)
            declares.insert(llvmDeclare(
                mangled: mangled, returns: parsed.returns, params: parsed.parameters,
                isStatic: site.implIsStatic))
            let guardClass: String? =
                site.implIsStatic && staticCallInitializes(cls) ? initGuardClass(for: cls, context: context) : nil
            if let guardClass, guardClass != classFile.thisClass {
                declares.insert("declare void @\(mangleGuard(className: guardClass))()")
            }
            return .direct(definingClass: cls, isStatic: site.implIsStatic, guardClass: guardClass)
        }
        if site.implKind == 5 || site.implKind == 9 {
            var owner = site.implOwner
            if case .found(let definingClass, _) = context.hierarchy.method(
                in: owner, name: site.implName, descriptor: site.implDescriptor,
                kind: site.implKind == 9 ? .interface : .virtual)
            { owner = definingClass }
            if let slot = context.vtableIndex(
                ofMethodIn: owner, name: site.implName, descriptor: site.implDescriptor)
            {
                return .virtual(slot: slot)
            }
            if !context.hierarchy.isLoaded(site.implOwner) {
                throw fail("cannot compile call to unloaded class \(site.implOwner)", at: offset)
            }
            throw fail("no vtable slot for \(site.implName)\(site.implDescriptor)", at: offset)
        }
        throw fail("lambda method handle kind \(site.implKind) is not supported", at: offset)
    }

    func lambdaImplIsPrivate(_ site: LambdaSite) -> Bool {
        guard let file = context.hierarchy.classes[site.implOwner],
            let method = file.methods.first(where: {
                $0.name == site.implName && $0.descriptor == site.implDescriptor
            })
        else { return false }
        return method.accessFlags & 0x0002 != 0
    }

    mutating func requireLambdaBody(
        _ site: LambdaSite, kind: InvokeKind, at offset: Int
    ) throws -> (String, MethodInfo) {
        let resolved = context.hierarchy.method(
            in: site.implOwner, name: site.implName, descriptor: site.implDescriptor, kind: kind)
        switch resolved {
        case .found(let cls, let method):
            if method.code != nil || libImplements(
                className: cls, accessFlags: method.accessFlags, libs: context.libs)
            {
                return (cls, method)
            }
            throw fail(
                "cannot compile call to \(site.implOwner).\(site.implName)\(site.implDescriptor): no implementation",
                at: offset)
        case .external:
            if context.hierarchy.isLoaded(site.implOwner) {
                throw fail(
                    "no implementation: \(site.implOwner).\(site.implName)\(site.implDescriptor)",
                    at: offset)
            }
            throw fail("cannot compile call to unloaded class \(site.implOwner)", at: offset)
        }
    }

    mutating func resolveLambdaConstructor(_ site: LambdaSite, at offset: Int) throws -> LambdaTarget {
        if site.implOwner == "java/lang/Object", site.implDescriptor == "()V" {
            return .constructor(
                meta: "@spacebound_Object_class", size: 8, guardClass: nil, initMangled: nil)
        }
        guard let loaded = context.hierarchy.classes[site.implOwner] else {
            throw fail("cannot compile new \(dotted(site.implOwner)): no implementation", at: offset)
        }
        if loaded.accessFlags & 0x0200 != 0 || loaded.accessFlags & 0x0400 != 0 {
            throw fail(
                "cannot instantiate \(abstractKind(loaded.accessFlags)) \(dotted(site.implOwner))",
                at: offset)
        }
        _ = try requireLambdaBody(site, kind: .special, at: offset)
        let layout = try instanceLayout(
            of: site.implOwner, hierarchy: context.hierarchy, context: methodContext)
        let metaName = mangleClassMeta(className: site.implOwner)
        if site.implOwner != classFile.thisClass {
            fieldGlobals[metaName] = "@\(metaName) = external global %spacebound_class_t"
        }
        let initMangled = mangleMethod(
            className: site.implOwner, name: "<init>", descriptor: site.implDescriptor)
        let parsed = try parseMethodDescriptor(site.implDescriptor)
        declares.insert(llvmDeclare(
            mangled: initMangled, returns: nil, params: parsed.parameters, isStatic: false))
        let guardClass = initGuardClass(for: site.implOwner, context: context)
        if let guardClass, guardClass != classFile.thisClass {
            declares.insert("declare void @\(mangleGuard(className: guardClass))()")
        }
        return .constructor(
            meta: "@\(metaName)", size: layout.size, guardClass: guardClass, initMangled: initMangled)
    }

    struct PreparedLambda {
        var receiver: String?
        var args: [String] = []
    }

    mutating func prepareLambdaOperands(
        _ site: LambdaSite, ir: inout LambdaIR, retZero: String
    ) throws -> PreparedLambda {
        var prepared = PreparedLambda()
        for (index, operand) in site.operands.enumerated() {
            let (raw, rawType) = loadLambdaOperand(operand, ir: &ir)
            let adapt: LambdaAdapt
            switch operand {
            case .capture(_, let a, _), .argument(_, let a, _):
                adapt = a
            }
            let (value, type) = try adaptLambdaValue(
                raw, type: rawType, adapt: adapt, ir: &ir, retZero: retZero)
            if index == 0, site.implTakesReceiver {
                prepared.receiver = value
            } else {
                prepared.args.append("\(type) \(value)")
            }
        }
        return prepared
    }

    func loadLambdaOperand(_ operand: LambdaOperand, ir: inout LambdaIR) -> (String, String) {
        switch operand {
        case .capture(let index, _, let descriptor):
            let addr = ir.fresh("%caddr")
            let raw = ir.fresh("%craw")
            ir.emit("  \(addr) = getelementptr i8, ptr %this, i64 \(8 + 8 * index)")
            ir.emit("  \(raw) = load i64, ptr \(addr)")
            return unpackLambdaSlot(raw, descriptor: descriptor, ir: &ir)
        case .argument(let index, _, let descriptor):
            return ("%p\(index)", lambdaNativeType(descriptor))
        }
    }

    func unpackLambdaSlot(_ raw: String, descriptor: String, ir: inout LambdaIR) -> (String, String) {
        switch descriptor {
        case "J", "D":
            return (raw, "i64")
        case "B", "C", "S", "Z", "I", "F":
            let t = ir.fresh("%ct")
            ir.emit("  \(t) = trunc i64 \(raw) to i32")
            return (t, "i32")
        default:
            let p = ir.fresh("%cp")
            ir.emit("  \(p) = inttoptr i64 \(raw) to ptr")
            return (p, "ptr")
        }
    }

    mutating func adaptLambdaValue(
        _ value: String, type: String, adapt: LambdaAdapt, ir: inout LambdaIR, retZero: String
    ) throws -> (String, String) {
        switch adapt {
        case .same:
            return (value, type)
        case .checkcast(let name):
            let (label, length) = stringConstant(name, prefix: ".cast")
            ir.emit(
                "  call void @spacebound_check_cast(ptr \(value), ptr \(constPtr(label, length)))")
            lambdaPendingReturn(retZero, ir: &ir)
            return (value, "ptr")
        case .intToLong:
            let r = ir.fresh("%w")
            ir.emit("  \(r) = sext i32 \(value) to i64")
            return (r, "i64")
        case .intToFloat:
            let f = ir.fresh("%w")
            let b = ir.fresh("%wb")
            ir.emit("  \(f) = sitofp i32 \(value) to float")
            ir.emit("  \(b) = bitcast float \(f) to i32")
            return (b, "i32")
        case .intToDouble:
            let d = ir.fresh("%w")
            let b = ir.fresh("%wb")
            ir.emit("  \(d) = sitofp i32 \(value) to double")
            ir.emit("  \(b) = bitcast double \(d) to i64")
            return (b, "i64")
        case .longToFloat:
            let f = ir.fresh("%w")
            let b = ir.fresh("%wb")
            ir.emit("  \(f) = sitofp i64 \(value) to float")
            ir.emit("  \(b) = bitcast float \(f) to i32")
            return (b, "i32")
        case .longToDouble:
            let d = ir.fresh("%w")
            let b = ir.fresh("%wb")
            ir.emit("  \(d) = sitofp i64 \(value) to double")
            ir.emit("  \(b) = bitcast double \(d) to i64")
            return (b, "i64")
        case .floatToDouble:
            let f = ir.fresh("%w")
            let d = ir.fresh("%wd")
            let b = ir.fresh("%wb")
            ir.emit("  \(f) = bitcast i32 \(value) to float")
            ir.emit("  \(d) = fpext float \(f) to double")
            ir.emit("  \(b) = bitcast double \(d) to i64")
            return (b, "i64")
        case .box(let primitive):
            let r = ir.fresh("%bx")
            let box = boxFunctionPrefix(primitive)
            ir.emit("  \(r) = call ptr @spacebound_\(box)_valueof(\(type) \(value))")
            return (r, "ptr")
        case .unbox(let primitive, let widening):
            let isWide = primitive == "J" || primitive == "D"
            let r = ir.fresh("%ub")
            let unboxed = isWide ? "i64" : "i32"
            let function = "spacebound_unbox_\(unboxed)"
            let (label, length) = stringConstant(boxClassName(primitive), prefix: ".cast")
            declares.insert("declare \(unboxed) @\(function)(ptr, ptr)")
            ir.emit(
                "  \(r) = call \(unboxed) @\(function)(ptr \(value), ptr \(constPtr(label, length)))")
            lambdaPendingReturn(retZero, ir: &ir)
            return try adaptLambdaValue(
                r, type: unboxed, adapt: widening, ir: &ir, retZero: retZero)
        case .drop:
            throw fail("internal error: drop is not an operand adaptation", at: nil)
        }
    }

    private func boxClassName(_ primitive: String) -> String {
        switch primitive {
        case "Z": return "java/lang/Boolean"
        case "B": return "java/lang/Byte"
        case "C": return "java/lang/Character"
        case "S": return "java/lang/Short"
        case "J": return "java/lang/Long"
        case "F": return "java/lang/Float"
        case "D": return "java/lang/Double"
        default: return "java/lang/Integer"
        }
    }

    private func boxFunctionPrefix(_ primitive: String) -> String {
        boxClassName(primitive).dropFirst("java/lang/".count).lowercased()
    }

    func lambdaPendingReturn(_ retZero: String, ir: inout LambdaIR) {
        let flag = ir.fresh("%pend")
        let cmp = ir.fresh("%has")
        let bad = ir.fresh("%P")
        let ok = ir.fresh("%C")
        ir.emit("  \(flag) = load i32, ptr @spacebound_pending")
        ir.emit("  \(cmp) = icmp ne i32 \(flag), 0")
        ir.emit("  br i1 \(cmp), label \(bad), label \(ok)")
        ir.emit("\(String(bad.dropFirst())):")
        ir.emit("  \(retZero)")
        ir.emit("\(String(ok.dropFirst())):")
    }

    mutating func lambdaNullCheck(_ ptr: String, retZero: String, ir: inout LambdaIR) {
        let isNull = ir.fresh("%z")
        let trap = ir.fresh("%NPE")
        let cont = ir.fresh("%NC")
        ir.emit("  \(isNull) = icmp eq ptr \(ptr), null")
        ir.emit("  br i1 \(isNull), label \(trap), label \(cont)")
        ir.emit("\(String(trap.dropFirst())):")
        let (label, length) = stringConstant("java/lang/NullPointerException", prefix: ".exc")
        ir.emit(
            "  call void @spacebound_throw_builtin(ptr \(constPtr(label, length)), ptr null)")
        ir.emit("  \(retZero)")
        ir.emit("\(String(cont.dropFirst())):")
    }

    func lambdaGuard(_ cls: String, retZero: String, ir: inout LambdaIR) {
        ir.emit("  call void @\(mangleGuard(className: cls))()")
        lambdaPendingReturn(retZero, ir: &ir)
    }

    mutating func emitLambdaCall(
        _ site: LambdaSite, target: LambdaTarget, prepared: PreparedLambda,
        samParsed: ParsedMethodDescriptor, implParsed: ParsedMethodDescriptor,
        retZero: String, ir: inout LambdaIR
    ) throws {
        switch target {
        case .direct(let definingClass, let isStatic, let guardClass):
            if let guardClass {
                lambdaGuard(guardClass, retZero: retZero, ir: &ir)
            }
            var receiver: String?
            if !isStatic {
                guard let recv = prepared.receiver else {
                    throw fail("internal error: lambda instance target has no receiver", at: nil)
                }
                lambdaNullCheck(recv, retZero: retZero, ir: &ir)
                receiver = recv
            }
            let mangled = mangleMethod(
                className: definingClass, name: site.implName, descriptor: site.implDescriptor)
            let result = emitLambdaDirect(
                mangled: mangled, receiver: receiver, args: prepared.args,
                returns: implParsed.returns, ir: &ir)
            lambdaPendingReturn(retZero, ir: &ir)
            try finishLambdaReturn(
                site: site, value: result, ir: &ir, retZero: retZero, samParsed: samParsed)
        case .missingNative(let owner, let isStatic):
            if !isStatic, let recv = prepared.receiver {
                lambdaNullCheck(recv, retZero: retZero, ir: &ir)
            }
            let types = javaTypes(in: site.implDescriptor)
            let signature = "'\(types.last ?? "void") \(owner.replacingOccurrences(of: "/", with: "."))."
                + "\(site.implName)(" + types.dropLast().joined(separator: ", ") + ")'"
            let (label, length) = stringConstant(signature, prefix: ".native")
            declares.insert("declare void @spacebound_throw_missing_native(ptr)")
            ir.emit("  call void @spacebound_throw_missing_native(ptr \(constPtr(label, length)))")
            lambdaPendingReturn(retZero, ir: &ir)
            ir.emit("  unreachable")
        case .virtual(let slot):
            guard let recv = prepared.receiver else {
                throw fail("internal error: lambda virtual target has no receiver", at: nil)
            }
            lambdaNullCheck(recv, retZero: retZero, ir: &ir)
            let result = emitLambdaVirtual(
                site: site, slot: slot, receiver: recv, args: prepared.args, implParsed: implParsed, ir: &ir)
            lambdaPendingReturn(retZero, ir: &ir)
            try finishLambdaReturn(
                site: site, value: result, ir: &ir, retZero: retZero, samParsed: samParsed)
        case .constructor(let meta, let size, let guardClass, let initMangled):
            if let guardClass {
                lambdaGuard(guardClass, retZero: retZero, ir: &ir)
            }
            let obj = ir.fresh("%new")
            if extendsThread(site.implOwner, hierarchy: context.hierarchy) {
                declares.insert("declare ptr @spacebound_thread_new(ptr, i64)")
                ir.emit("  \(obj) = call ptr @spacebound_thread_new(ptr \(meta), i64 \(size))")
            } else {
                ir.emit("  \(obj) = call ptr @spacebound_alloc(i64 \(size))")
            }
            ir.emit("  store ptr \(meta), ptr \(obj)")
            if let initMangled {
                var callArgs = ["ptr \(obj)"]
                callArgs.append(contentsOf: prepared.args)
                ir.emit("  call void @\(initMangled)(\(callArgs.joined(separator: ", ")))")
                lambdaPendingReturn(retZero, ir: &ir)
            }
            try finishLambdaReturn(
                site: site, value: (obj, "ptr"), ir: &ir, retZero: retZero, samParsed: samParsed)
        }
    }

    func emitLambdaDirect(
        mangled: String, receiver: String?, args: [String], returns: JvmType?, ir: inout LambdaIR
    ) -> (String, String)? {
        var callArgs: [String] = []
        if let receiver {
            callArgs.append("ptr \(receiver)")
        }
        callArgs.append(contentsOf: args)
        let list = callArgs.joined(separator: ", ")
        if returns == nil {
            ir.emit("  call void @\(mangled)(\(list))")
            return nil
        }
        let result = ir.fresh("%r")
        ir.emit("  \(result) = call \(llvmReturn(returns)) @\(mangled)(\(list))")
        return (result, llvmReturn(returns))
    }

    mutating func emitLambdaVirtual(
        site: LambdaSite, slot: Int, receiver: String, args: [String], implParsed: ParsedMethodDescriptor,
        ir: inout LambdaIR
    ) -> (String, String)? {
        let (dispatch, fn) = dispatchTarget(
            receiver: receiver, slot: slot, owner: site.implOwner, name: site.implName,
            descriptor: site.implDescriptor, tag: ir.fresh("%vd"))
        dispatch.forEach { ir.emit($0) }
        let sig = "(\(llvmArgTypes(implParsed.parameters, isStatic: false)))"
        let typed = ir.fresh("%typed")
        ir.emit("  \(typed) = bitcast ptr \(fn) to \(llvmReturn(implParsed.returns)) \(sig)*")
        var callArgs = ["ptr \(receiver)"]
        callArgs.append(contentsOf: args)
        let list = callArgs.joined(separator: ", ")
        if implParsed.returns == nil {
            ir.emit("  call void \(typed)(\(list))")
            return nil
        }
        let result = ir.fresh("%r")
        ir.emit("  \(result) = call \(llvmReturn(implParsed.returns)) \(typed)(\(list))")
        return (result, llvmReturn(implParsed.returns))
    }

    mutating func finishLambdaReturn(
        site: LambdaSite, value: (String, String)?, ir: inout LambdaIR, retZero: String,
        samParsed _: ParsedMethodDescriptor
    ) throws {
        switch site.returnAdapt {
        case nil, .some(.drop):
            ir.emit("  ret void")
        case .some(let adapt):
            guard let value else {
                throw fail("internal error: lambda return is missing", at: nil)
            }
            let (out, outType) = try adaptLambdaValue(
                value.0, type: value.1, adapt: adapt, ir: &ir, retZero: retZero)
            ir.emit("  ret \(outType) \(out)")
        }
    }
}

// MARK: - Closed-image reflection tables

// MARK: - Unsafe, ThreadLocalRandom and java.lang.reflect.Array hooks

extension MethodEmitter {
    /// `count` instructions that end just before `offset`.
    func instructions(before offset: Int, count: Int) -> ArraySlice<Instruction>? {
        guard let index = code.instructions.firstIndex(where: { $0.offset == offset }),
            index >= count
        else { return nil }
        return code.instructions[(index - count) ..< index]
    }

    private func localLoaded(by insn: Instruction) -> Int? {
        switch insn.opcode {
        case .aload:
            if case .localSlot(let local) = insn.operand { return local }
            return nil
        case .aload0, .aload1, .aload2, .aload3: return packedSlot(insn.opcode)
        default: return nil
        }
    }

    private func localStored(by insn: Instruction) -> Int? {
        switch insn.opcode {
        case .astore:
            if case .localSlot(let local) = insn.operand { return local }
            return nil
        case .astore0, .astore1, .astore2, .astore3: return packedSlot(insn.opcode)
        default: return nil
        }
    }

    /// The constant an `ldc` or `ldc_w` pushes, or nil. A local variable of an
    /// initializer counts as the constant that it holds there.
    func loadedConstant(_ insn: Instruction) throws -> ConstantPoolEntry? {
        if methodContext.methodName == "<clinit>", let local = localLoaded(by: insn) {
            var stores = code.instructions.indices.filter { localStored(by: code.instructions[$0]) == local }
            // Of several, the last one before the load in its straight line of code.
            if stores.count > 1, let block = analysis.blocks.first(where: { $0.start <= insn.offset && insn.offset < $0.end }) {
                stores = stores.filter {
                    (block.start..<insn.offset).contains(code.instructions[$0].offset)
                }.suffix(1)
            }
            guard stores.count == 1, let store = stores.first, store > 0 else { return nil }
            let pushed = code.instructions[store - 1]
            return localLoaded(by: pushed) == nil ? try loadedConstant(pushed) : nil
        }
        guard insn.opcode == .ldc || insn.opcode == .ldcW,
            case .constantPool(let index) = insn.operand
        else { return nil }
        return try poolEntry(index)
    }

    /// `objectFieldOffset(C.class, "field")` as a compile-time constant.
    private func unsafeFieldOffset(at offset: Int) throws -> Int {
        try constantField(at: offset, pushed: 2, use: "Unsafe.objectFieldOffset").byteOffset
    }

    /// The array or class constant pushed just before `offset`.
    func constantClass(before offset: Int) throws -> String? {
        guard let pushed = instructions(before: offset, count: 1),
            case .class(let classIndex)? = try loadedConstant(pushed[pushed.startIndex])
        else { return nil }
        return try utf8(at: classIndex)
    }

    /// The instance field that a constant class and name select. They are the
    /// first of the `pushed` arguments of the call at `offset`.
    func constantField(at offset: Int, pushed count: Int, use: String) throws -> (descriptor: String, byteOffset: Int) {
        guard let pushed = instructions(before: offset, count: count),
            case .class(let classIndex)? = try loadedConstant(pushed[pushed.startIndex]),
            case .string(let nameIndex)? = try loadedConstant(pushed[pushed.startIndex + 1])
        else { throw fail("\(use) needs a constant class and field name", at: offset) }
        let owner = try utf8(at: classIndex)
        let fieldName = try utf8(at: nameIndex)
        // The runtime lays out Thread itself.
        guard owner != "java/lang/Thread",
            let field = context.hierarchy.classes[owner]?.fields.first(where: {
                $0.name == fieldName && $0.accessFlags & 0x0008 == 0
            }),
            let layout = try instanceLayout(
                of: owner, hierarchy: context.hierarchy, context: methodContext
            ).fields["\(fieldName):\(field.descriptor)"]
        else {
            throw fail("\(use): no field layout for \(dotted(owner)).\(fieldName)", at: offset)
        }
        return (field.descriptor, layout.byteOffset)
    }

    mutating func emitUnsafe(
        _ operation: UnsafeOperation, inSession: Bool, insn: Instruction, depth: inout Int
    ) throws {
        /// Pops offset, object, the session if there is one, and the unused
        /// receiver.
        func popAddress() throws -> String {
            let offset = try popLongSlot(depth: &depth)
            let object = try popRefSlot(depth: &depth)
            for _ in 0..<(inSession ? 2 : 1) { _ = try popSlot(depth: &depth) }
            // For memory outside the heap the object is null, and LLVM takes
            // an address made from null as proof that no code gets there.
            let base = fresh("%ub")
            let sum = fresh("%us")
            let address = fresh("%ua")
            emit("  \(base) = ptrtoint ptr \(object) to i64")
            emit("  \(sum) = add i64 \(base), \(offset)")
            emit("  \(address) = inttoptr i64 \(sum) to ptr")
            return address
        }
        switch operation {
        case .fieldOffset:
            if let offset = try? unsafeFieldOffset(at: insn.offset) {
                for _ in 0 ..< 3 { _ = try popSlot(depth: &depth) }
                pushMemoryValue("\(offset)", MemoryType("J"), depth: &depth)
                return
            }
            let name = try popRefSlot(depth: &depth)
            let owner = try popRefSlot(depth: &depth)
            _ = try popSlot(depth: &depth)
            declares.insert("declare i64 @spacebound_unsafe_named_field_offset(ptr, ptr)")
            let offset = fresh("%uo")
            emit("  \(offset) = call i64 @spacebound_unsafe_named_field_offset(ptr \(owner), ptr \(name))")
            pushMemoryValue(offset, MemoryType("J"), depth: &depth)
            emitPendingCheck(at: insn.offset)
        case .arrayBase:
            for _ in 0 ..< 2 { _ = try popSlot(depth: &depth) }
            pushIntValue("\(arrayHeaderSize)", depth: &depth)
        case .arrayScale:
            if let array = try constantClass(before: insn.offset), array.hasPrefix("[") {
                for _ in 0 ..< 2 { _ = try popSlot(depth: &depth) }
                pushIntValue("\(MemoryType(String(array.dropFirst())).bytes)", depth: &depth)
                return
            }
            let array = try popRefSlot(depth: &depth)
            _ = try popSlot(depth: &depth)
            declares.insert("declare i32 @spacebound_unsafe_array_scale(ptr)")
            let scale = fresh("%us")
            emit("  \(scale) = call i32 @spacebound_unsafe_array_scale(ptr \(array))")
            pushIntValue(scale, depth: &depth)
            emitPendingCheck(at: insn.offset)
        case .load(let type, let plain):
            let address = try popAddress()
            let value = fresh("%uv")
            type.loadLines(into: value, from: address, isVolatile: !plain).forEach { emit($0) }
            pushMemoryValue(value, type, depth: &depth)
        case .store(let type, let plain):
            let value = try popMemoryValue(type, depth: &depth)
            let address = try popAddress()
            type.storeLines(value, to: address, temporary: fresh("%un"), isVolatile: !plain).forEach { emit($0) }
            if type.stored == "ptr" { emitCard(at: address) }
        case .compareAndExchange(let type):
            let new = try popMemoryValue(type, depth: &depth)
            let expected = try popMemoryValue(type, depth: &depth)
            let address = try popAddress()
            let found = emitCompareAndSwap(type, at: address, expected: expected, new: new, answersFound: true)
            pushMemoryValue(found, type, depth: &depth)
        case .compareAndSet(let type):
            let new = try popMemoryValue(type, depth: &depth)
            let expected = try popMemoryValue(type, depth: &depth)
            let address = try popAddress()
            pushIntValue(
                emitCompareAndSwap(type, at: address, expected: expected, new: new, answersFound: false), depth: &depth)
        case .fence:
            _ = try popSlot(depth: &depth)
            emit("  fence seq_cst")
        case .park:
            // Relative times are nanoseconds with 0 for no limit; absolute
            // times are milliseconds since the epoch.
            let time = try popLongSlot(depth: &depth)
            let isAbsolute = try popIntSlot(depth: &depth)
            _ = try popSlot(depth: &depth)
            emit("  call void @spacebound_unsafe_park(i32 \(isAbsolute), i64 \(time))")
        case .update(let type, let op):
            let operand = try popMemoryValue(type, depth: &depth)
            let address = try popAddress()
            pushMemoryValue(emitUpdate(op, of: type, at: address, by: operand), type, depth: &depth)
        }
    }

    // MARK: Memory accesses of `Unsafe` and `VarHandle`

    mutating func popMemoryValue(_ type: MemoryType, depth: inout Int) throws -> String {
        switch type.computed {
        case "i32": return try popIntSlot(depth: &depth)
        case "i64": return try popLongSlot(depth: &depth)
        default: return try popRefSlot(depth: &depth)
        }
    }

    mutating func pushMemoryValue(_ value: String, _ type: MemoryType, depth: inout Int) {
        switch type.computed {
        case "i32": pushIntValue(value, depth: &depth)
        case "i64":
            emit("  store i64 \(value), ptr \(slot(depth))")
            depth += 1
        default: pushPtr(value, depth: &depth)
        }
    }

    /// A value that a method computed with, in the size it has in memory.
    private mutating func storedValue(_ value: String, _ type: MemoryType) -> String {
        guard type.bytes < 4 else { return value }
        let narrow = fresh("%mn")
        emit("  \(narrow) = trunc i32 \(value) to \(type.stored)")
        return narrow
    }

    private mutating func computedValue(_ value: String, _ type: MemoryType) -> String {
        guard type.bytes < 4 else { return value }
        let wide = fresh("%mw")
        emit(type.widened(value, as: wide))
        return wide
    }

    /// Notes for the collector that a reference was stored at `address`:
    /// young collections look for young objects only in the old ones that
    /// changed (`sb_gc_touch` in sb_gc.h). The test keeps threads from
    /// writing the same cache line all the time.
    mutating func emitCard(at address: String) {
        let bits = fresh("%gcb"), page = fresh("%gcb"), index = fresh("%gcb")
        let card = fresh("%gcc"), value = fresh("%gcv"), isClean = fresh("%gcz")
        let mark = fresh("gcmark"), done = fresh("gcdone")
        emit("  \(bits) = ptrtoint ptr \(address) to i64")
        emit("  \(page) = lshr i64 \(bits), \(gcCardShift)")
        emit("  \(index) = and i64 \(page), \(gcCardCount - 1)")
        emit("  \(card) = getelementptr i8, ptr @spacebound_gc_cards, i64 \(index)")
        emit("  \(value) = load atomic i8, ptr \(card) monotonic, align 1")
        emit("  \(isClean) = icmp eq i8 \(value), 0")
        emit("  br i1 \(isClean), label %\(mark), label %\(done)")
        emit("\(mark):")
        emit("  store atomic i8 1, ptr \(card) monotonic, align 1")
        emit("  br label %\(done)")
        emit("\(done):")
    }

    /// Answers the value in memory before the call, or whether it was the
    /// expected one.
    mutating func emitCompareAndSwap(
        _ type: MemoryType, at address: String, expected: String, new: String, answersFound: Bool
    ) -> String {
        let (old, value) = (storedValue(expected, type), storedValue(new, type))
        let pair = fresh("%cas")
        emit(
            "  \(pair) = cmpxchg ptr \(address), \(type.stored) \(old), \(type.stored) \(value) seq_cst seq_cst, align \(type.bytes)"
        )
        if type.stored == "ptr" { emitCard(at: address) }
        let part = fresh("%casp")
        emit("  \(part) = extractvalue { \(type.stored), i1 } \(pair), \(answersFound ? 0 : 1)")
        if answersFound { return computedValue(part, type) }
        let ok = fresh("%casb")
        emit("  \(ok) = zext i1 \(part) to i32")
        return ok
    }

    /// Changes memory with an LLVM `atomicrmw` operator. Answers the value
    /// before the change.
    mutating func emitUpdate(_ op: String, of type: MemoryType, at address: String, by operand: String) -> String {
        let value = storedValue(operand, type)
        let old = fresh("%rmw")
        emit("  \(old) = atomicrmw \(op) ptr \(address), \(type.stored) \(value) seq_cst, align \(type.bytes)")
        if type.stored == "ptr" { emitCard(at: address) }
        return computedValue(old, type)
    }

    mutating func emitLockSupport(name: String, descriptor: String, depth: inout Int, offset: Int) throws {
        guard let function = lockSupportFunction(name: name, descriptor: descriptor) else {
            throw fail("internal error: unhandled LockSupport.\(name)\(descriptor)", at: offset)
        }
        declares.formUnion([
            "declare void @spacebound_set_blocker(ptr)", "declare ptr @spacebound_get_blocker(ptr)",
            "declare i64 @spacebound_thread_id(ptr)",
        ])
        func setBlocker(_ blocker: String) -> String { "  call void @spacebound_set_blocker(ptr \(blocker))" }
        switch name {
        case "park":
            let blocker = descriptor == "()V" ? nil : try popRefSlot(depth: &depth)
            if let blocker { emit(setBlocker(blocker)) }
            emit("  call void @\(function)(i64 -1)")
            if blocker != nil { emit(setBlocker("null")) }
        case "unpark", "setCurrentBlocker":
            let argument = try popRefSlot(depth: &depth)
            emit("  call void @\(function)(ptr \(argument))")
        case "getBlocker":
            let thread = try popRefSlot(depth: &depth)
            let r = fresh("%blk")
            emit("  \(r) = call ptr @\(function)(ptr \(thread))")
            pushPtr(r, depth: &depth)
            emitPendingCheck(at: offset)
        case "getThreadId":
            let thread = try popRefSlot(depth: &depth)
            let r = fresh("%tid")
            emit("  \(r) = call i64 @\(function)(ptr \(thread))")
            emit("  store i64 \(r), ptr \(slot(depth))")
            depth += 1
        default:
            let time = try popLongSlot(depth: &depth)
            let blocker = descriptor == "(J)V" ? nil : try popRefSlot(depth: &depth)
            if let blocker { emit(setBlocker(blocker)) }
            emit("  call void @\(function)(i64 \(time))")
            if blocker != nil { emit(setBlocker("null")) }
        }
    }

    mutating func emitProbe(name: String, depth: inout Int) throws {
        switch name {
        case "localInit":
            emit("  call void @spacebound_thread_probe_init()")
        case "advanceProbe":
            let probe = try popIntSlot(depth: &depth)
            let r = fresh("%prb")
            emit("  \(r) = call i32 @spacebound_thread_probe_advance(i32 \(probe))")
            pushIntValue(r, depth: &depth)
        case "nextSecondarySeed":
            declares.insert("declare i32 @spacebound_thread_secondary_seed()")
            let r = fresh("%prb")
            emit("  \(r) = call i32 @spacebound_thread_secondary_seed()")
            pushIntValue(r, depth: &depth)
        case "eraseThreadLocals":
            let thread = try popRefSlot(depth: &depth)
            declares.insert("declare void @spacebound_thread_erase_locals(ptr)")
            emit("  call void @spacebound_thread_erase_locals(ptr \(thread))")
        default:
            let r = fresh("%prb")
            emit("  \(r) = call i32 @spacebound_thread_probe()")
            pushIntValue(r, depth: &depth)
        }
    }

    mutating func emitReflectArray(
        name: String, descriptor: String, depth: inout Int, offset: Int
    ) throws {
        switch name {
        case "getLength":
            let array = try popRefSlot(depth: &depth)
            let r = fresh("%ral")
            emit("  \(r) = call i32 @spacebound_reflect_array_length(ptr \(array))")
            pushIntValue(r, depth: &depth)
        case "get":
            let index = try popIntSlot(depth: &depth)
            let array = try popRefSlot(depth: &depth)
            let r = fresh("%rag")
            emit("  \(r) = call ptr @spacebound_reflect_array_get(ptr \(array), i32 \(index))")
            pushPtr(r, depth: &depth)
        case "set":
            let value = try popRefSlot(depth: &depth)
            let index = try popIntSlot(depth: &depth)
            let array = try popRefSlot(depth: &depth)
            emit("  call void @spacebound_reflect_array_set(ptr \(array), i32 \(index), ptr \(value))")
        case "newInstance" where descriptor == "(Ljava/lang/Class;[I)Ljava/lang/Object;":
            let dims = try popRefSlot(depth: &depth)
            let component = try popRefSlot(depth: &depth)
            let r = fresh("%ran")
            emit("  \(r) = call ptr @spacebound_reflect_array_new_dims(ptr \(component), ptr \(dims))")
            pushPtr(r, depth: &depth)
        case "newInstance":
            let length = try popIntSlot(depth: &depth)
            let component = try popRefSlot(depth: &depth)
            let r = fresh("%ran")
            emit("  \(r) = call ptr @spacebound_reflect_array_new(ptr \(component), i32 \(length))")
            pushPtr(r, depth: &depth)
        default:
            throw fail("java.lang.reflect.Array.\(name)\(descriptor) is not supported", at: offset)
        }
        emitPendingCheck(at: offset)
    }
}


/// Closed-image reflection invoke signature ids (`spacebound_reflect.c`).
private enum ReflectSigId: Int {
    case unsupported = -1
    case staticVoid = 1
    case staticStringString = 2
    case instanceIIInt = 3
    case instanceVoid = 4
    case staticInt = 5
    case staticIntInt = 6
    case instanceInt = 7
    case instanceStringString = 8
    case instanceObjectObject = 9
    case initVoid = 10
    case staticStringInt = 11
    case instanceStringVoid = 12

    var raw: Int32 { Int32(rawValue) }
}

private func reflectSigId(method: MethodInfo) -> ReflectSigId {
    let string = "Ljava/lang/String;"
    guard let split = splitRawDescriptor(method.descriptor) else { return .unsupported }
    // The runtime looks at the descriptor to box a type that the JVM computes
    // with as an `int`.
    let returns = ["Z", "B", "C", "S"].contains(split.ret) ? "I" : split.ret
    let descriptor = "(\(split.params.joined()))\(returns)"
    if method.accessFlags & 0x0008 != 0 {
        return switch descriptor {
        case "(\(string))\(string)": .staticStringString
        case "()V": .staticVoid
        case "()I": .staticInt
        case "(I)I": .staticIntInt
        case "(\(string))I": .staticStringInt
        default: .unsupported
        }
    }
    if method.name == "<init>" { return descriptor == "()V" ? .initVoid : .unsupported }
    return switch descriptor {
    case "(II)I": .instanceIIInt
    case "()V": .instanceVoid
    case "()I": .instanceInt
    case "(\(string))\(string)": .instanceStringString
    case "(Ljava/lang/Object;)Ljava/lang/Object;": .instanceObjectObject
    case "(\(string))V": .instanceStringVoid
    default: .unsupported
    }
}

/// Exception class names (binary) from a method's Exceptions attribute.
/// The exceptions that a method declares.
public func reflectExceptionNames(method: MethodInfo, classFile: ClassFile) -> [String] {
    guard let attr = method.attributes.first(where: { $0.name == "Exceptions" }) else { return [] }
    let bytes = [UInt8](attr.data)
    guard bytes.count >= 2 else { return [] }
    let count = Int(bytes[0]) << 8 | Int(bytes[1])
    var out: [String] = []
    var off = 2
    for _ in 0..<count {
        guard off + 2 <= bytes.count else { break }
        let idx = Int(bytes[off]) << 8 | Int(bytes[off + 1])
        off += 2
        if let name = try? classFile.pool.className(at: idx, source: classFile.thisClass) {
            out.append(name)
        }
    }
    return out
}

/// Raw parameter + return descriptors, e.g. `(ILjava/lang/String;)V`
/// splits to `(["I", "Ljava/lang/String;"], "V")`.
func splitRawDescriptor(_ desc: String) -> (params: [String], ret: String)? {
    guard desc.first == "(" else { return nil }
    var params: [String] = []
    var rest = desc.dropFirst()
    while let c = rest.first, c != ")" {
        if c == "L" {
            guard let semi = rest.firstIndex(of: ";") else { return nil }
            params.append(String(rest[...semi]))
            rest = rest[rest.index(after: semi)...]
        } else if c == "[" {
            var j = rest.startIndex
            while rest[j] == "[" { j = rest.index(after: j) }
            if rest[j] == "L" {
                guard let semi = rest[j...].firstIndex(of: ";") else { return nil }
                params.append(String(rest[...semi]))
                rest = rest[rest.index(after: semi)...]
            } else if "ZBCSIFJD".contains(rest[j]) {
                params.append(String(rest[...j]))
                rest = rest[rest.index(after: j)...]
            } else {
                return nil
            }
        } else if "ZBCSIFJDV".contains(c) {
            params.append(String(c))
            rest = rest.dropFirst()
        } else {
            return nil
        }
    }
    guard rest.first == ")" else { return nil }
    let ret = String(rest.dropFirst())
    guard !ret.isEmpty else { return nil }
    return (params, ret)
}

/// Builtin `spacebound_class_t` globals for policy-3a literals and `anewarray`.
func builtinClassMetaGlobal(_ name: String, in hierarchy: ClassHierarchy) -> String? {
    switch name {
    case "java/lang/Object":
        return "@spacebound_Object_class"
    case "java/lang/String":
        return "@spacebound_String_class"
    case "java/lang/StringBuilder":
        return "@spacebound_StringBuilder_class"
    case "java/lang/StringBuffer":
        return "@spacebound_StringBuffer_class"
    case "java/lang/Thread":
        return "@spacebound_Thread_class"
    case "java/lang/StackWalker" where !hierarchy.isLoaded(name):
        return "@spacebound_StackWalker_class"
    case "java/util/Optional":
        return "@spacebound_Optional_class"
    case "java/lang/Class":
        return "@spacebound_Class_class"
    case "java/lang/Void":
        return "@spacebound_Void_class"
    case "java/lang/reflect/Method":
        return "@spacebound_Method_class"
    case "java/lang/reflect/Field":
        return "@spacebound_Field_class"
    case "java/lang/reflect/Constructor":
        return "@spacebound_Constructor_class"
    case "java/util/concurrent/atomic/AtomicBoolean":
        return "@spacebound_AtomicBoolean_class"
    case let name where name.hasPrefix("java/lang/reflect/")
        && reflectionClasses.contains(String(name.dropFirst("java/lang/reflect/".count))):
        return "@spacebound_\(name.dropFirst("java/lang/reflect/".count))_class"
    case "java/lang/annotation/Annotation":
        return "@spacebound_Annotation_class"
    case "java/lang/reflect/GenericDeclaration":
        return "@spacebound_GenericDeclaration_class"
    case "java/lang/reflect/Type":
        return "@spacebound_Type_class"
    case "java/lang/CharSequence":
        return "@spacebound_CharSequence_class"
    case "java/lang/Comparable":
        return "@spacebound_Comparable_class"
    case "java/util/List":
        return "@spacebound_List_class"
    case "java/util/Set":
        return "@spacebound_Set_class"
    case "java/util/Map":
        return "@spacebound_Map_class"
    case "java/util/logging/Level":
        return "@spacebound_LoggingLevel_class"
    case "java/util/Locale" where !hierarchy.isLoaded(name):
        return "@spacebound_Locale_class"
    case "java/util/regex/Pattern":
        return "@spacebound_Pattern_class"
    case "java/lang/Integer":
        return "@spacebound_Integer_class"
    case "java/lang/Long":
        return "@spacebound_Long_class"
    case "java/lang/Byte":
        return "@spacebound_Byte_class"
    case "java/lang/Short":
        return "@spacebound_Short_class"
    case "java/lang/Character":
        return "@spacebound_Character_class"
    case "java/lang/Float":
        return "@spacebound_Float_class"
    case "java/lang/Double":
        return "@spacebound_Double_class"
    case "java/lang/Boolean":
        return "@spacebound_Boolean_class"
    case "java/lang/Number":
        return "@spacebound_Number_class"
    case "java/lang/Throwable":
        return "@spacebound_Throwable_class"
    case "java/lang/Exception":
        return "@spacebound_Exception_class"
    case "java/lang/RuntimeException":
        return "@spacebound_RuntimeException_class"
    case "java/lang/Error":
        return "@spacebound_Error_class"
    default:
        return nil
    }
}

/// LLVM value type for one raw descriptor slot.
func reflectSlotLLVMType(_ slot: String) -> String? {
    switch slot.first {
    case "Z", "B", "C", "S", "I", "F": return "i32"
    case "J", "D": return "i64"
    case "L", "[": return "ptr"
    case "V": return "void"
    default: return nil
    }
}

/// Generic signature string from a Signature attribute, if present.
private func reflectSignatureString(attributes: [AttributeInfo], classFile: ClassFile) -> String? {
    guard let attr = attributes.first(where: { $0.name == "Signature" }) else { return nil }
    let bytes = [UInt8](attr.data)
    guard bytes.count == 2 else { return nil }
    let idx = Int(bytes[0]) << 8 | Int(bytes[1])
    return try? classFile.pool.utf8(at: idx, source: classFile.thisClass)
}

private struct ReflectRow {
    let method: MethodInfo
    let isCtor: Bool
    let mangled: String
    let sig: ReflectSigId
    let fnLinked: Bool
}

extension ModuleGen {
    struct ReflectPrep {
        let info: (
            methodCount: Int, ctorCount: Int, fieldCount: Int, annoCount: Int,
            methodsArray: String?, ctorsArray: String?, fieldsArray: String?, annosArray: String?
        )
        let tableLines: [String]
    }

    /// Whether this class keeps its member and annotation reflection tables.
    /// In `app` mode a class outside the reflected set still registers its
    /// modifiers and nesting, but its tables are empty. Annotation types stay,
    /// because visibility asks for their own `@Retention` row. A `MemberClass`
    /// is there for its tables.
    private var keepsReflectionTables: Bool {
        guard context.reflectionTablesForReflectedOnly else { return true }
        return context.isReflected(classFile.thisClass)
            || context.expressionClasses.contains(classFile.thisClass)
            || context.serialClasses.contains(classFile.thisClass)
            || MemberClass.contains(classFile.thisClass)
            || classFile.accessFlags & 0x2000 != 0
    }

    /// Queues reflection name/descriptor strings, then returns LLVM table lines
    /// (emit those after the string-constant pass).
    mutating func prepareReflectionRegistry(emittedBodies: Set<String>, statics: Set<String>) -> ReflectPrep {
        if !keepsReflectionTables {
            return ReflectPrep(
                info: (0, 0, 0, 0, nil, nil, nil, nil), tableLines: [])
        }
        let stem = mangleComponent(classFile.thisClass)
        var rows: [ReflectRow] = []
        for method in classFile.reflectedMethods {
            let mangled = mangleMethod(
                className: classFile.thisClass, name: method.name, descriptor: method.descriptor)
            let sig = reflectSigId(method: method)
            let fnLinked = emittedBodies.contains(mangled)
            rows.append(
                ReflectRow(
                    method: method, isCtor: method.name == "<init>", mangled: mangled, sig: sig,
                    fnLinked: fnLinked))
        }
        let methods = rows.filter { !$0.isCtor }
        let ctors = rows.filter(\.isCtor)
        var tableLines: [String] = []
        tableLines.append(contentsOf: reflectMemberArrayLines(stem: stem, tag: "m", rows: methods))
        tableLines.append(contentsOf: reflectMemberArrayLines(stem: stem, tag: "c", rows: ctors))
        if let line = reflectFieldArrayLine(stem: stem, statics: statics) {
            tableLines.append(line)
        }
        let annoRows = reflectAnnotationRows()
        tableLines.append(contentsOf: reflectAnnotationArrayLines(stem: stem, rows: annoRows))
        let info = (
            methods.count, ctors.count, classFile.reflectedFields.count, annoRows.count,
            methods.isEmpty ? nil : "sb_refl_m_\(stem)",
            ctors.isEmpty ? nil : "sb_refl_c_\(stem)",
            classFile.reflectedFields.isEmpty ? nil : "sb_refl_f_\(stem)",
            annoRows.isEmpty ? nil : "sb_refl_a_\(stem)")
        return ReflectPrep(info: info, tableLines: tableLines)
    }

    private mutating func reflectMemberArrayLines(stem: String, tag: String, rows: [ReflectRow]) -> [String] {
        guard !rows.isEmpty else { return [] }
        let arrayName = "sb_refl_\(tag)_\(stem)"
        var preamble: [String] = []
        var entries: [String] = []
        for (i, row) in rows.enumerated() {
            let (nameLabel, nameLen) = stringConstant(row.method.name, prefix: ".rf\(tag)n\(i)")
            let (descLabel, descLen) = stringConstant(row.method.descriptor, prefix: ".rf\(tag)d\(i)")
            _ = nameLen
            _ = descLen
            let isStatic: Int = row.method.accessFlags & 0x0008 != 0 ? 1 : 0
            let fnRef = row.fnLinked ? "ptr @\(row.mangled)" : "ptr null"
            let modifiers = Int(row.method.accessFlags)
            let excNames = reflectExceptionNames(method: row.method, classFile: classFile)
            var excRef = "ptr null"
            if !excNames.isEmpty {
                var excPtrs: [String] = []
                for (j, exc) in excNames.enumerated() {
                    let (el, elen) = stringConstant(exc, prefix: ".rf\(tag)e\(i)_\(j)")
                    excPtrs.append("ptr \(constPtr(el, elen))")
                }
                let excArr = "sb_rfl_e_\(stem)_\(tag)\(i)"
                preamble.append(
                    "@\(excArr) = private constant [\(excPtrs.count) x ptr] [\(excPtrs.joined(separator: ", "))]"
                )
                excRef = "ptr @\(excArr)"
            }
            let sigRef: String
            if let sig = reflectSignatureString(attributes: row.method.attributes, classFile: classFile) {
                let (sl, slen) = stringConstant(sig, prefix: ".rf\(tag)s\(i)")
                sigRef = "ptr \(constPtr(sl, slen))"
            } else {
                sigRef = "ptr null"
            }
            if row.fnLinked, row.method.name != "<init>" {
                let isStaticMethod = row.method.accessFlags & 0x0008 != 0
                let parsed = try? parseMethodDescriptor(row.method.descriptor)
                declares.insert(
                    llvmDeclare(
                        mangled: row.mangled, returns: parsed?.returns, params: parsed?.parameters ?? [],
                        isStatic: isStaticMethod))
            }
            if row.fnLinked, row.method.name == "<init>", let parsed = try? parseMethodDescriptor(row.method.descriptor) {
                declares.insert(
                    llvmDeclare(
                        mangled: row.mangled, returns: parsed.returns, params: parsed.parameters,
                        isStatic: false))
            }
            let sigLit = row.sig == .unsupported ? "255" : "\(row.sig.raw)"
            let nameRef = "ptr \(constPtr(nameLabel, nameLen))"
            let descRef = "ptr \(constPtr(descLabel, descLen))"
            entries.append(
                "%sb_reflect_method_t { \(nameRef), \(descRef), i8 \(isStatic), i8 \(sigLit), \(fnRef), i32 \(modifiers), \(excRef), i32 \(excNames.count), \(sigRef) }"
            )
        }
        return preamble + [
            "@\(arrayName) = private constant [\(entries.count) x %sb_reflect_method_t] [\(entries.joined(separator: ", "))]",
        ]
    }

    /// Whether this module needs generated invocation helpers: a
    /// reflected class with callable methods or ctors.
    var isRecordClassFile: Bool {
        classFile.superClass == "java/lang/Record"
    }

    var reflectInvokeNeeded: Bool {
        guard keepsReflectionTables else { return false }
        guard context.isReflected(classFile.thisClass) || context.expressionClasses.contains(classFile.thisClass)
            || isRecordClassFile, !MemberClass.contains(classFile.thisClass)
        else { return false }
        return classFile.methods.contains(where: { $0.name != "<clinit>" })
    }

    /// Whether reflection can call a method of this class. For a class that
    /// only expressions reach, those are the ones they name.
    func isInvoked(_ method: MethodInfo) -> Bool {
        context.isReflected(classFile.thisClass) || context.expressionMethods.contains(method.name)
    }

    /// Symbol names of the generated invoke/construct helpers, when needed.
    var reflectInvokeSymbols: (invoke: String?, construct: String?) {
        let stem = mangleComponent(classFile.thisClass)
        let rows = classFile.reflectedMethods
        let invoke = rows.contains(where: { $0.name != "<init>" }) ? "sb_\(stem)___invoke" : nil
        let construct = (context.isReflected(classFile.thisClass) || isRecordClassFile)
            && rows.contains(where: { $0.name == "<init>" })
            ? "sb_\(stem)___construct" : nil
        return (invoke, construct)
    }

    /// Nest host binary name from the NestHost attribute, if present.
    /// Members without one host their own nest.
    private func reflectNestHostName() -> String? {
        for attribute in classFile.attributes where attribute.name == "NestHost" {
            let bytes = [UInt8](attribute.data)
            guard bytes.count == 2 else { continue }
            let idx = (Int(bytes[0]) << 8) | Int(bytes[1])
            guard let entry = try? classFile.pool.entry(at: idx, source: source),
                case .class(let nameIndex) = entry,
                let host = try? classFile.pool.utf8(at: nameIndex, source: source)
            else { continue }
            return host
        }
        return nil
    }

    /// Source file name for reflect frames, if recorded.
    private func reflectSourceFile() -> String? {
        for attribute in classFile.attributes where attribute.name == "SourceFile" {
            let bytes = [UInt8](attribute.data)
            if bytes.count == 2,
                let name = try? classFile.pool.utf8(
                    at: (Int(bytes[0]) << 8) | Int(bytes[1]), source: source)
            {
                return name
            }
        }
        return nil
    }

    /// Unboxing call lowering a boxed value to a field of descriptor
    /// kind: `(resultType, call)`. References go through check_ref.
    private func reflectUnboxCall(kind: Character, value: String, descPtr: String) -> (String, String)? {
        switch kind {
        case "Z": return ("i32", "call i32 @spacebound_reflect_to_boolean(ptr \(value))")
        case "B": return ("i32", "call i32 @spacebound_reflect_to_byte(ptr \(value))")
        case "C": return ("i32", "call i32 @spacebound_reflect_to_char(ptr \(value))")
        case "S": return ("i32", "call i32 @spacebound_reflect_to_short(ptr \(value))")
        case "I": return ("i32", "call i32 @spacebound_reflect_to_int(ptr \(value))")
        case "J": return ("i64", "call i64 @spacebound_reflect_to_long(ptr \(value))")
        case "F": return ("i32", "call i32 @spacebound_reflect_to_float_bits(ptr \(value))")
        case "D": return ("i64", "call i64 @spacebound_reflect_to_double_bits(ptr \(value))")
        default: return ("ptr", "call ptr @spacebound_reflect_check_ref(ptr \(value), ptr \(descPtr))")
        }
    }

    /// Static fields that no method of this class uses. Another class may.
    /// The compiler copies constants into their users, so they stay out.
    private func defineRemainingStatics(fieldGlobals: inout [String: String]) {
        for field in classFile.fields
        where field.accessFlags & 0x0008 != 0 && !field.attributes.contains(where: { $0.name == "ConstantValue" }) {
            let global = mangleField(
                className: classFile.thisClass, name: field.name, descriptor: field.descriptor)
            guard fieldGlobals[global] == nil else { continue }
            let stored = MemoryType(field.descriptor).stored
            fieldGlobals[global] = "@\(global) = global \(stored) \(stored == "ptr" ? "null" : "0")"
        }
    }

    /// Define line for one of this class's static field globals, for
    /// accessors to reference when no compiled method does. Mirrors the
    /// ordinary static-access path, including String constant inits.
    private func reflectStaticGlobalLine(
        field: FieldInfo, llvmType: String
    ) throws -> (global: String, line: String, strInit: (String, [UInt8])?) {
        func fail(_ message: String) -> UnsupportedDiagnostic {
            UnsupportedDiagnostic(
                context: MethodContext(
                    className: classFile.thisClass, methodName: "__rset", descriptor: "(I)V"),
                offset: nil, message: message)
        }
        let global = mangleField(
            className: classFile.thisClass, name: field.name, descriptor: field.descriptor)
        var initializer = "0"
        if let constant = reflectConstantValue(field: field) {
            initializer = constant
        }
        if llvmType == "ptr" {
            initializer = "null"
        }
        var strInit: (String, [UInt8])? = nil
        if llvmType == "ptr",
            let string = reflectConstantStringBytes(field: field)
        {
            guard field.descriptor == "Ljava/lang/String;" else {
                throw fail("constant initializers are not supported for \(field.descriptor)")
            }
            strInit = (global, string)
        }
        return (global, "@\(global) = global \(llvmType) \(initializer)", strInit)
    }

    /// `ConstantValue` payload for a static field, if present.
    private func reflectConstantValue(field: FieldInfo) -> String? {
        for attribute in field.attributes where attribute.name == "ConstantValue" {
            let bytes = [UInt8](attribute.data)
            guard bytes.count == 2 else { continue }
            let index = (Int(bytes[0]) << 8) | Int(bytes[1])
            guard let entry = try? classFile.pool.entry(at: index, source: source) else { continue }
            switch entry {
            case .integer(let v): if "IZBCS".contains(field.descriptor) { return "\(v)" }
            case .long(let v): if field.descriptor == "J" { return "\(v)" }
            case .float(let v): if field.descriptor == "F" { return "\(Int32(bitPattern: v.bitPattern))" }
            case .double(let v): if field.descriptor == "D" { return "\(Int64(bitPattern: v.bitPattern))" }
            default: continue
            }
        }
        return nil
    }

    /// `ConstantValue` string bytes for a static String field, if present.
    private func reflectConstantStringBytes(field: FieldInfo) -> [UInt8]? {
        for attribute in field.attributes where attribute.name == "ConstantValue" {
            let bytes = [UInt8](attribute.data)
            guard bytes.count == 2 else { continue }
            let index = (Int(bytes[0]) << 8) | Int(bytes[1])
            guard let entry = try? classFile.pool.entry(at: index, source: source) else { continue }
            if case .string(let stringIndex) = entry,
                let value = try? classFile.pool.utf8Bytes(at: stringIndex, source: source)
            {
                return value
            }
        }
        return nil
    }

    /// Reflection reads a static field at its address, also a constant, which
    /// the compiler copies into its users. A text needs an object when the
    /// program starts, so the JDK's stay out unless its class is reflected.
    private mutating func defineReflectedStatics(
        fieldGlobals: inout [String: String], stringStaticInits: inout [(global: String, value: [UInt8])]
    ) {
        let keepsTexts = context.isReflected(classFile.thisClass) || !isJDKClass
        for field in classFile.reflectedFields
        where field.accessFlags & 0x0008 != 0 && (keepsTexts || field.descriptor != "Ljava/lang/String;") {
            // A list has no values but those in the class file.
            if MemberClass.contains(classFile.thisClass), !field.attributes.contains(where: { $0.name == "ConstantValue" }) {
                continue
            }
            let global = mangleField(
                className: classFile.thisClass, name: field.name, descriptor: field.descriptor)
            guard fieldGlobals[global] == nil,
                let defined = try? reflectStaticGlobalLine(field: field, llvmType: MemoryType(field.descriptor).stored)
            else { continue }
            fieldGlobals[global] = defined.line
            if let text = defined.strInit { stringStaticInits.append((global: text.0, value: text.1)) }
        }
    }

    /// Emits the `__invoke` body: a per-method switch over the bundle
    /// index that unboxes actuals with JVM widening, packs varargs, and
    /// calls through the receiver vtable slot (virtual dispatch, so
    /// overrides and abstract declarations resolve) or directly for
    /// static and private methods. Callee throws are wrapped in
    /// InvocationTargetException; argument errors throw unwrapped. Rows
    /// without a callable path fall into the trap arm.
    mutating func emitReflectInvoke(emittedBodies: Set<String>) -> [String] {
        guard reflectInvokeNeeded, let sym = reflectInvokeSymbols.invoke else { return [] }
        if let table = proxyCallTable(of: classFile, context: context) { declares.formUnion(table.definitions) }
        let dotted = classFile.thisClass.replacingOccurrences(of: "/", with: ".")
        let file = reflectSourceFile() ?? ""
        let (cl, clen) = stringConstant(dotted, prefix: ".rvincls")
        let (fl, flen) = stringConstant(file, prefix: ".rvinfile")
        let (mName, mNameLen) = stringConstant("__invoke", prefix: ".rvinmtd")
        let frame =
            "call void @spacebound_push_frame(ptr \(constPtr(cl, clen)), ptr \(constPtr(mName, mNameLen)), ptr \(constPtr(fl, flen)))"
        let (npeLabel, npeLen) = stringConstant(
            "java/lang/NullPointerException", prefix: ".rvinexc")
        let npePtr = constPtr(npeLabel, npeLen)
        let (iaeLabel, iaeLen) = stringConstant(
            "java/lang/IllegalArgumentException", prefix: ".rvinexc")
        let iaePtr = constPtr(iaeLabel, iaeLen)
        let (ieLabel, ieLen) = stringConstant("java/lang/InternalError", prefix: ".rvinexc")
        let (ieMsg, ieMsgLen) = stringConstant(
            "reflect dispatch not available", prefix: ".rvinmsg")
        let (selfLabel, selfLen) = stringConstant("L\(classFile.thisClass);", prefix: ".rvinself")
        let selfPtr = constPtr(selfLabel, selfLen)
        var guardName: String? = nil
        if let g = initGuardClass(for: classFile.thisClass, context: context) {
            if !context.clinits.contains(classFile.thisClass) || g != classFile.thisClass {
                declares.insert("declare void @\(mangleGuard(className: g))()")
            }
            guardName = mangleGuard(className: g)
        }
        var cases: [String] = []
        var blocks: [String] = []
        let mrows = classFile.reflectedMethods.filter { $0.name != "<init>" }
        for (i, method) in mrows.enumerated() where isInvoked(method) {
            cases.append("i32 \(i), label %M\(i)")
            blocks.append(contentsOf: reflectInvokeCase(
                tag: "M\(i)", method: method, emittedBodies: emittedBodies,
                frame: frame, npePtr: npePtr, iaePtr: iaePtr, selfPtr: selfPtr,
                guardName: guardName, wantReceiver: true))
        }
        var out: [String] = []
        out.append("define internal ptr @\(sym)(i32 %id, ptr %obj, ptr %args) nounwind {")
        out.append("entry:")
        out.append("  \(frame)")
        if context.callsExactly {
            out.append("  %isExact = icmp uge i32 %id, \(exactCall)")
            out.append("  %method = and i32 %id, \(exactCall - 1)")
        }
        out.append("  switch i32 \(context.callsExactly ? "%method" : "%id"), label %Bad [")
        for c in cases { out.append("    \(c)") }
        out.append("  ]")
        out.append(contentsOf: blocks)
        out.append("Bad:")
        out.append(
            "  call void @spacebound_throw_builtin(ptr \(constPtr(ieLabel, ieLen)), ptr \(constPtr(ieMsg, ieMsgLen)))"
        )
        out.append("  call void @spacebound_pop_frame()")
        out.append("  ret ptr null")
        out.append("}")
        return out
    }

    /// One `__invoke` case body (without the switch entry): receiver
    /// checks, arity check, per-argument unboxing, then a slot or direct
    /// call. `tag` prefixes every label of the case.
    private mutating func reflectInvokeCase(
        tag: String, method: MethodInfo, emittedBodies: Set<String>, frame _: String,
        npePtr: String, iaePtr: String, selfPtr: String, guardName: String?,
        wantReceiver: Bool, isCtor: Bool = false, ctorTrap: String? = nil,
        allocSize: Int? = nil, metaGlobal: String? = nil
    ) -> [String] {
        var b: [String] = ["\(tag):"]
        if isCtor, let trap = ctorTrap {
            // Abstract, interface, or enum classes reject every constructor.
            b.append("  br label %\(trap)")
            return b
        }
        guard let split = splitRawDescriptor(method.descriptor),
            let parsed = try? parseMethodDescriptor(method.descriptor)
        else {
            b.append("  br label %Bad")
            return b
        }
        let isStatic = method.accessFlags & 0x0008 != 0
        let isPrivate = method.accessFlags & 0x0002 != 0
        let mangled = mangleMethod(
            className: classFile.thisClass, name: method.name, descriptor: method.descriptor)
        let hasBody = emittedBodies.contains(mangled)
        let retKind = split.ret.first ?? "V"
        // Varargs take no special path: like the JDK, arity is strict and
        // the trailing array actual passes through the ordinary reference
        // check (null included).
        let (rvLabel, rvLen) = stringConstant(
            "object is not an instance of declaring class", prefix: ".rvin\(tag)rv")
        // Receiver checks for instance methods: null first (NPE), then
        // assignability to the declaring class (IAE, also rejects proxies
        // and wrong-type receivers before any direct call).
        if wantReceiver, !isStatic, !isCtor {
            b.append("  %\(tag)nz = icmp eq ptr %obj, null")
            b.append("  br i1 %\(tag)nz, label %\(tag)NPE, label %\(tag)Recv")
            b.append("\(tag)NPE:")
            b.append("  call void @spacebound_throw_builtin(ptr \(npePtr), ptr null)")
            b.append("  call void @spacebound_pop_frame()")
            b.append("  ret ptr null")
            b.append("\(tag)Recv:")
            b.append("  %\(tag)inst = call i32 @spacebound_instanceof(ptr %obj, ptr \(selfPtr))")
            b.append("  %\(tag)isinst = icmp ne i32 %\(tag)inst, 0")
            b.append("  br i1 %\(tag)isinst, label %\(tag)Args, label %\(tag)Rv")
            b.append("\(tag)Args:")
        }
        b.append("  %\(tag)n = call i32 @spacebound_reflect_args_len(ptr %args)")
        do {
            let expected = split.params.count
            if expected == 0 {
                b.append("  %\(tag)ok = icmp sle i32 %\(tag)n, 0")
            } else {
                b.append("  %\(tag)ok = icmp eq i32 %\(tag)n, \(expected)")
            }
            // Zero parameters branch straight to the call: an empty block
            // between two labels is invalid IR.
            b.append(
                "  br i1 %\(tag)ok, label %\(tag)\(split.params.isEmpty ? "Call" : "A0"), label %\(tag)Ar"
            )
            for (j, slot) in split.params.enumerated() {
                let next = j + 1 < split.params.count ? "\(tag)A\(j + 1)" : "\(tag)Call"
                b.append("\(tag)A\(j):")
                b.append(contentsOf: reflectEmitUnbox(
                    tag: tag, next: next, index: j, slot: slot, valName: "\(tag)a\(j)"))
            }
            b.append("\(tag)Call:")
            var callArgs: [String] = []
            if !isStatic, !isCtor { callArgs.append("ptr %obj") }
            for (j, slot) in split.params.enumerated() {
                callArgs.append("\(reflectSlotLLVMType(slot) ?? "ptr") %\(tag)a\(j)")
            }
            if isCtor {
                b.append(contentsOf: reflectCtorTail(
                    tag: tag, mangled: mangled, hasBody: hasBody, callArgs: callArgs,
                    guardName: guardName, allocSize: allocSize, metaGlobal: metaGlobal))
            } else {
                b.append(contentsOf: reflectInvokeCall(
                    tag: tag, method: method, mangled: mangled, hasBody: hasBody,
                    isStatic: isStatic, isPrivate: isPrivate, parsed: parsed,
                    retKind: retKind, callArgs: callArgs, guardName: guardName))
            }
        }
        b.append("\(tag)Ar:")
        declares.insert("declare void @spacebound_throw_argument_count(i32, i32)")
        b.append("  call void @spacebound_throw_argument_count(i32 %\(tag)n, i32 \(split.params.count))")
        b.append("  call void @spacebound_pop_frame()")
        b.append("  ret ptr null")
        b.append("\(tag)Rv:")
        b.append(
            "  call void @spacebound_throw_builtin(ptr \(iaePtr), ptr \(constPtr(rvLabel, rvLen)))"
        )
        b.append("  call void @spacebound_pop_frame()")
        b.append("  ret ptr null")
        b.append("\(tag)IAE:")
        b.append("  call void @spacebound_throw_builtin(ptr \(iaePtr), ptr null)")
        b.append("  call void @spacebound_pop_frame()")
        b.append("  ret ptr null")
        b.append("\(tag)ExU:")
        b.append("  call void @spacebound_pop_frame()")
        b.append("  ret ptr null")
        b.append("\(tag)ExC:")
        b.append("  call void @spacebound_reflect_wrap_target()")
        b.append("  call void @spacebound_pop_frame()")
        b.append("  ret ptr null")
        return b
    }

    /// Call site at the end of a `__invoke` case: an optional static
    /// guard, then a direct call for static/private methods or a vtable
    /// slot call for virtual dispatch. Callee failures route to the
    /// wrapping arm; rows with no callable path trap.
    private mutating func reflectInvokeCall(
        tag: String, method: MethodInfo, mangled: String, hasBody: Bool,
        isStatic: Bool, isPrivate: Bool, parsed: ParsedMethodDescriptor,
        retKind: Character, callArgs: [String], guardName: String?
    ) -> [String] {
        var out: [String] = []
        if isStatic, let g = guardName {
            out.append("  call void @\(g)()")
            out.append("  %\(tag)gpd = load i32, ptr @spacebound_pending")
            out.append("  %\(tag)ghas = icmp ne i32 %\(tag)gpd, 0")
            out.append("  br i1 %\(tag)ghas, label %\(tag)ExU, label %\(tag)DoCall")
            out.append("\(tag)DoCall:")
        }
        let retTy = llvmReturn(parsed.returns)
        // A method that the runtime implements, if expressions may call it.
        let caller = CallClass.method(calling: method, of: classFile.thisClass)
        let callClass = CallClass.prefix + classFile.thisClass
        let isCalled = context.compiledMethods?.contains(
            MethodRef(className: callClass, name: caller.name, descriptor: caller.descriptor)) == true
        var mangled = mangled
        if isCalled, let parsed = try? parseMethodDescriptor(caller.descriptor) {
            mangled = mangleMethod(className: callClass, name: caller.name, descriptor: caller.descriptor)
            declares.insert(llvmDeclare(
                mangled: mangled, returns: parsed.returns, params: parsed.parameters, isStatic: true))
        }
        let isFinal = method.accessFlags & 0x0010 != 0
        let direct = isCalled || (isStatic || isPrivate || isFinal) && hasBody
        let slotIndex = !isStatic
            ? context.vtableIndex(ofMethodIn: classFile.thisClass, name: method.name, descriptor: method.descriptor)
            : nil
        if direct {
            if parsed.returns == nil {
                out.append("  call void @\(mangled)(\(callArgs.joined(separator: ", ")))")
            } else {
                out.append(
                    "  %\(tag)r = call \(retTy) @\(mangled)(\(callArgs.joined(separator: ", ")))"
                )
            }
        } else if let slot = slotIndex {
            let (dispatch, function) = dispatchLines(
                receiver: "%obj", slot: slot, owner: classFile.thisClass, name: method.name,
                descriptor: method.descriptor, tag: "%\(tag)vd"
            ) { text in
                let (label, length) = stringConstant(text, prefix: ".bic")
                return constPtr(label, length)
            } define: {
                declares.insert($0)
            }
            out += dispatch
            var called = function
            if context.callsExactly {
                called = "%\(tag)called"
                let own = hasBody ? mangled : "spacebound_trap_omitted"
                out.append("  \(called) = select i1 %isExact, ptr @\(own), ptr \(function)")
            }
            // The table of the class can say that nothing keeps the method.
            let texts = [method.name, method.descriptor].map { text in
                let (label, length) = stringConstant(text, prefix: ".kept")
                return "ptr " + constPtr(label, length)
            }
            declares.insert("declare void @spacebound_throw_not_kept(ptr, ptr, ptr)")
            out += [
                "  %\(tag)om = icmp eq ptr \(called), @spacebound_trap_omitted",
                "  br i1 %\(tag)om, label %\(tag)Om, label %\(tag)Has",
                "\(tag)Om:",
                "  call void @spacebound_throw_not_kept(ptr @\(mangleClassMeta(className: classFile.thisClass)), "
                    + "\(texts.joined(separator: ", ")))",
                "  call void @spacebound_pop_frame()",
                "  ret ptr null",
                "\(tag)Has:",
            ]
            let sig = "(\(llvmArgTypes(parsed.parameters, isStatic: isStatic)))"
            out.append("  %\(tag)typed = bitcast ptr \(called) to \(retTy) \(sig)*")
            if parsed.returns == nil {
                out.append("  call void %\(tag)typed(\(callArgs.joined(separator: ", ")))")
            } else {
                out.append(
                    "  %\(tag)r = call \(retTy) %\(tag)typed(\(callArgs.joined(separator: ", ")))"
                )
            }
        } else {
            out.append("  br label %Bad")
            return out
        }
        out.append("  %\(tag)cpend = load i32, ptr @spacebound_pending")
        out.append("  %\(tag)chas = icmp ne i32 %\(tag)cpend, 0")
        out.append("  br i1 %\(tag)chas, label %\(tag)ExC, label %\(tag)Cont")
        out.append("\(tag)Cont:")
        if retKind == "V" {
            out.append("  call void @spacebound_pop_frame()")
            out.append("  ret ptr null")
        } else if let box = reflectBoxCall(kind: retKind, value: "%\(tag)r") {
            out.append("  %\(tag)b = \(box)")
            out.append("  call void @spacebound_pop_frame()")
            out.append("  ret ptr %\(tag)b")
        } else {
            out.append("  call void @spacebound_pop_frame()")
            out.append("  ret ptr %\(tag)r")
        }
        return out
    }

    /// Tail of a `__construct` case: guard, allocate the instance with
    /// its class pointer stored, run the initializer directly, and return
    /// the new object. Init failures route to the wrapping arm.
    private mutating func reflectCtorTail(
        tag: String, mangled: String, hasBody: Bool, callArgs: [String],
        guardName: String?, allocSize: Int?, metaGlobal: String?
    ) -> [String] {
        guard hasBody, let size = allocSize, let meta = metaGlobal else {
            return ["  br label %Bad"]
        }
        var out: [String] = []
        if let g = guardName {
            out.append("  call void @\(g)()")
            out.append("  %\(tag)gpd = load i32, ptr @spacebound_pending")
            out.append("  %\(tag)ghas = icmp ne i32 %\(tag)gpd, 0")
            out.append("  br i1 %\(tag)ghas, label %\(tag)ExU, label %\(tag)DoCall")
            out.append("\(tag)DoCall:")
        }
        if extendsThread(classFile.thisClass, hierarchy: context.hierarchy) {
            declares.insert("declare ptr @spacebound_thread_new(ptr, i64)")
            out.append("  %\(tag)mem = call ptr @spacebound_thread_new(ptr @\(meta), i64 \(size))")
        } else {
            out.append("  %\(tag)mem = call ptr @spacebound_alloc(i64 \(size))")
        }
        out.append("  store ptr @\(meta), ptr %\(tag)mem")
        var full = ["ptr %\(tag)mem"]
        full += callArgs
        out.append("  call void @\(mangled)(\(full.joined(separator: ", ")))")
        out.append("  %\(tag)cpend = load i32, ptr @spacebound_pending")
        out.append("  %\(tag)chas = icmp ne i32 %\(tag)cpend, 0")
        out.append("  br i1 %\(tag)chas, label %\(tag)ExC, label %\(tag)Cont")
        out.append("\(tag)Cont:")
        out.append("  call void @spacebound_pop_frame()")
        out.append("  ret ptr %\(tag)mem")
        return out
    }

    /// Emits the `__construct` body: a per-constructor switch sharing the
    /// `__invoke` argument machinery, allocating and initializing the new
    /// instance. Abstract, interface, and enum classes reject every case.
    mutating func emitReflectConstruct(emittedBodies: Set<String>) -> [String] {
        guard reflectInvokeNeeded, let sym = reflectInvokeSymbols.construct else { return [] }
        let dotted = classFile.thisClass.replacingOccurrences(of: "/", with: ".")
        let file = reflectSourceFile() ?? ""
        let (cl, clen) = stringConstant(dotted, prefix: ".rvccls")
        let (fl, flen) = stringConstant(file, prefix: ".rvcfile")
        let (mName, mNameLen) = stringConstant("__construct", prefix: ".rvcmtd")
        let frame =
            "call void @spacebound_push_frame(ptr \(constPtr(cl, clen)), ptr \(constPtr(mName, mNameLen)), ptr \(constPtr(fl, flen)))"
        let (npeLabel, npeLen) = stringConstant(
            "java/lang/NullPointerException", prefix: ".rvcexc")
        let npePtr = constPtr(npeLabel, npeLen)
        let (iaeLabel, iaeLen) = stringConstant(
            "java/lang/IllegalArgumentException", prefix: ".rvcexc")
        let iaePtr = constPtr(iaeLabel, iaeLen)
        let (ieLabel, ieLen) = stringConstant("java/lang/InternalError", prefix: ".rvcexc")
        let (ieMsg, ieMsgLen) = stringConstant(
            "reflect dispatch not available", prefix: ".rvcmsg")
        let (instLabel, instLen) = stringConstant(
            "java/lang/InstantiationException", prefix: ".rvcexc")
        let instPtr = constPtr(instLabel, instLen)
        let (enumMsg, enumMsgLen) = stringConstant(
            "Cannot reflectively create enum objects", prefix: ".rvcmsg")
        // Abstract and interface classes cannot be instantiated; enums
        // reject reflective creation with IllegalArgumentException.
        let flags = classFile.accessFlags
        let ctorTrap: String? =
            (flags & 0x0400 != 0 || flags & 0x0200 != 0) ? "AbsTrap"
            : (flags & 0x4000 != 0) ? "EnumTrap" : nil
        var guardName: String? = nil
        if let g = initGuardClass(for: classFile.thisClass, context: context) {
            if !context.clinits.contains(classFile.thisClass) || g != classFile.thisClass {
                declares.insert("declare void @\(mangleGuard(className: g))()")
            }
            guardName = mangleGuard(className: g)
        }
        let allocSize: Int?
        do {
            allocSize = try instanceLayout(
                of: classFile.thisClass, hierarchy: context.hierarchy,
                context: MethodContext(
                    className: classFile.thisClass, methodName: "__construct",
                    descriptor: "(I)Ljava/lang/Object;")
            ).size
        } catch {
            allocSize = nil
        }
        let metaGlobal = mangleClassMeta(className: classFile.thisClass)
        var cases: [String] = []
        var blocks: [String] = []
        let crows = classFile.methods.filter { $0.name == "<init>" }
        for (i, method) in crows.enumerated() {
            cases.append("i32 \(i), label %C\(i)")
            blocks.append(contentsOf: reflectInvokeCase(
                tag: "C\(i)", method: method, emittedBodies: emittedBodies,
                frame: frame, npePtr: npePtr, iaePtr: iaePtr, selfPtr: "",
                guardName: guardName, wantReceiver: false, isCtor: true,
                ctorTrap: ctorTrap, allocSize: allocSize, metaGlobal: metaGlobal))
        }
        var out: [String] = []
        out.append("define internal ptr @\(sym)(i32 %id, ptr %args) nounwind {")
        out.append("entry:")
        out.append("  \(frame)")
        out.append("  switch i32 %id, label %Bad [")
        for c in cases { out.append("    \(c)") }
        out.append("  ]")
        out.append(contentsOf: blocks)
        out.append("Bad:")
        out.append(
            "  call void @spacebound_throw_builtin(ptr \(constPtr(ieLabel, ieLen)), ptr \(constPtr(ieMsg, ieMsgLen)))"
        )
        out.append("  call void @spacebound_pop_frame()")
        out.append("  ret ptr null")
        out.append("AbsTrap:")
        out.append("  call void @spacebound_throw_builtin(ptr \(instPtr), ptr null)")
        out.append("  call void @spacebound_pop_frame()")
        out.append("  ret ptr null")
        out.append("EnumTrap:")
        out.append(
            "  call void @spacebound_throw_builtin(ptr \(iaePtr), ptr \(constPtr(enumMsg, enumMsgLen)))"
        )
        out.append("  call void @spacebound_pop_frame()")
        out.append("  ret ptr null")
        out.append("}")
        return out
    }

    /// Unboxes actuals-array slot j into an LLVM value: reference kinds
    /// go through check_ref, primitives through the widening to_* calls.
    /// Conversion failures leave their (unwrapped) exception pending.
    private mutating func reflectEmitUnbox(
        tag: String, next: String, index j: Int, slot: String, valName: String
    ) -> [String] {
        var out: [String] = []
        let kind = slot.first ?? "L"
        out.append("  %\(valName)e = call ptr @spacebound_reflect_args_elem(ptr %args, i32 \(j))")
        if kind == "L" || kind == "[" {
            let (dl, dlen) = stringConstant(slot, prefix: ".rvin\(tag)d\(j)")
            out.append(
                "  %\(valName) = call ptr @spacebound_reflect_check_ref(ptr %\(valName)e, ptr \(constPtr(dl, dlen)))"
            )
        } else if let (_, call) = reflectUnboxCall(
            kind: kind, value: "%\(valName)e", descPtr: "ptr null")
        {
            out.append("  %\(valName) = \(call)")
        } else {
            out.append("  br label %\(tag)IAE")
            return out
        }
        out.append("  %\(valName)pd = load i32, ptr @spacebound_pending")
        out.append("  %\(valName)has = icmp ne i32 %\(valName)pd, 0")
        out.append("  br i1 %\(valName)has, label %\(tag)ExU, label %\(next)")
        return out
    }

    private struct ReflectAnnoRow {
        let target: UInt8
        let name: String?
        let descriptor: String?
        let annotation: RuntimeAnnotation
    }

    private func reflectAnnotationRows() -> [ReflectAnnoRow] {
        var rows: [ReflectAnnoRow] = []
        // One malformed attribute drops only itself, never the class.
        func collect(
            _ attributes: [AttributeInfo], target: UInt8, name: String?, descriptor: String?
        ) {
            for attribute in attributes where attribute.name == "RuntimeVisibleAnnotations" {
                guard let annos = try? runtimeAnnotations(
                    of: [attribute], pool: classFile.pool, source: source)
                else { continue }
                for anno in annos {
                    rows.append(ReflectAnnoRow(
                        target: target, name: name, descriptor: descriptor, annotation: anno))
                }
            }
        }
        // Rows of a parameter carry its index before the method name. An `N`
        // row is its MethodParameters entry, with the parameter's name in
        // place of the annotation type.
        func collectParameters(_ method: MethodInfo) {
            let annotations = (try? runtimeParameterAnnotations(
                of: method, in: classFile, source: source)) ?? []
            for (index, annos) in annotations.enumerated() {
                for anno in annos {
                    rows.append(ReflectAnnoRow(
                        target: UInt8(ascii: "P"), name: "\(index) \(method.name)",
                        descriptor: method.descriptor, annotation: anno))
                }
            }
            let entries = (try? methodParameters(of: method, pool: classFile.pool, source: source)) ?? []
            for (index, entry) in entries.enumerated() {
                let flags = AnnotationMember(
                    name: "flags", value: .primitive(tag: UInt8(ascii: "I"), bits: UInt64(entry.accessFlags)))
                rows.append(ReflectAnnoRow(
                    target: UInt8(ascii: "N"), name: "\(index) \(method.name)",
                    descriptor: method.descriptor,
                    annotation: RuntimeAnnotation(type: entry.name ?? "", members: [flags])))
            }
        }
        // A `T` row annotates a type that a member names, a `U` row one that
        // a record component names. Where is before the name of the member,
        // which is empty for the class itself.
        let readsTypes = context.hierarchy.isLoaded(typeAnnotationParser)
        func collectTypes(
            _ attributes: [AttributeInfo], target: UInt8 = UInt8(ascii: "T"), name: String = "", descriptor: String? = nil
        ) {
            guard readsTypes else { return }
            for entry in (try? runtimeTypeAnnotations(of: attributes, pool: classFile.pool, source: source)) ?? [] {
                rows.append(ReflectAnnoRow(
                    target: target, name: "\(entry.location) \(name)", descriptor: descriptor,
                    annotation: entry.annotation))
            }
        }
        // A `D` row is a member of an annotation type, with its default value.
        if classFile.accessFlags & 0x2000 != 0 {
            for method in classFile.methods where method.name != "<clinit>" {
                let value = try? annotationDefault(of: method, pool: classFile.pool, source: source)
                rows.append(ReflectAnnoRow(
                    target: UInt8(ascii: "D"), name: method.name, descriptor: method.descriptor,
                    annotation: RuntimeAnnotation(
                        type: classFile.thisClass,
                        members: value.map { [AnnotationMember(name: method.name, value: $0)] } ?? [])))
            }
        }
        collect(classFile.attributes, target: UInt8(ascii: "C"), name: nil, descriptor: nil)
        collectTypes(classFile.attributes)
        for component in (try? classFile.recordComponents()) ?? [] {
            collect(
                component.attributes, target: UInt8(ascii: "R"), name: component.name, descriptor: component.descriptor)
            collectTypes(
                component.attributes, target: UInt8(ascii: "U"), name: component.name, descriptor: component.descriptor)
        }
        for method in classFile.methods {
            collect(
                method.attributes, target: UInt8(ascii: "M"), name: method.name,
                descriptor: method.descriptor)
            collectParameters(method)
            collectTypes(method.attributes, name: method.name, descriptor: method.descriptor)
        }
        for field in classFile.reflectedFields {
            collect(
                field.attributes, target: UInt8(ascii: "F"), name: field.name,
                descriptor: field.descriptor)
            collectTypes(field.attributes, name: field.name, descriptor: field.descriptor)
        }
        return rows
    }

    /// A value as its tag and then `<number>;` for a primitive, and
    /// `<length>;<bytes>` for each text it has.
    private func annotationText(_ value: AnnotationValue) -> [UInt8] {
        func text(_ string: String) -> [UInt8] { Array("\(string.utf8.count);".utf8) + Array(string.utf8) }
        switch value {
        case .primitive(let tag, let bits): return [tag] + Array("\(Int64(bitPattern: bits));".utf8)
        case .string(let string): return [UInt8(ascii: "s")] + text(string)
        case .className(let descriptor): return [UInt8(ascii: "c")] + text(descriptor)
        case .enumConst(let type, let name): return [UInt8(ascii: "e")] + text(type) + text(name)
        case .nested(let annotation):
            return [UInt8(ascii: "@")] + text(annotation.type) + Array("\(annotation.members.count);".utf8)
                + annotation.members.flatMap { text($0.name) + annotationText($0.value) }
        case .array(let values):
            return [UInt8(ascii: "[")] + Array("\(values.count);".utf8) + values.flatMap(annotationText)
        }
    }

    private mutating func reflectAnnotationArrayLines(stem: String, rows: [ReflectAnnoRow]) -> [String] {
        guard !rows.isEmpty else { return [] }
        var preamble: [String] = []
        var entries: [String] = []
        for (i, row) in rows.enumerated() {
            var memberEntries: [String] = []
            for (j, member) in row.annotation.members.enumerated() {
                let (nameLabel, nameLen) = stringConstant(member.name, prefix: ".rfa\(i)n\(j)")
                let tag: UInt8
                var sRef = "ptr null"
                var ival: UInt64 = 0
                switch member.value {
                case .string(let s):
                    tag = UInt8(ascii: "s")
                    let (sl, slen) = stringConstant(s, prefix: ".rfa\(i)v\(j)")
                    sRef = "ptr \(constPtr(sl, slen))"
                case .primitive(let t, let bits):
                    tag = t
                    ival = bits
                case .className(let n):
                    tag = UInt8(ascii: "c")
                    let (sl, slen) = stringConstant(n, prefix: ".rfa\(i)v\(j)")
                    sRef = "ptr \(constPtr(sl, slen))"
                case .enumConst(let type, let name):
                    tag = UInt8(ascii: "e")
                    let (sl, slen) = stringConstant("\(type)|\(name)", prefix: ".rfa\(i)v\(j)")
                    sRef = "ptr \(constPtr(sl, slen))"
                case .nested, .array:
                    // The runtime reads the text after the tag.
                    let text = annotationText(member.value)
                    tag = text[0]
                    let (sl, slen) = stringConstant(Array(text.dropFirst()), prefix: ".rfa\(i)v\(j)")
                    sRef = "ptr \(constPtr(sl, slen))"
                }
                memberEntries.append(
                    "%sb_reflect_anno_member_t { ptr \(constPtr(nameLabel, nameLen)), i8 \(tag), \(sRef), i64 \(ival) }"
                )
            }
            var membersRef = "ptr null"
            if !memberEntries.isEmpty {
                let arr = "sb_rfl_an_\(stem)_\(i)"
                preamble.append(
                    "@\(arr) = private constant [\(memberEntries.count) x %sb_reflect_anno_member_t] [\(memberEntries.joined(separator: ", "))]"
                )
                membersRef = "ptr @\(arr)"
            }
            let nameRef: String
            if let name = row.name {
                let (nl, nlen) = stringConstant(name, prefix: ".rfa\(i)mn")
                nameRef = "ptr \(constPtr(nl, nlen))"
            } else {
                nameRef = "ptr null"
            }
            let descRef: String
            if let desc = row.descriptor {
                let (dl, dlen) = stringConstant(desc, prefix: ".rfa\(i)md")
                descRef = "ptr \(constPtr(dl, dlen))"
            } else {
                descRef = "ptr null"
            }
            let (tl, tlen) = stringConstant(row.annotation.type, prefix: ".rfa\(i)t")
            entries.append(
                "%sb_reflect_anno_t { i8 \(row.target), \(nameRef), \(descRef), ptr \(constPtr(tl, tlen)), \(membersRef), i32 \(row.annotation.members.count) }"
            )
        }
        preamble.append(
            "@sb_refl_a_\(stem) = private constant [\(entries.count) x %sb_reflect_anno_t] [\(entries.joined(separator: ", "))]"
        )
        return preamble
    }

    /// Every field with its place: the offset in an object, or the address of
    /// a static one.
    private mutating func reflectFieldArrayLine(stem: String, statics: Set<String>) -> String? {
        guard !classFile.reflectedFields.isEmpty else { return nil }
        let layout = try? instanceLayout(
            of: classFile.thisClass, hierarchy: context.hierarchy,
            context: MethodContext(className: classFile.thisClass, methodName: "<init>", descriptor: "()V")
        ).fields
        let arrayName = "sb_refl_f_\(stem)"
        var entries: [String] = []
        for (i, field) in classFile.reflectedFields.enumerated() {
            let (nameLabel, nameLen) = stringConstant(field.name, prefix: ".rfl\(i)")
            let (descLabel, descLen) = stringConstant(field.descriptor, prefix: ".rft\(i)")
            let isStatic: Int = field.accessFlags & 0x0008 != 0 ? 1 : 0
            let modifiers = Int(field.accessFlags)
            let nameRef = "ptr \(constPtr(nameLabel, nameLen))"
            let descRef = "ptr \(constPtr(descLabel, descLen))"
            var place = "ptr null"
            let global = mangleField(
                className: classFile.thisClass, name: field.name, descriptor: field.descriptor)
            if isStatic == 1 {
                if statics.contains(global) { place = "ptr @\(global)" }
            } else if classFile.thisClass != "java/lang/Thread",
                let offset = layout?["\(field.name):\(field.descriptor)"]?.byteOffset
            {
                place = "ptr inttoptr (i64 \(offset) to ptr)"
            }
            let sigRef: String
            if let sig = reflectSignatureString(attributes: field.attributes, classFile: classFile) {
                let (sl, slen) = stringConstant(sig, prefix: ".rfs\(i)")
                sigRef = "ptr \(constPtr(sl, slen))"
            } else {
                sigRef = "ptr null"
            }
            entries.append(
                "%sb_reflect_field_t { \(nameRef), \(descRef), i8 \(isStatic), i32 \(modifiers), i32 \(i), \(sigRef), \(place) }"
            )
        }
        return
            "@\(arrayName) = private constant [\(entries.count) x %sb_reflect_field_t] [\(entries.joined(separator: ", "))]"
    }
}
