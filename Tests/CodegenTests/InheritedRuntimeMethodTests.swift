import Analysis
import Testing

@testable import ClassFile
@testable import Codegen

private let message = "()Ljava/lang/String;"

private func type(
    _ name: String, superClass: String?, fields: [LibMember] = [], methods: [LibMember] = []
) -> ClassFile {
    syntheticClassFile(from: LibClassMeta(
        name: name, superClass: superClass, interfaces: [],
        accessFlags: 0x0021, fields: fields, methods: methods))
}

@Suite("Methods inherited from Throwable and Enum")
struct InheritedRuntimeMethodTests {
    private let hierarchy: ClassHierarchy = {
        let getMessage = LibMember(name: "getMessage", descriptor: message, accessFlags: 1)
        let getDeclaringClass = LibMember(
            name: "getDeclaringClass", descriptor: "()Ljava/lang/Class;", accessFlags: 1)
        var hierarchy = ClassHierarchy()
        hierarchy.add(type("app/Plain", superClass: "java/lang/IllegalStateException"))
        hierarchy.add(type("app/Coded", superClass: "java/lang/Exception", methods: [getMessage]))
        hierarchy.add(type("app/Special", superClass: "app/Coded"))
        hierarchy.add(type("app/Letter", superClass: "java/lang/Object", methods: [getMessage, getDeclaringClass]))
        hierarchy.add(type("app/Color", superClass: "java/lang/Enum"))
        return hierarchy
    }()

    private func owner(_ owner: String, _ name: String, _ descriptor: String, isSpecial: Bool = false) -> String {
        runtimeOwner(
            owner: owner, name: name, descriptor: descriptor, isSpecial: isSpecial, hierarchy: hierarchy)
    }

    @Test("Inherited methods run in the runtime")
    func inherited() {
        #expect(owner("app/Plain", "getMessage", message) == "java/lang/Throwable")
        #expect(owner("app/Plain", "toString", message) == "java/lang/Throwable")
        #expect(owner("app/Special", "getCause", "()Ljava/lang/Throwable;") == "java/lang/Throwable")
        #expect(owner("app/Color", "getDeclaringClass", "()Ljava/lang/Class;") == "java/lang/Enum")
    }

    @Test("A class keeps a method it declares or inherits from the program")
    func declared() {
        #expect(owner("app/Coded", "getMessage", message) == "app/Coded")
        #expect(owner("app/Special", "getMessage", message, isSpecial: true) == "app/Special")
        #expect(owner("app/Letter", "getMessage", message) == "app/Letter")
        #expect(owner("app/Letter", "getDeclaringClass", "()Ljava/lang/Class;") == "app/Letter")
    }

    @Test("Hooks do not claim methods that only share a name")
    func hooks() {
        #expect(isInheritedRuntimeMethod(owner: "java/lang/Error", name: "getMessage", descriptor: message))
        #expect(!isInheritedRuntimeMethod(owner: "app/Letter", name: "getMessage", descriptor: message))
        #expect(!isIntrinsic(owner: "app/Coded", name: "getMessage", descriptor: message, isStatic: false))
    }

    @Test("Only exceptions get Throwable's vtable entries")
    func vtable() {
        func entry(_ name: String) -> String? {
            throwableDefault(of: name, name: "getMessage", descriptor: message, hierarchy: hierarchy)
        }
        #expect(entry("app/Special") == "spacebound_exception_get_message")
        #expect(entry("app/Letter") == nil)
        #expect(entry("app/Color") == nil)
    }
}

@Suite("Weak references in the reference map")
struct WeakReferenceOffsetTests {
    private let hierarchy: ClassHierarchy = {
        var hierarchy = ClassHierarchy()
        hierarchy.add(type("java/lang/Object", superClass: nil))
        hierarchy.add(type("java/lang/ref/Reference", superClass: "java/lang/Object", fields: [
            LibMember(name: "referent", descriptor: "Ljava/lang/Object;", accessFlags: 0),
            LibMember(name: "queue", descriptor: "Ljava/lang/ref/ReferenceQueue;", accessFlags: 0),
        ]))
        hierarchy.add(type("java/lang/ref/SoftReference", superClass: "java/lang/ref/Reference"))
        hierarchy.add(type("java/lang/ref/WeakReference", superClass: "java/lang/ref/Reference"))
        hierarchy.add(type("app/Entry", superClass: "java/lang/ref/WeakReference", fields: [
            LibMember(name: "referent", descriptor: "Ljava/lang/Object;", accessFlags: 0)
        ]))
        return hierarchy
    }()

    @Test("Subclasses keep the offsets of Reference, not of their own fields")
    func weak() throws {
        let base = try #require(weakReferenceOffsets(of: "java/lang/ref/WeakReference", hierarchy: hierarchy))
        let entry = try #require(weakReferenceOffsets(of: "app/Entry", hierarchy: hierarchy))
        #expect(base == entry)
        #expect(base.referent != base.queue)
        // The strong map still lists the subclass's own field.
        #expect(referenceOffsets(of: "app/Entry", hierarchy: hierarchy)?.count == 3)
    }

    @Test("Soft references are flagged, with the offsets of Reference")
    func soft() throws {
        let soft = try #require(weakReferenceOffsets(of: "java/lang/ref/SoftReference", hierarchy: hierarchy))
        let weak = try #require(weakReferenceOffsets(of: "java/lang/ref/WeakReference", hierarchy: hierarchy))
        #expect(soft.soft && !weak.soft)
        #expect(soft.referent == weak.referent && soft.queue == weak.queue)
        #expect(weakReferenceOffsets(of: "java/lang/Object", hierarchy: hierarchy) == nil)
    }
}
