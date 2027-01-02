import Analysis
import Cache
import ClassFile

// MARK: - Context

/// Everything the emitter needs beyond one class: hierarchy for field
/// resolution, the set of loaded classes that define `<clinit>`, and the
/// LLVM target triple recorded in every module.
///
/// What is about the rest of the program is private here and read through an
/// accessor that records a `Fact`, because the object of a module is reused
/// for as long as its facts have the same answers. So a new such property
/// needs an accessor and a part of `answer(_:)`. What is not recorded has to
/// be in the key of `ModuleObjectIndex`.
public struct CodegenContext: Sendable {
    public private(set) var hierarchy: ClassHierarchy
    private var reads: FactRecorder?
    /// The driver finds them once it has the rest of the context.
    public var stackObjects = StackObjects(places: [:], into: [:])
    private let clinits: Set<String>
    /// For classes of this unit, the interfaces whose initializers run before
    /// their own; see `initializedInterfaces`. A class that has some and no
    /// initializer is in `clinits` as well.
    private let interfaceClinits: [String: [String]]
    public let targetTriple: String
    /// The sorted (name, descriptor) of every non-static, non-private
    /// instance method in loaded code.
    private let vtableSlots: [(name: String, descriptor: String)]
    /// `name\ndescriptor` → slot. Built once so virtual calls do not scan
    /// the slot table linearly (a full JDK probe would otherwise be quadratic).
    private let vtableIndex: [String: Int]
    /// Whether signatures that no class has both of share a number.
    let sharesVtableNumbers: Bool
    /// Classes implemented by precompiled archives. Direct calls to their
    /// methods resolve to archive symbols; their bodies are never compiled
    /// here, so `code == nil` is expected, not missing.
    public let libs: Set<String>
    /// Library method declarations whose bodies are not present in any
    /// archive; vtable entries for them trap rather than reference a
    /// missing symbol.
    public let uncompiledLibraryMethods: Set<MethodRef>
    /// Invokes a constant-format proof excluded. A taken edge throws.
    /// Inventory passes an empty set so a probe still reports the real blocker.
    private let deadInvokes: Set<DeadInvoke>
    private let deadByCaller: [MethodRef: [String]]
    /// Enum types compiled into the image (closed-image enum registration).
    private let enumClasses: Set<String>
    /// Bodies compiled in this unit. Nil means every loaded method with
    /// code is compiled. Vtables only reference compiled bodies.
    private let compiledMethods: Set<MethodRef>?
    /// Methods of the JDK without code that calls through a table reach.
    private let hookedTargets: Set<MethodRef>
    /// The methods that the program reaches without its expressions. Another
    /// one that Spacebound cannot compile throws when it is called. Nil if
    /// that fails the build for all of them.
    private let requiredMethods: Set<MethodRef>?
    /// Hide every externally linked symbol this module defines, so a library
    /// can localize its implementation without rewriting the object's symbol
    /// table. Public C entry points are defined in the launcher instead.
    public let hidesInternalSymbols: Bool
    /// Whether reflection can call a method without looking for one that
    /// overrides it.
    let callsExactly: Bool
    /// Whether the program asks for the classes of a nest.
    let nestNames: Bool
    /// Whether the program has a `CallClass`.
    public let hasCallClasses: Bool
    /// Whether the program has a `MemberClass`.
    public let hasMemberClasses: Bool
    /// Admitted OpenJDK classes, and those of AspectJ, whose `assert`
    /// statements compile as disabled (`-ea` is never honored, matching the JVM default). Every
    /// other class with assert statements is still rejected, because a
    /// silent pass would contradict `-ea` expectations. The driver only
    /// lists classes whose `<clinit>` it also enqueues, so
    /// `$assertionsDisabled` is guaranteed true at run time.
    private let assertionsAsDisabled: Set<String>
    /// Every OpenJDK class admitted into this build (default slice,
    /// `--admit`, and hierarchy shells). Class-level sweeps that exist to
    /// fail fast on unreached members skip these: reached members still hit
    /// the method-level diagnostics.
    private let admittedClasses: Set<String>
    /// Whether reflection reaches the members of a class: emit accessors for
    /// them. Minimal mode has none, and leaves images unchanged.
    private let reflects: @Sendable (String) -> Bool
    /// The methods that expressions may call, on these classes of the JDK.
    public let expressionMethods: Set<String>
    private let expressionClasses: Set<String>
    /// Whether the program makes dynamic proxies.
    public let makesProxies: Bool
    /// Functional interfaces whose proxy calls the library emits for Swift
    /// closures.
    public let callbackInterfaces: Set<String>
    /// Classes nothing provides, when the build lowers them to run-time errors.
    public private(set) var missingClasses: MissingClasses
    /// Contents of the `jdkDataFiles` that classes of this build read, by path.
    public let jdkData: [String: [UInt8]]
    /// Whether the program records which methods ran; see `emitCoverage`.
    public let recordsCoverage: Bool
    /// Whether methods that the optimizer's IR covers are compiled through it.
    public let usesJavaIR: Bool
    /// Whether `new` takes cells from the thread's run without a call. See
    /// `InlineAllocation`.
    public let inlinesAllocation: Bool
    /// Whether the inputs supply a `java.net.spi.InetAddressResolverProvider`.
    /// Then `InetAddress.resolver()` runs the JDK's ServiceLoader path instead
    /// of the built-in resolver hook.
    public let hasHostResolverProvider: Bool
    /// Whether reflection tables are kept only for classes reflection can
    /// reach (`--reflection=app`). Other classes still register their class
    /// modifiers and nesting but carry no member or annotation tables.
    public let reflectionTablesForReflectedOnly: Bool
    /// What subclasses override, or nil where classes outside this build can.
    private let overrides: OverrideIndex?
    /// See `Inlining.bodies`. Empty without cross-class inlining.
    public var inlineBodies: [String: String] = [:]
    /// The methods of `inlineBodies` that start with an entry check.
    public var entryChecked: Set<String> = []
    /// Shared memo for layouts and other pure derivations within this build.
    let memo = CodegenMemo()

