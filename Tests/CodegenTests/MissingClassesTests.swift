import Analysis
import Testing

@testable import ClassFile
@testable import Codegen

private func type(
    _ name: String, superClass: String = "java/lang/Object", interfaces: [String] = []
) -> ClassFile {
    syntheticClassFile(from: LibClassMeta(
        name: name, superClass: superClass, interfaces: interfaces,
        accessFlags: 0x0021, fields: [], methods: []))
}

@Suite("Missing classes")
struct MissingClassesTests {
    private let missing: MissingClasses = {
        var hierarchy = ClassHierarchy()
        hierarchy.add(type("app/Plain"))
        hierarchy.add(type("app/Ear", superClass: "app/Plain", interfaces: ["opt/Listener"]))
        hierarchy.add(type("app/LoudEar", superClass: "app/Ear", interfaces: ["opt/Other"]))
        hierarchy.add(type("app/Task", interfaces: ["java/util/concurrent/ForkJoinTask"]))
        return MissingClasses(hierarchy: hierarchy, provided: { $0 == "app/Rejected" })
    }()

    @Test("Only classes nothing provides are missing")
    func direct() {
        #expect(missing.cause(ofLoading: "opt/Widget") == "opt/Widget")
        #expect(missing.cause(ofLoading: "app/Plain") == nil)
        // Gaps in the JDK support and rejected inputs keep their diagnostic.
        #expect(missing.cause(ofLoading: "java/util/WeakHashMap") == nil)
        #expect(missing.cause(ofLoading: "app/Rejected") == nil)
        #expect(missing.cause(ofLoading: "app/Task") == nil)
    }

    @Test("A class fails with the first supertype that cannot load")
    func supertypes() {
        #expect(missing.cause(ofLoading: "app/Ear") == "opt/Listener")
        #expect(missing.cause(ofLoading: "app/LoudEar") == "opt/Listener")
    }

    @Test("Arrays report their own name when the element is missing")
    func arrays() {
        #expect(missing.cause(ofLoading: "[[Lopt/Widget;") == "[[Lopt/Widget;")
        #expect(missing.cause(ofLoading: "[Lapp/Ear;") == "opt/Listener")
        #expect(missing.cause(ofLoading: "[I") == nil)
    }

    @Test("Descriptors resolve parameters first, then the return type")
    func descriptors() {
        #expect(missing.cause(ofDescriptor: "(ILapp/Plain;[Lopt/A;)Lopt/B;") == "[Lopt/A;")
        #expect(missing.cause(ofDescriptor: "(J)Lopt/B;") == "opt/B")
        #expect(missing.cause(ofDescriptor: "(Ljava/lang/String;D)V") == nil)
    }

    @Test("Builds that do not ask for it have no missing classes")
    func disabled() {
        #expect(MissingClasses.none.cause(ofLoading: "opt/Widget") == nil)
    }
}
