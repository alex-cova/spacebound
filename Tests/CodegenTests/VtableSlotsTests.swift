import Testing
import Analysis

@testable import Codegen
@testable import ClassFile

private func meta(
    _ name: String, superClass: String? = "java/lang/Object", methods: [String]
) -> ClassFile {
    syntheticClassFile(from: LibClassMeta(
        name: name, superClass: superClass, interfaces: [],
        accessFlags: 0x0021,
        fields: [],
        methods: methods.map { LibMember(name: $0, descriptor: "()I", accessFlags: 0x0001) }))
}

@Suite("Vtable slot numbering")
struct VtableSlotsTests {
    @Test("Reserved slots come first, new methods append sorted")
    func reservedPrefix() {
        // Library table (as recorded in its .sbmeta).
        let lib: [(name: String, descriptor: String)] = [
            ("area", "()I"), ("describe", "()I"),
        ]
        // App adds Square.diag plus an override of area.
        let libShape = meta("geo/Shape", methods: ["area", "describe"])
        let appSquare = meta("geo/Square", superClass: "geo/Shape", methods: ["area", "diag"])
        let slots = vtableSlots(
            classes: ["geo/Shape": libShape, "geo/Square": appSquare], reserved: lib)
        #expect(slots.map(\.name) == ["area", "describe", "diag"])
    }

    @Test("Without reservation the table is fully sorted")
    func unreservedSorted() {
        let a = meta("A", methods: ["zeta", "alpha"])
        let slots = vtableSlots(classes: ["A": a])
        #expect(slots.map(\.name) == ["alpha", "zeta"])
    }

    @Test("Duplicate reservations collapse to first occurrence")
    func reservedDedup() {
        let a = meta("A", methods: ["area"])
        let reserved: [(name: String, descriptor: String)] = [("area", "()I"), ("area", "()I")]
        let slots = vtableSlots(classes: ["A": a], reserved: reserved)
        #expect(slots.map(\.name) == ["area"])
    }
}

@Suite("Shared vtable numbers")
struct SharedVtableNumberTests {
    private func numbers(_ files: [ClassFile]) -> [String: Int] {
        let classes = Dictionary(uniqueKeysWithValues: files.map { ($0.thisClass, $0) })
        return sharedVtableNumbers(slots: vtableSlots(classes: classes), hierarchy: ClassHierarchy(classes: classes))
    }

    @Test("Unrelated classes use the same numbers")
    func unrelated() {
        let numbers = numbers([meta("A", methods: ["a", "b"]), meta("B", methods: ["c", "d"])])
        #expect(Set(numbers.values) == [0, 1])
        #expect(numbers["a\n()I"] != numbers["b\n()I"])
        #expect(numbers["c\n()I"] != numbers["d\n()I"])
    }

    @Test("Methods of one object differ, wherever they are declared")
    func inherited() {
        let interface = syntheticClassFile(from: LibClassMeta(
            name: "I", superClass: "java/lang/Object", interfaces: [], accessFlags: 0x0601, fields: [],
            methods: [LibMember(name: "i", descriptor: "()I", accessFlags: 0x0401)]))
        let child = syntheticClassFile(from: LibClassMeta(
            name: "Child", superClass: "Base", interfaces: ["I"], accessFlags: 0x0021, fields: [],
            methods: [LibMember(name: "own", descriptor: "()I", accessFlags: 0x0001)]))
        let numbers = numbers([interface, meta("Base", methods: ["base"]), child])
        #expect(Set(numbers.values).count == 3)
    }

    @Test("What the runtime looks up on any object has a number of its own")
    func universal() {
        let numbers = numbers([
            meta("A", methods: ["hashCode"]), meta("B", methods: ["b"]), meta("C", methods: ["c"]),
        ])
        #expect(numbers["hashCode\n()I"] == 0)
        #expect(numbers["b\n()I"] == 1)
        #expect(numbers["c\n()I"] == 1)
    }