    public init(
        hierarchy: ClassHierarchy, clinits: Set<String>, targetTriple: String,
        vtableSlots: [(name: String, descriptor: String)] = [],
        sharedVtableNumbers: [String: Int]? = nil,
        libs: Set<String> = [],
        uncompiledLibraryMethods: Set<MethodRef> = [],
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
        makesProxies: Bool = false,
        callbackInterfaces: Set<String> = [],
        missingClasses: MissingClasses = .none,
        jdkData: [String: [UInt8]] = [:],
        recordsCoverage: Bool = false,
        hasHostResolverProvider: Bool = false,
        reflectionTablesForReflectedOnly: Bool = false,
        usesJavaIR: Bool = false,
        inlinesAllocation: Bool = false,
        hidesInternalSymbols: Bool = false,
        isClosedProgram: Bool = true
    ) {
        self.hidesInternalSymbols = hidesInternalSymbols
        self.usesJavaIR = usesJavaIR
        self.inlinesAllocation = inlinesAllocation
        self.recordsCoverage = recordsCoverage
        self.hasHostResolverProvider = hasHostResolverProvider
        self.reflectionTablesForReflectedOnly = reflectionTablesForReflectedOnly
        self.jdkData = jdkData
        self.missingClasses = missingClasses
        self.hierarchy = hierarchy
        var interfaceClinits: [String: [String]] = [:]
        // Few interfaces have constants to compute and methods with a body.
        if clinits.contains(where: { hierarchy.isInterface($0) }) {
            for name in hierarchy.classes.all.keys where !libs.contains(name) {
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
        self.reflects = isReflected
        self.expressionMethods = expressionMethods
        self.expressionClasses = expressionClasses
        self.makesProxies = makesProxies
        self.callbackInterfaces = callbackInterfaces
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
        self.uncompiledLibraryMethods = uncompiledLibraryMethods
        self.deadInvokes = deadInvokes
        var deadByCaller: [MethodRef: [String]] = [:]
        for dead in deadInvokes {
            deadByCaller[dead.caller, default: []].append(
                cacheKey(parts: [dead.owner, dead.name, dead.descriptor, dead.conversion]))
        }
        self.deadByCaller = deadByCaller.mapValues { $0.sorted() }
        callsExactly = compiledMethods?.contains(exactCallMethod) ?? true
        nestNames = compiledMethods?.contains {
            $0.className == "java/lang/ClassMethods" && $0.name == "getNestMembers"
        } ?? true
        hasCallClasses = compiledMethods?.contains { CallClass.contains($0.className) } == true
        hasMemberClasses = hierarchy.classes.all.keys.contains(where: MemberClass.contains)
        // A library is compiled before the program that uses it, which may
        // override any method that the library calls.
        if isClosedProgram, let compiledMethods, libs.isEmpty {
            overrides = OverrideIndex(hierarchy: hierarchy) { owner, method in
                compiledMethods.contains(MethodRef(className: owner, name: method.name, descriptor: method.descriptor))
            }
        } else {
            overrides = nil
        }
    }
}

public func vtableIndex(of name: String, descriptor: String, in context: CodegenContext) -> Int? {
    context.slotNumber(name: name, descriptor: descriptor)
}

// MARK: - Recorded reads

extension CodegenContext {
    /// The same context, which notes in `reads` what is read through it.
    public func recording(_ reads: FactRecorder) -> CodegenContext {
        var copy = self
        copy.reads = reads
        copy.hierarchy = hierarchy.recording(reads)
        copy.missingClasses.reads = reads
        return copy
    }

    private func note(_ ref: MethodRef) {
        reads?.note(.method(owner: ref.className, name: ref.name, descriptor: ref.descriptor))
    }

    /// Nil where every loaded method with code is compiled.
    func isCompiled(_ ref: MethodRef) -> Bool? {
        note(ref)
        return compiledMethods?.contains(ref)
    }

    /// Nil where every method is required.
    func isRequired(_ ref: MethodRef) -> Bool? {
        note(ref)
        return requiredMethods?.contains(ref)
    }

    func isHooked(_ ref: MethodRef) -> Bool {
        note(ref)
        return hookedTargets.contains(ref)
    }

    /// What a constant format made of a call, if it cannot be reached.
    func deadConversion(caller: MethodRef, owner: String, name: String, descriptor: String) -> String? {
        note(caller)
        return deadInvokes.conversion(caller: caller, owner: owner, name: name, descriptor: descriptor)
    }

    func hasClinit(_ name: String) -> Bool {
        hierarchy.classes.note(name)
        return clinits.contains(name)
    }

    func interfaceClinits(of name: String) -> [String]? {
        hierarchy.classes.note(name)
        return interfaceClinits[name]
    }

    func isEnum(_ name: String) -> Bool {
        hierarchy.classes.note(name)
        return enumClasses.contains(name)
    }

    /// `name`, if its `assert` statements compile as disabled.
    func assertionsAsDisabled(in name: String) -> Set<String> {
        hierarchy.classes.note(name)
        return assertionsAsDisabled.contains(name) ? [name] : []
    }

    /// `name`, if it is an admitted class.
    func admittedClasses(in name: String) -> Set<String> {
        hierarchy.classes.note(name)
        return admittedClasses.contains(name) ? [name] : []
    }

    func isReflected(_ name: String) -> Bool {
        hierarchy.classes.note(name)
        return reflects(name)
    }

    func isExpressionClass(_ name: String) -> Bool {
        hierarchy.classes.note(name)
        return expressionClasses.contains(name)
    }

    func slotNumber(name: String, descriptor: String) -> Int? {
        reads?.note(.slot(name: name, descriptor: descriptor))
        return vtableIndex["\(name)\n\(descriptor)"]
    }

    /// How long a vtable is where signatures do not share numbers.
    var slotCount: Int {
        reads?.note(.slotCount)
        return vtableSlots.count
    }

    /// Whether `overrides` is there to ask.
    var knowsOverrides: Bool { overrides != nil }

    func isOverridden(below owner: String, name: String, descriptor: String) -> Bool {
        reads?.note(.overridden(owner: owner, name: name, descriptor: descriptor))
        return overrides?.isOverridden(below: owner, name: name, descriptor: descriptor) ?? false
    }

    /// Whether a class of the program has its own version of a method of
    /// `Thread`, so that the receiver decides.
    func isOverriddenThreadMethod(name: String, descriptor: String) -> Bool {
        reads?.note(.threadOverride(name: name, descriptor: descriptor))
        return hasThreadOverride(name: name, descriptor: descriptor, hierarchy: hierarchy.unrecorded)
    }

    /// What a fact is in this program, unrecorded. The digest of a class's
    /// members is for the caller to add.
    public func answer(_ fact: Fact) -> String {
        func bit(_ value: Bool?) -> String { value.map { $0 ? "1" : "0" } ?? "-" }
        switch fact {
        case .names:
            return "-"  // Only reachability asks.
        case .type(let name):
            return [
                bit(clinits.contains(name)), interfaceClinits[name]?.joined(separator: ",") ?? "-",
                bit(enumClasses.contains(name)), bit(assertionsAsDisabled.contains(name)),
                bit(admittedClasses.contains(name)), bit(reflects(name)), bit(expressionClasses.contains(name)),
                missingClasses.unrecorded.cause(ofLoading: name) ?? "-",
            ].joined(separator: " ")
        case .method(let owner, let name, let descriptor):
            let ref = MethodRef(className: owner, name: name, descriptor: descriptor)
            return [
                bit(compiledMethods?.contains(ref)), bit(requiredMethods?.contains(ref)),
                bit(hookedTargets.contains(ref)), deadByCaller[ref]?.joined(separator: ",") ?? "-",
            ].joined(separator: " ")
        case .slot(let name, let descriptor):
            return vtableIndex["\(name)\n\(descriptor)"].map(String.init) ?? "-"
        case .slotCount:
            return String(vtableSlots.count)
        case .overridden(let owner, let name, let descriptor):
            return bit(overrides?.isOverridden(below: owner, name: name, descriptor: descriptor))
        case .threadOverride(let name, let descriptor):
            return bit(hasThreadOverride(name: name, descriptor: descriptor, hierarchy: hierarchy.unrecorded))
        case .inline(let symbol):
            // A loop that calls a method with an entry check leaves out its poll.
            guard let body = inlineBodies[symbol] else { return "-" }
            return body.isEmpty ? (entryChecked.contains(symbol) ? "checked" : "plain") : "body " + body
        }
    }

    /// What every module of the build depends on, by name.
    public var programKeyEntries: [(name: String, value: [String])] {
        func one(_ name: String, _ value: Bool) -> (name: String, value: [String]) { (name, [String(value)]) }
        return [
            one("calls-exactly", callsExactly), one("nest-names", nestNames), one("call-classes", hasCallClasses),
            one("member-classes", hasMemberClasses), one("proxies", makesProxies), one("coverage", recordsCoverage),
            one("java-ir", usesJavaIR), one("inline-alloc", inlinesAllocation), one("host-resolver", hasHostResolverProvider),
            one("reflected-tables-only", reflectionTablesForReflectedOnly),
            one("hidden-symbols", hidesInternalSymbols), one("shared-vtable-numbers", sharesVtableNumbers),
            one("known-overrides", knowsOverrides), one("all-compiled", compiledMethods == nil),
            one("all-required", requiredMethods == nil),
            one("missing-methods-allowed", missingClasses.permitsMissingMethods), ("target", [targetTriple]),
            one("inlining", !inlineBodies.isEmpty), ("expression-methods", expressionMethods.sorted()),
            ("callback-interfaces", callbackInterfaces.sorted()),
            ("uncompiled-library-methods",
                uncompiledLibraryMethods.map { "\($0.className).\($0.name)\($0.descriptor)" }.sorted()),
        ]
    }
}
