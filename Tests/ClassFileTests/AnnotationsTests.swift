import Foundation
import Testing

@testable import ClassFile

/// Hand-encoded `RuntimeVisibleAnnotations` attributes: one `@Route("/hi")`
/// plus every member shape, mirroring DisassemblerTests' byte style.
private func routePool() -> ConstantPool {
    let entries: [ConstantPoolEntry?] = [
        nil, // 0: always nil
        .utf8("LRoute;"), // 1: annotation type descriptor
        .utf8("value"), // 2: member name
        .utf8("/hi"), // 3: `s` points at Utf8 directly (JVMS 4.7.16.1)
        .utf8("count"), // 4
        .integer(7), // 5
        .utf8("target"), // 6
        .utf8("Ljava/lang/String;"), // 7
        .utf8("kind"), // 8
        .utf8("Lcom/Foo$Kind;"), // 9
        .utf8("FIRST"), // 10
    ]
    return ConstantPool(entries: entries)
}

private func annoBytes(_ body: [UInt8]) -> Data {
    Data(body)
}

@Suite("Runtime annotations")
struct AnnotationsTests {
    @Test("String member parses with binary type name")
    func stringMember() throws {
        // u2 count=1; u2 type=1; u2 pairs=1; u2 name=2; u1 's'; u2 const=3.
        let bytes: [UInt8] = [0, 1, 0, 1, 0, 1, 0, 2, 0x73, 0, 3]
        let annos = try runtimeAnnotations(
            of: [AttributeInfo(name: "RuntimeVisibleAnnotations", data: annoBytes(bytes))],
            pool: routePool(), source: "test")
        #expect(annos.count == 1)
        #expect(annos[0].type == "Route")
        #expect(annos[0].members.count == 1)
        #expect(annos[0].members[0].name == "value")
        if case .string(let s) = annos[0].members[0].value {
            #expect(s == "/hi")
        } else {
            Issue.record("expected a string member")
        }
    }

    @Test("Primitive, class, and enum members parse")
    func otherMembers() throws {
        // pairs: count=I#5, target=c#7, kind=e#9.#10.
        let bytes: [UInt8] = [
            0, 1, 0, 1, 0, 3,
            0, 4, 0x49, 0, 5,
            0, 6, 0x63, 0, 7,
            0, 8, 0x65, 0, 9, 0, 10,
        ]
        let annos = try runtimeAnnotations(
            of: [AttributeInfo(name: "RuntimeVisibleAnnotations", data: annoBytes(bytes))],
            pool: routePool(), source: "test")
        #expect(annos.count == 1)
        let members = annos[0].members
        #expect(members.count == 3)
        if case .primitive(let tag, let bits) = members[0].value {
            #expect(tag == UInt8(ascii: "I"))
            #expect(bits == 7)
        } else {
            Issue.record("expected a primitive member")
        }
        if case .className(let name) = members[1].value {
            #expect(name == "Ljava/lang/String;")
        } else {
            Issue.record("expected a class member")
        }
        if case .enumConst(let type, let name) = members[2].value {
            #expect(type == "com/Foo$Kind")
            #expect(name == "FIRST")
        } else {
            Issue.record("expected an enum member")
        }
    }

    @Test("Invisible annotations are skipped")
    func invisibleSkipped() throws {
        let bytes: [UInt8] = [0, 1, 0, 1, 0, 1, 0, 2, 0x73, 0, 4]
        let annos = try runtimeAnnotations(
            of: [AttributeInfo(name: "RuntimeInvisibleAnnotations", data: annoBytes(bytes))],
            pool: routePool(), source: "test")
        #expect(annos.isEmpty)
    }

    @Test("Truncated bytes fail loudly")
    func truncatedFails() {
        let bytes: [UInt8] = [0, 1, 0, 1]
        #expect(throws: ClassFileError.self) {
            try runtimeAnnotations(
                of: [AttributeInfo(name: "RuntimeVisibleAnnotations", data: annoBytes(bytes))],
                pool: routePool(), source: "test")
        }
    }
}
