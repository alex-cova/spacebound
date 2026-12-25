import SpaceboundTestSupport
import Foundation
import Testing

@testable import Analysis
@testable import ClassFile

func hierarchyFixture() -> ClassHierarchy {
    // Base { foo()I, bar()I, CONST(I)I }, Derived extends Base { foo()I }.
    let baseAsm = Asm()
    let base = baseAsm.build(
        thisClass: "Base",
        methods: [
            Asm.AsmMethod(
                access: 0x0001, name: "foo", desc: "()I",
                maxStack: 1, maxLocals: 1, code: [0x03, 0xAC], handlers: []),
            Asm.AsmMethod(
                access: 0x0001, name: "bar", desc: "()I",
                maxStack: 1, maxLocals: 1, code: [0x04, 0xAC], handlers: []),
        ])
    let derivedAsm = Asm()
    let derived = derivedAsm.build(
        thisClass: "Derived", superClass: "Base",
        methods: [
            Asm.AsmMethod(
                access: 0x0001, name: "foo", desc: "()I",
                maxStack: 1, maxLocals: 1, code: [0x05, 0xAC], handlers: []),
        ])
    return ClassHierarchy(classes: ["Base": base, "Derived": derived])
}

@Suite("Hierarchy and resolution")
struct HierarchyTests {
    @Test("Frozen hierarchy indexes reset when a class is loaded or replaced")
    func snapshotInvalidation() throws {
        let first = Asm().build(thisClass: "Child", superClass: "Middle", methods: [])
        var hierarchy = ClassHierarchy(classes: ["Child": first]).preparedForRepeatedQueries()
        #expect(hierarchy.superclassChain(of: "Child") == ["Child", "Middle"])
        let middle = Asm().build(thisClass: "Middle", superClass: "Base", methods: [])
        hierarchy.add(middle)
        #expect(hierarchy.superclassChain(of: "Child") == ["Child", "Middle", "Base"])
        let base = Asm().build(thisClass: "Base", methods: [
            Asm.AsmMethod(access: 0x0001, name: "foo", desc: "()I",
                          maxStack: 1, maxLocals: 1, code: [0x03, 0xAC], handlers: [])
        ])
        hierarchy.add(base)
        #expect(hierarchy.declaredMethod(in: "Base", name: "foo", descriptor: "()I") != nil)
        hierarchy.add(Asm().build(thisClass: "Base", methods: []))
        #expect(hierarchy.declaredMethod(in: "Base", name: "foo", descriptor: "()I") == nil)
    }

    @Test("Virtual dispatch finds the override")
    func virtualOverride() {
        let hierarchy = hierarchyFixture()
        let found = hierarchy.method(in: "Derived", name: "foo", descriptor: "()I", kind: .virtual)
        if case .found(let definingClass, _) = found {
            #expect(definingClass == "Derived")
        } else {
            Issue.record("expected to find Derived.foo")
        }
        let base = hierarchy.method(in: "Base", name: "foo", descriptor: "()I", kind: .virtual)
        if case .found(let definingClass, _) = base {
            #expect(definingClass == "Base")
        } else {
            Issue.record("expected to find Base.foo")
        }
    }

    @Test("Inherited methods resolve through the superclass")
    func inherited() {
        let hierarchy = hierarchyFixture()
        let found = hierarchy.method(in: "Derived", name: "bar", descriptor: "()I", kind: .virtual)
        if case .found(let definingClass, _) = found {
            #expect(definingClass == "Base")
        } else {
            Issue.record("expected to find Base.bar via Derived")
        }
    }

