import Analysis
import Foundation
import SpaceboundTestSupport
import Testing

@testable import ClassFile
@testable import Driver

private typealias Method = (name: String, descriptor: String, access: UInt16)

private func classFile(
    _ name: String, _ methods: [Method] = [], extends superclass: String? = "java/lang/Object", implements: [String] = [],
    access: UInt16 = 0x0021, fields: [Method] = []
) -> ClassFile {
    let made = Asm().build(
        thisClass: name,
        methods: methods.map {
            Asm.AsmMethod(access: $0.access, name: $0.name, desc: $0.descriptor, maxStack: 0, maxLocals: 8, code: [0xB1])
        })
    return ClassFile(
        minorVersion: 0, majorVersion: 61, accessFlags: access, thisClass: name, superClass: superclass,
        interfaces: implements,
        fields: fields.map { FieldInfo(accessFlags: $0.access, name: $0.name, descriptor: $0.descriptor, attributes: []) },
        methods: made.methods, attributes: [], pool: made.pool, bootstrapMethods: [])
}

private let publicStatic: UInt16 = 0x0009
private let node = "Lorg/tree/Node;"

private let inputs: [String: ClassFile] = Dictionary(uniqueKeysWithValues: [
    classFile("com/example/Text", [
        ("<clinit>", "()V", 0x0008),
        ("<init>", "()V", 0x0001),
        ("trim", "(Ljava/lang/String;)Ljava/lang/String;", publicStatic),
        ("trim", "(Ljava/lang/String;I)Ljava/lang/String;", publicStatic),
        ("mix", "(ZBCSIJFD[BLjava/lang/String;)V", publicStatic),
        ("made", "()I", 0x1009),
        ("hidden", "()I", 0x0008),
        ("lost", "(Lcom/example/None;)V", publicStatic),
    ]),
    classFile("org/other/Text", [("size", "()I", publicStatic)]),
    classFile("com/example/Data", [("size", "()I", publicStatic)]),
    classFile("com/example/Out$In", [("$get", "()I", publicStatic)]),
    classFile("com/example/Empty"),
    // A tree of objects, which `Tree` alone leads to.
    classFile("org/tree/Tree", [("parse", "([Ljava/lang/String;)Lorg/tree/Leaf;", publicStatic)]),
    classFile("org/tree/Node", [
        ("next", "()\(node)", 0x0001), ("add", "(Lorg/tree/Leaf;)V", 0x0001), ("name", "()Ljava/lang/String;", 0x0001),
        ("equals", "(Ljava/lang/Object;)Z", 0x0001), ("of", "()\(node)", publicStatic),
    ], access: 0x0421),
    classFile("org/tree/Leaf", [
        ("<init>", "(I)V", 0x0001), ("next", "()Lorg/tree/Leaf;", 0x0001), ("add", "(\(node))V", 0x0001),
        ("name", "()Ljava/lang/String;", 0x0001), ("of", "()Lorg/tree/Leaf;", publicStatic),
        ("all", "()Ljava/util/List;", 0x0001), ("at", "(Ljava/net/URL;)V", 0x0001), ("size", "()I", 0x0001),
    ], extends: "org/tree/Node", implements: ["org/tree/Named"], fields: [
        ("size", "I", 0x0001), ("depth", "I", 0x0001), ("ROOT", node, 0x0019), ("secret", "I", 0x0002),
    ]),
    classFile("org/tree/Named", [("title", "()Ljava/lang/String;", 0x0001)], access: 0x0601),
].map { ($0.thisClass, $0) })

private let platform: [String: ClassFile] = Dictionary(uniqueKeysWithValues: [
    classFile("java/lang/Object", extends: nil),
    classFile("java/lang/Math", [("abs", "(I)I", publicStatic), ("fma", "(FFF)F", publicStatic)]),
    classFile("java/lang/Iterable", [("iterator", "()Ljava/util/Iterator;", 0x0401)], access: 0x0601),
    classFile("java/util/Iterator", [("next", "()Ljava/lang/Object;", 0x0401)], access: 0x0601),
    classFile("java/util/Collection", [
        ("size", "()I", 0x0401), ("stream", "()Ljava/util/stream/Stream;", 0x0001),
    ], implements: ["java/lang/Iterable"], access: 0x0601),
    classFile("java/util/List", [
        ("of", "()Ljava/util/List;", publicStatic), ("addAll", "(Ljava/util/Collection;)Z", 0x0401),
    ], implements: ["java/util/Collection"], access: 0x0601),
    classFile("java/util/stream/Stream", [("count", "()J", 0x0401)], access: 0x0601),
    classFile("java/net/URL", [("getHost", "()Ljava/lang/String;", 0x0001)]),
    classFile("java/lang/String", implements: ["java/lang/CharSequence"]),
    classFile("java/lang/CharSequence", [("length", "()I", 0x0401)], access: 0x0601),
].map { ($0.thisClass, $0) })

