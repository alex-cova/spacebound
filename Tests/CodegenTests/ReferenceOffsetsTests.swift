import Analysis
import Testing

@testable import ClassFile
@testable import Codegen

private func cls(
    _ name: String, superClass: String = "java/lang/Object",
    fields: [(String, String, UInt16)]
) -> ClassFile {
    syntheticClassFile(from: LibClassMeta(
        name: name, superClass: superClass, interfaces: [],
        accessFlags: 0x0021,
        fields: fields.map { LibMember(name: $0.0, descriptor: $0.1, accessFlags: $0.2) },
        methods: []))
}

/// What the collector follows inside an instance. A missing offset frees a
/// live object, so every declared reference must appear.
@Suite("Reference maps")
struct ReferenceOffsetsTests {
    let hierarchy = ClassHierarchy(classes: [
        "Base": cls("Base", fields: [
            ("name", "Ljava/lang/String;", 0), ("count", "I", 0), ("wide", "J", 0),
            ("shared", "Ljava/lang/Object;", 0x0008),
        ]),
        "Derived": cls("Derived", superClass: "Base", fields: [
            ("items", "[I", 0), ("ratio", "D", 0),
        ]),
        "Hiding": cls("Hiding", superClass: "Base", fields: [
            ("name", "Ljava/lang/String;", 0)
        ]),
        "Plain": cls("Plain", fields: [("a", "I", 0), ("b", "J", 0)]),
        "Orphan": cls("Orphan", superClass: "lib/Unknown", fields: [
            ("a", "Ljava/lang/Object;", 0)
        ]),
    ])

    /// `field` is a layout key: `name:descriptor`.
    private func offset(_ field: String, in name: String) throws -> Int? {
        let context = MethodContext(className: name, methodName: "", descriptor: "")
        return try instanceLayout(of: name, hierarchy: hierarchy, context: context)
            .fields[field]?.byteOffset
    }

    @Test("Only instance reference fields are listed")
    func referencesOnly() throws {
        let name = try #require(try offset("name:Ljava/lang/String;", in: "Base"))
        #expect(referenceOffsets(of: "Base", hierarchy: hierarchy) == [name])
        #expect(referenceOffsets(of: "Plain", hierarchy: hierarchy) == [])
    }

    @Test("Inherited references and arrays are listed")
    func inherited() throws {
        let name = try #require(try offset("name:Ljava/lang/String;", in: "Derived"))
        let items = try #require(try offset("items:[I", in: "Derived"))
        #expect(referenceOffsets(of: "Derived", hierarchy: hierarchy) == [name, items].sorted())
    }

    @Test("A field that hides an inherited one adds a slot")
    func hidden() throws {
        let inherited = try #require(try offset("name:Ljava/lang/String;", in: "Base"))
        let own = try #require(try offset("name:Ljava/lang/String;", in: "Hiding"))
        #expect(inherited != own)
        #expect(referenceOffsets(of: "Hiding", hierarchy: hierarchy) == [inherited, own].sorted())
    }

    @Test("An unknown superclass means the whole object is scanned")
    func unknownSuperclass() {
        #expect(referenceOffsets(of: "Orphan", hierarchy: hierarchy) == nil)
    }
}
