import Foundation
import Testing

@testable import ClassFile
@testable import Analysis
@testable import Codegen

@Suite("What the code knows about the slots of a method")
struct SlotValuesTests {
    @Test("A value that was checked is not null wherever it goes, until the slot gets another")
    func copies() {
        var values = SlotValues()
        values.startBlock(knownLocal: nil)
        values.startInstruction()
        values.follow("  %lv1 = load i64, ptr %l3")
        values.follow("  store i64 %lv1, ptr %s0")
        values.startInstruction()
        values.follow("  %o2 = load i64, ptr %s0")
        #expect(!values.isNonNull("%o2"))
        values.setNonNull(value: "%o2")
        values.startInstruction()
        values.follow("  %lv3 = load i64, ptr %l3")
        #expect(values.isNonNull("%lv3"))
        values.startInstruction()
        values.follow("  store i64 0, ptr %l3")
        values.follow("  %lv4 = load i64, ptr %l3")
        #expect(!values.isNonNull("%lv4"))
    }

    @Test("Code that branches inside an instruction leaves nothing behind")
    func branches() {
        var values = SlotValues()
        values.startBlock(knownLocal: "%l0")
        values.startInstruction()
        values.follow("  %a1 = load i64, ptr %s1")
        values.passes("%NC5")
        values.follow("NC5:")
        values.setNonNull(value: "%a1")
        #expect(values.isNonNull("%a1"))
        values.follow("merge6:")
        #expect(!values.isNonNull("%a1"))
        values.follow("  %this7 = load i64, ptr %l0")
        #expect(values.isNonNull("%this7"))
        values.startBlock(knownLocal: nil)
        values.follow("  %this8 = load i64, ptr %l0")
        #expect(!values.isNonNull("%this8"))
    }
}

@Suite("Calls without a table")
struct OverrideIndexTests {
    private func file(_ name: String, extends superClass: String, flags: UInt16 = 0x0020, methods: [MethodInfo]) -> ClassFile {
        ClassFile(
            minorVersion: 0, majorVersion: 61, accessFlags: flags, thisClass: name, superClass: superClass,
            interfaces: [], fields: [], methods: methods, attributes: [], pool: ConstantPool(entries: [nil]),
            bootstrapMethods: [])
    }

    private func method(_ name: String, flags: UInt16 = 0x0001) -> MethodInfo {
        MethodInfo(accessFlags: flags, name: name, descriptor: "()V", attributes: [], code: nil)
    }

    @Test("Only what a class below declares counts, and private and static methods don't")
    func below() {
        let hierarchy = ClassHierarchy(classes: [
            "A": file("A", extends: "java/lang/Object", methods: [method("a"), method("b"), method("c")]),
            "B": file("B", extends: "A", methods: [method("a"), method("c", flags: 0x0002)]),
            "C": file("C", extends: "B", methods: [method("b", flags: 0x0009)]),
        ])
        let index = OverrideIndex(hierarchy: hierarchy) { _, _ in true }
        #expect(index.isOverridden(below: "A", name: "a", descriptor: "()V"))
        #expect(!index.isOverridden(below: "B", name: "a", descriptor: "()V"))
        #expect(!index.isOverridden(below: "A", name: "b", descriptor: "()V"))
        #expect(!index.isOverridden(below: "A", name: "c", descriptor: "()V"))
        #expect(!index.isOverridden(below: "A", name: "a", descriptor: "()I"))
    }

    @Test("The compiler knows every class that the runtime makes objects of")
    func runtimeClasses() throws {
        let runtime = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../runtime/spacebound_runtime.c").standardized
        let text = try String(contentsOf: runtime, encoding: .utf8)
        let interfaces: Set = ["java/lang/CharSequence", "java/lang/Comparable", "java/lang/annotation/Annotation"]
        var found = 0
        for part in text.components(separatedBy: "{CLASS_HEADER,").dropFirst() + text.components(separatedBy: "_class = {\n").dropFirst() {
            // A name in the code that fills in a class is not in quotes.
            guard let open = part.prefix(120).firstIndex(of: "\""),
                let close = part[part.index(after: open)...].firstIndex(of: "\"")
            else { continue }
            let name = String(part[part.index(after: open)..<close])
            guard isPlatformClassName(name), !["java/lang/reflect/Proxy"].contains(name) else { continue }
            found += 1
            let hierarchy = ClassHierarchy(classes: [
                name: file(name, extends: "java/lang/Object", flags: interfaces.contains(name) ? 0x0600 : 0x0020, methods: [])
            ])
            #expect(canHaveRuntimeObjects(name, hierarchy: hierarchy), "\(name)")
        }
        #expect(found > 100)
    }
}