private func exports(_ options: String...) throws -> ExportedAPI {
    try exportedAPI(options, module: "Lib", isMissing: { method, _ in method.name == "fma" }) { name in
        inputs[name].map { ($0, true) } ?? platform[name].map { ($0, false) }
    }
}

@Suite("Libraries for Swift")
struct SwiftLibraryTests {
    @Test("A class with static members only")
    func classes() throws {
        let found = try exports("com.example.Text")
        #expect(found.methods.map(\.cName) == ["CLib_Text_trim_String", "CLib_Text_trim_String_int", "CLib_Text_mix"])
        #expect(found.methods[2].parameters.map(\.type) == [
            .boolean, .byte, .char, .short, .int, .long, .float, .double, .numbers(.byte), .string,
        ])
        #expect(found.methods[2].returns == nil)
        #expect(!found.hasObjects && found.bridges.isEmpty)
        #expect(found.skipped == ["com.example.Text.lost(com.example.None): there is no class com.example.None"])
        #expect(swiftSource(found, name: "Lib").contains("public enum Text {"))
    }

    @Test("A method alone, all of its overloads or one")
    func methods() throws {
        #expect(try exports("com.example.Text.trim").methods.count == 2)
        let one = try exports("com.example.Text.trim(Ljava/lang/String;I)Ljava/lang/String;").methods
        #expect(one.map(\.signature) == ["String com.example.Text.trim(String arg0, int arg1)"])
        #expect(one[0].cName == "CLib_Text_trim")
        // Named twice, it is there once.
        #expect(try exports("com.example.Text.trim", "com.example.Text").methods.count == 3)
    }

    @Test("What can't be exported is an error if nothing else is", arguments: [
        ("com.example.Text.lost", "there is no class com.example.None"),
        ("com.example.Text.hidden", "com.example.Text.hidden() is not public"),
        ("com.example.Text.none", "nothing there can be exported"),
        ("com.example.Empty", "nothing there can be exported"),
        ("com.example.None", "no such class or method"),
        ("java.lang.Math.fma", "java.lang.Math.fma(float, float, float) is not one that Swift can call"),
    ])
    func problems(option: String, text: String) {
        #expect(performing: { try exports(option) }, throws: { "\($0)".contains(text) })
    }

    @Test("Names that two classes or Swift itself would share")
    func names() throws {
        let found = try exports("com.example.Text", "org.other.Text", "com.example.Data", "com.example.Out$In", "java.lang.Math")
        #expect(Set(found.classes.map { $0.path.joined(separator: ".") }) == [
            "com_example_Text", "org_other_Text", "JavaData", "Out_In", "JavaMath",
        ])
        #expect(found.methods.contains { $0.cName == "CLib_Out_In__get" })
        #expect(Set(found.methods.map(\.cName)).count == found.methods.count)
    }

    @Test("A class brings the types of its members")
    func types() throws {
        let found = try exports("org.tree.Tree")
        #expect(Set(found.classes.map(\.name)) == [
            "org/tree/Tree", "org/tree/Leaf", "org/tree/Node", "java/util/List", "java/util/Collection", "java/lang/Iterable",
            "java/util/Iterator", "java/net/URL",
        ])
        let leaf = try #require(found.find("org/tree/Leaf"))
        #expect(leaf.superclass == "org/tree/Node")
        func members(_ name: String) -> [String] { found.methods.filter { $0.owner == name }.map(\.signature) }
        // No type names `Named`, so its method is one of `Leaf`. A URL is only
        // to pass on, and a stream isn't there at all.
        #expect(members("org/tree/Leaf").contains("String org.tree.Leaf.title()"))
        #expect(members("java/net/URL").isEmpty)
        #expect(members("java/util/Collection") == ["int java.util.Collection.size()", "java.util.Iterator java.util.Collection.iterator()"])
        #expect(members("org/tree/Tree") == ["org.tree.Leaf org.tree.Tree.parse(String[] arg0)"])
        // A method alone doesn't.
        let alone = try exports("org.tree.Tree.parse")
        #expect(alone.classes.map(\.name) == ["org/tree/Tree", "org/tree/Leaf"])
        #expect(alone.methods.filter { $0.kind != .support }.count == 1)
    }

    @Test("Superclasses in Swift")
    func superclasses() throws {
        let found = try exports("org.tree.Tree", "org.tree.Named")
        let source = swiftSource(found, name: "Lib")
        for line in [
            "public class Leaf: Node, NamedProtocol, @unchecked Sendable {",
            "public class Named: JavaObject, NamedProtocol, @unchecked Sendable {",
            // More specific than that of the superclass, and one that isn't.
            "public override func next() throws -> Leaf! {",
            "public override class func of() throws -> Leaf! {",
            // Swift would take it for an override of `add(_: Leaf?)`.
            "public func add<__Object: Node>(_ arg0: __Object?) throws {",
            "public init(_ arg0: Int32) throws {",
            "public func all() throws -> JavaList! {",
            "public class func parse(_ arg0: [String?]?) throws -> Leaf! {".replacingOccurrences(of: "class func", with: "static func"),
            "public class var ROOT: Node! {",
            "public var depth: Int32 {",
        ] { #expect(source.contains(line), "\(line)") }
        let leaf = found.methods.filter { $0.owner == "org/tree/Leaf" }
        // `Node` has it, and calls that of the object's class.
        #expect(!leaf.contains { $0.ref.name == "name" || $0.ref.name == "equals" || $0.ref.name == "secret" })
        #expect(found.skipped == ["org.tree.Leaf.size: Swift has something else with this name"])
        // They go through bytecode, except for static methods of the inputs.
        let next = try #require(leaf.first { $0.ref.name == "next" })
        #expect(next.callee.className == "spacebound/swift/org/tree/Leaf")
        #expect(next.callee.descriptor == "(Lorg/tree/Leaf;)Lorg/tree/Leaf;")
        #expect(leaf.first { $0.ref.name == "of" }?.callee == leaf.first { $0.ref.name == "of" }?.ref)
        let bridge = try #require(found.bridges.first { $0.thisClass == next.callee.className })
        #expect(bridge.methods.contains { $0.name == next.callee.name && $0.descriptor == next.callee.descriptor })
    }

    @Test("The files of a package", arguments: ["arm64-apple-macosx14.0", "aarch64-unknown-linux-gnu"])
    func files(target: String) throws {
        let library = SwiftLibrary(name: "Lib", exports: [], directory: "/tmp/Lib")
        let layout = SwiftPackageLayout(library, target: target)
        let files = layout.files(try exports("com.example.Text"))
        #expect(files.map(\.path) + [layout.archive] == layout.paths)
        let isApple = target.contains("apple")
        #expect(layout.archive == (isApple ? "CLib.xcframework/macos-arm64/libCLib.a" : "CLib.artifactbundle/libCLib.a"))
        if isApple {
            #expect(files.contains { $0.path == "CLib.xcframework/Info.plist" })
        } else {
            #expect(files.contains { $0.path == "CLib.artifactbundle/info.json" })
            #expect(files.contains { $0.path == "CLib.artifactbundle/include/CLib.h" })
        }
        let source = files.first { $0.path == "Sources/Lib/Lib.swift" }!.text
        #expect(source.contains("public static func trim(_ arg0: String?, _ arg1: Int32) throws -> String! {"))
        let header = files.first { $0.path.hasSuffix("CLib.h") }!.text
        #expect(header.contains(
            "CLib_buffer CLib_Text_trim_String_int(const uint8_t *arg0, int64_t arg0_length, int32_t arg1, CLib_error *error);"))
    }

    @Test("Every function of the header is one that the linker keeps")
    func functions() throws {
        let found = try exports("org.tree.Tree")
        let header = cHeader(found, module: "CLib")
        let names = cFunctionNames(found, module: "CLib")
        let declared = header.components(separatedBy: "\n").filter { $0.hasSuffix(");") && !$0.hasPrefix("typedef ") }
        #expect(declared.count == names.count)
        for (line, name) in zip(declared, names) { #expect(line.contains("\(name)("), "\(line)") }
    }

    @Test("Generic types in comments")
    func generics() {
        #expect(javaTypes(inSignature: "<T:Ljava/lang/Object;>(TT;[ILjava/util/Map<+TT;Ljava/util/List<*>;>;)Lorg/a/B<TT;>.C;^TX;")
            == ["T", "int[]", "java.util.Map<? extends T, java.util.List<?>>", "org.a.B<T>.C"])
        #expect(javaTypes(inSignature: "Ljava/lang/Comparable<Ljava/lang/String;>;") == ["Comparable<String>"])
    }

    @Test("The path of the archive is the same before and after its directories exist")
    func paths() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("spacebound-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: parent) }
        let archive = parent.appendingPathComponent("a/b/libCLib.a").path
        let before = canonicalOutputPath(archive)
        try FileManager.default.createDirectory(
            atPath: parent.appendingPathComponent("a/b").path, withIntermediateDirectories: true)
        #expect(canonicalOutputPath(archive) == before)
    }

    @Test("The oldest macOS is that of Swift apps, whatever this computer has")
    func targets() {
        #expect(swiftLibraryTarget("arm64-apple-darwin25.3.0") == "arm64-apple-macosx14.0")
        #expect(swiftLibraryTarget("x86_64-unknown-linux-gnu") == "x86_64-unknown-linux-gnu")
    }
}
