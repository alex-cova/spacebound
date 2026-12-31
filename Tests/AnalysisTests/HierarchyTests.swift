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

    @Test("A class whose superclass is not loaded can extend anything")
    func unloadedSuperclass() {
        let known = hierarchyFixture().classes.all
        let lost = Asm().build(thisClass: "Lost", superClass: "Middle", methods: [])
        let hierarchy = ClassHierarchy(classes: known.merging(["Lost": lost]) { a, _ in a })
        #expect(hierarchy.isAssignable(from: .object("Derived"), to: .object("Base")))
        #expect(hierarchy.isAssignable(from: .object("Lost"), to: .object("Base")))
        #expect(!hierarchy.isAssignable(from: .object("Base"), to: .object("Derived")))
        #expect(!hierarchy.isAssignable(from: .object("Base"), to: .object("Lost")))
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

    @Test("invokeinterface skips private and static methods of superinterfaces")
    func interfaceSkipsHiddenMethods() {
        func interface(_ name: String, extends parents: [String], access: UInt16?) -> ClassFile {
            let methods = access.map {
                [Asm.AsmMethod(access: $0, name: "m", desc: "()I", maxStack: 1, maxLocals: 1, code: [0x03, 0xAC], handlers: [])]
            }
            return Asm().build(thisClass: name, interfaces: parents, access: 0x0601, methods: methods ?? [])
        }
        let parents = ["Default", "Hidden", "Static"]
        for order in [parents, parents.reversed()] {
            let hierarchy = ClassHierarchy(classes: [
                "Default": interface("Default", extends: [], access: 0x0001),
                "Hidden": interface("Hidden", extends: [], access: 0x0002),
                "Static": interface("Static", extends: [], access: 0x0009),
                "All": interface("All", extends: order, access: nil),
            ])
            guard case .found(let owner, _) = hierarchy.method(in: "All", name: "m", descriptor: "()I", kind: .interface)
            else { Issue.record("nothing found"); return }
            #expect(owner == "Default")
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

    @Test("Runtime-implemented classes have known supertypes")
    func runtimeClassAssignability() {
        let hierarchy = ClassHierarchy()
        #expect(!hierarchy.isClassAssignable(from: "java/lang/Integer", to: "java/lang/String"))
        #expect(!hierarchy.isClassAssignable(from: "java/lang/String", to: "java/lang/Integer"))
        #expect(hierarchy.isClassAssignable(from: "java/lang/Integer", to: "java/lang/Number"))
        #expect(hierarchy.isClassAssignable(from: "java/lang/String", to: "java/lang/CharSequence"))
        #expect(hierarchy.isClassAssignable(from: "java/lang/Integer", to: "java/io/Serializable"))
    }

    @Test("JDK 21+ List subtyping through SequencedCollection and immutable lists")
    func jdkListSubtyping() throws {
        let home = try #require(jdkHomeForHierarchyTests())
        let names = [
            "java/lang/Iterable",
            "java/util/Collection",
            "java/util/SequencedCollection",
            "java/util/List",
            "java/util/ImmutableCollections$ListN",
            "java/util/ImmutableCollections$AbstractImmutableList",
            "java/util/ImmutableCollections$AbstractImmutableCollection",
        ]
        let platform = try openPlatform(javaHome: home, source: .auto)
        var classes: [String: ClassFile] = [:]
        for name in names {
            let data = try #require(try platform.readClass(name, in: "java.base"))
            classes[name] = try ClassFile.parse(data, source: name)
        }
        let hierarchy = ClassHierarchy(classes: classes)
        #expect(hierarchy.isAssignable(
            from: .object("java/util/List"), to: .object("java/util/Collection")))
        #expect(hierarchy.isAssignable(
            from: .object("java/util/ImmutableCollections$ListN"), to: .object("java/util/List")))
        var partial = classes
        partial.removeValue(forKey: "java/util/ImmutableCollections$AbstractImmutableList")
        let broken = ClassHierarchy(classes: partial)
        // Without the class between them, nothing shows that a `ListN` is not a `List`.
        #expect(broken.isAssignable(
            from: .object("java/util/ImmutableCollections$ListN"), to: .object("java/util/List")))
        #expect(!broken.isAssignable(
            from: .object("java/util/Collection"), to: .object("java/util/ImmutableCollections$ListN")))
    }
}

private func jdkHomeForHierarchyTests() -> String? {
    let fm = FileManager.default
    func hasClasses(_ home: String) -> Bool {
        ["lib/modules", "jmods/java.base.jmod"].contains {
            fm.fileExists(atPath: (home as NSString).appendingPathComponent($0))
        }
    }
    if let env = ProcessInfo.processInfo.environment["JAVA_HOME"], hasClasses(env) {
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
        if hasClasses(home) { return home }
    }
    return nil
}