    @Test("invokespecial on an interface finds the superinterface default")
    func specialFindsSuperinterfaceDefault() {
        let accessor = syntheticClassFile(from: LibClassMeta(
            name: "Accessor", superClass: "java/lang/Object", interfaces: [],
            accessFlags: 0x0601, fields: [],
            methods: [LibMember(name: "range", descriptor: "()I", accessFlags: 0x0001)]))
        let temporal = syntheticClassFile(from: LibClassMeta(
            name: "Temporal", superClass: "java/lang/Object", interfaces: ["Accessor"],
            accessFlags: 0x0601, fields: [], methods: []))
        let hierarchy = ClassHierarchy(classes: ["Accessor": accessor, "Temporal": temporal])
        let found = hierarchy.method(in: "Temporal", name: "range", descriptor: "()I", kind: .special)
        if case .found(let definingClass, _) = found {
            #expect(definingClass == "Accessor")
        } else {
            Issue.record("expected Accessor.range")
        }
        let virtual = hierarchy.method(in: "Temporal", name: "range", descriptor: "()I", kind: .virtual)
        if case .found(let definingClass, _) = virtual {
            #expect(definingClass == "Accessor")
        } else {
            Issue.record("expected Accessor.range via virtual")
        }
    }

    @Test("Unknown classes resolve external")
    func external() {
        let hierarchy = hierarchyFixture()
        let found = hierarchy.method(
            in: "java/lang/String", name: "length", descriptor: "()I", kind: .virtual)
        if case .external(let ref) = found {
            #expect(ref.className == "java/lang/String")
        } else {
            Issue.record("expected external resolution")
        }
    }