    @Test("Pinned pack numbers stay exact and new signatures are above them")
    func pinned() {
        let files = [meta("A", methods: ["a"]), meta("B", methods: ["b"])]
        let classes = Dictionary(uniqueKeysWithValues: files.map { ($0.thisClass, $0) })
        let slots = vtableSlots(classes: classes)
        let pinned = ["a\n()I": 7]
        let result = sharedVtableNumbers(
            slots: slots, hierarchy: ClassHierarchy(classes: classes), pinnedNumbers: pinned)
        #expect(result["a\n()I"] == 7)
        #expect((result["b\n()I"] ?? -1) > 7)
    }
}

@Suite("Concrete vtable slots")
struct ConcreteSlotTests {
    @Test("A concrete library class does not provide an inherited abstract method")
    func omittedOverrideIsMissing() {
        let base = syntheticClassFile(from: LibClassMeta(
            name: "java/util/AbstractList", superClass: "java/lang/Object", interfaces: [],
            accessFlags: 0x0401,
            fields: [],
            methods: [
                LibMember(name: "get", descriptor: "(I)Ljava/lang/Object;", accessFlags: 0x0401)
            ]))
        let list = syntheticClassFile(from: LibClassMeta(
            name: "java/util/ArrayList", superClass: "java/util/AbstractList", interfaces: [],
            accessFlags: 0x0021,
            fields: [],
            methods: [
                LibMember(name: "add", descriptor: "(Ljava/lang/Object;)Z", accessFlags: 0x0001)
            ]))
        let hierarchy = ClassHierarchy(classes: [
            "java/util/AbstractList": base,
            "java/util/ArrayList": list,
        ])
        let libs: Set<String> = ["java/util/AbstractList", "java/util/ArrayList"]
        #expect(concreteSlotProvided(
            hierarchy: hierarchy, start: "java/util/ArrayList",
            name: "add", descriptor: "(Ljava/lang/Object;)Z", libs: libs))
        #expect(!concreteSlotProvided(
            hierarchy: hierarchy, start: "java/util/ArrayList",
            name: "get", descriptor: "(I)Ljava/lang/Object;", libs: libs))
        #expect(concreteSlotProvided(
            hierarchy: hierarchy, start: "java/util/ArrayList",
            name: "toString", descriptor: "()Ljava/lang/String;", libs: libs))
    }

    @Test("Bytecode in this compilation provides the slot")
    func compiledBodyProvides() {
        let method = MethodInfo(
            accessFlags: 0x0001, name: "run", descriptor: "()V", attributes: [],
            code: CodeAttribute(
                maxStack: 0, maxLocals: 0, code: [0xB1], instructions: [],
                exceptionTable: [], attributes: []))
        let app = ClassFile(
            minorVersion: 0, majorVersion: 61, accessFlags: 0x0021,
            thisClass: "App", superClass: "java/lang/Object", interfaces: [],
            fields: [], methods: [method], attributes: [],
            pool: ConstantPool(entries: [nil]), bootstrapMethods: [])
        let hierarchy = ClassHierarchy(classes: ["App": app])
        #expect(concreteSlotProvided(
            hierarchy: hierarchy, start: "App", name: "run", descriptor: "()V", libs: []))
    }

    @Test("A unique interface default provides the slot")
    func interfaceDefaultProvides() {
        let greeter = syntheticClassFile(from: LibClassMeta(
            name: "Greeter", superClass: "java/lang/Object", interfaces: [],
            accessFlags: 0x0601, fields: [],
            methods: [LibMember(name: "value", descriptor: "()I", accessFlags: 0x0001)]))
        let impl = syntheticClassFile(from: LibClassMeta(
            name: "Impl", superClass: "java/lang/Object", interfaces: ["Greeter"],
            accessFlags: 0x0021, fields: [], methods: []))
        let hierarchy = ClassHierarchy(classes: ["Greeter": greeter, "Impl": impl])
        #expect(concreteSlotProvided(
            hierarchy: hierarchy, start: "Impl", name: "value", descriptor: "()I",
            libs: ["Greeter"]))
        #expect(!concreteSlotProvided(
            hierarchy: hierarchy, start: "Impl", name: "value", descriptor: "()I", libs: []))
    }

    @Test("The more specific interface default wins")
    func moreSpecificDefault() {
        let base = syntheticClassFile(from: LibClassMeta(
            name: "Base", superClass: "java/lang/Object", interfaces: [],
            accessFlags: 0x0601, fields: [],
            methods: [LibMember(name: "value", descriptor: "()I", accessFlags: 0x0001)]))
        let child = syntheticClassFile(from: LibClassMeta(
            name: "Child", superClass: "java/lang/Object", interfaces: ["Base"],
            accessFlags: 0x0601, fields: [],
            methods: [LibMember(name: "value", descriptor: "()I", accessFlags: 0x0001)]))
        let impl = syntheticClassFile(from: LibClassMeta(
            name: "Impl", superClass: "java/lang/Object", interfaces: ["Child"],
            accessFlags: 0x0021, fields: [], methods: []))
        let hierarchy = ClassHierarchy(classes: [
            "Base": base, "Child": child, "Impl": impl,
        ])
        let libs: Set<String> = ["Base", "Child"]
        #expect(interfaceDefaultProvider(
            hierarchy: hierarchy, start: "Impl", name: "value", descriptor: "()I", libs: libs)?
            .className == "Child")
    }

    @Test("Two unrelated defaults leave the slot empty")
    func ambiguousDefaults() {
        func iface(_ name: String) -> ClassFile {
            syntheticClassFile(from: LibClassMeta(
                name: name, superClass: "java/lang/Object", interfaces: [],
                accessFlags: 0x0601, fields: [],
                methods: [LibMember(name: "value", descriptor: "()I", accessFlags: 0x0001)]))
        }
        let impl = syntheticClassFile(from: LibClassMeta(
            name: "Impl", superClass: "java/lang/Object", interfaces: ["A", "B"],
            accessFlags: 0x0021, fields: [], methods: []))
        let hierarchy = ClassHierarchy(classes: [
            "A": iface("A"), "B": iface("B"), "Impl": impl,
        ])
        #expect(interfaceDefaultProvider(
            hierarchy: hierarchy, start: "Impl", name: "value", descriptor: "()I",
            libs: ["A", "B"]) == nil)
        #expect(!concreteSlotProvided(
            hierarchy: hierarchy, start: "Impl", name: "value", descriptor: "()I",
            libs: ["A", "B"]))
    }

    @Test("An abstract class method overrides an interface default")
    func abstractOverridesDefault() {
        let greeter = syntheticClassFile(from: LibClassMeta(
            name: "Greeter", superClass: "java/lang/Object", interfaces: [],
            accessFlags: 0x0601, fields: [],
            methods: [LibMember(name: "value", descriptor: "()I", accessFlags: 0x0001)]))
        let mid = syntheticClassFile(from: LibClassMeta(
            name: "Mid", superClass: "java/lang/Object", interfaces: ["Greeter"],
            accessFlags: 0x0401, fields: [],
            methods: [LibMember(name: "value", descriptor: "()I", accessFlags: 0x0401)]))
        let impl = syntheticClassFile(from: LibClassMeta(
            name: "Impl", superClass: "Mid", interfaces: [],
            accessFlags: 0x0021, fields: [], methods: []))
        let hierarchy = ClassHierarchy(classes: [
            "Greeter": greeter, "Mid": mid, "Impl": impl,
        ])
        #expect(!concreteSlotProvided(
            hierarchy: hierarchy, start: "Impl", name: "value", descriptor: "()I",
            libs: ["Greeter", "Mid"]))
    }
}