    @Test("Subtyping through loaded and external links")
    func subtyping() {
        let hierarchy = hierarchyFixture()
        #expect(hierarchy.isClassAssignable(from: "Derived", to: "Base"))
        #expect(hierarchy.isClassAssignable(from: "Derived", to: "java/lang/Object"))
        #expect(!hierarchy.isClassAssignable(from: "Base", to: "Derived"))
        #expect(hierarchy.isAssignable(from: .null, to: .object("Base")))
        #expect(hierarchy.isAssignable(from: .array(.int, dimensions: 1), to: .object("java/lang/Cloneable")))
        #expect(!hierarchy.isAssignable(from: .int, to: .object("Base")))
        // int[][] is an Object[]; int[] is not an Object[]; int[][] is not an Object[][].
        #expect(hierarchy.isAssignable(
            from: .array(.int, dimensions: 2), to: .array(.object("java/lang/Object"), dimensions: 1)))
        #expect(!hierarchy.isAssignable(
            from: .array(.int, dimensions: 1), to: .array(.object("java/lang/Object"), dimensions: 1)))
        #expect(!hierarchy.isAssignable(
            from: .array(.int, dimensions: 2), to: .array(.object("java/lang/Object"), dimensions: 2)))
        #expect(hierarchy.isAssignable(
            from: .array(.object("java/lang/String"), dimensions: 2),
            to: .array(.object("java/lang/Object"), dimensions: 1)))
    }

    @Test("Join of incompatible primitive arrays falls back to Object")
    func arrayJoinFallback() throws {
        let hierarchy = hierarchyFixture()
        let ctx = MethodContext(className: "T", methodName: "m", descriptor: "()V")
        // Same-kind arrays keep their type; unrelated primitives merge to
        // Object (kotlinc tableswitch over primitive array constructors).
        let same = try hierarchy.join(
            .array(.int, dimensions: 1), .array(.int, dimensions: 1), context: ctx, offset: 0)
        #expect(same == .array(.int, dimensions: 1))
        let mixed = try hierarchy.join(
            .array(.double, dimensions: 1), .array(.long, dimensions: 1), context: ctx, offset: 0)
        #expect(mixed == .object("java/lang/Object"))
        let nested = try hierarchy.join(
            .array(.int, dimensions: 2), .array(.int, dimensions: 1), context: ctx, offset: 0)
        #expect(nested == .object("java/lang/Object"))
    }

    @Test("Join of unknown types is order-independent")
    func unknownJoinStable() throws {
        let hierarchy = hierarchyFixture()
        let ctx = MethodContext(className: "T", methodName: "m", descriptor: "()V")
        // Unloaded classes are leniently "assignable" both ways; the join
        // must still be deterministic or loops over such merges never
        // converge (reactor-core Exceptions.addThrowable).
        let u = JvmType.object("com/example/U")
        let v = JvmType.object("com/example/V")
        let ab = try hierarchy.join(u, v, context: ctx, offset: 0)
        let ba = try hierarchy.join(v, u, context: ctx, offset: 0)
        #expect(ab == ba)
        #expect(ab == .object("java/lang/Object"))
    }

    @Test("Join prefers the loaded side when exactly one side is unknown")
    func joinPrefersLoadedSide() throws {
        // Spring's `MethodParameter.getGenericParameterType` merges a `Type`
        // (loaded) with a `Class` (unloaded): the JVM verifier reads `Type`,
        // but the join fell back to `Object` and the later `putfield` into a
        // `Type` field rejected valid bytecode. The known side wins in either
        // order, so convergence and order-independence are preserved; both
        // unknown stays `Object` (see `unknownJoinStable` above).
        let asm = Asm()
        let iface = asm.build(
            thisClass: "I", superClass: "java/lang/Object", access: 0x0601, methods: [])
        let hierarchy = ClassHierarchy(classes: ["I": iface])
        let ctx = MethodContext(className: "T", methodName: "m", descriptor: "()V")
        let ab = try hierarchy.join(.object("I"), .object("U"), context: ctx, offset: 0)
        let ba = try hierarchy.join(.object("U"), .object("I"), context: ctx, offset: 0)
        #expect(ab == .object("I"))
        #expect(ba == .object("I"))
    }

    @Test("JDK 21+ List subtyping through SequencedCollection and immutable lists")
    func jdkListSubtyping() throws {
        guard let home = jdkHomeForHierarchyTests() else { return }
        let names = [
            "java/lang/Iterable",
            "java/util/Collection",
            "java/util/SequencedCollection",
            "java/util/List",
            "java/util/ImmutableCollections$ListN",
            "java/util/ImmutableCollections$AbstractImmutableList",
            "java/util/ImmutableCollections$AbstractImmutableCollection",
        ]
        let loaded = try JmodLoader.loadJavaBase(javaHome: home, binaryNames: names)
        var classes: [String: ClassFile] = [:]
        for item in loaded.classes {
            classes[item.binaryName] = try ClassFile.parse(item.data, source: item.entry)
        }
        let hierarchy = ClassHierarchy(classes: classes)
        #expect(hierarchy.isAssignable(
            from: .object("java/util/List"), to: .object("java/util/Collection")))
        #expect(hierarchy.isAssignable(
            from: .object("java/util/ImmutableCollections$ListN"), to: .object("java/util/List")))
        var partial = classes
        partial.removeValue(forKey: "java/util/ImmutableCollections$AbstractImmutableList")
        let broken = ClassHierarchy(classes: partial)
        #expect(!broken.isAssignable(
            from: .object("java/util/ImmutableCollections$ListN"), to: .object("java/util/List")))
    }
}

private func jdkHomeForHierarchyTests() -> String? {
    let fm = FileManager.default
    func hasJmod(_ home: String) -> Bool {
        fm.fileExists(atPath: (home as NSString).appendingPathComponent("jmods/java.base.jmod"))
    }
    if let env = ProcessInfo.processInfo.environment["JAVA_HOME"], hasJmod(env) {
        return env
    }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    proc.arguments = ["java", "-XshowSettings:properties", "-version"]
    let err = Pipe()
    proc.standardError = err
    proc.standardOutput = Pipe()
    do {
        try proc.run()
    } catch {
        return nil
    }
    proc.waitUntilExit()
    let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    for line in text.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("java.home"), let eq = trimmed.firstIndex(of: "=") else { continue }
        let home = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if hasJmod(home) { return home }
    }
    return nil
}
