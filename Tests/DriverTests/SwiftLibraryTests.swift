import Analysis
import ClassFile
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

private func classFile(_ name: String, _ methods: [(name: String, descriptor: String, access: UInt16)]) -> ClassFile {
    Asm().build(
        thisClass: name,
        methods: methods.map {
            Asm.AsmMethod(access: $0.access, name: $0.name, desc: $0.descriptor, maxStack: 0, maxLocals: 8, code: [0xB1])
        })
}

private let publicStatic: UInt16 = 0x0009

private let inputs: [String: ClassFile] = [
    "com/example/Text": classFile("com/example/Text", [
        ("<clinit>", "()V", 0x0008),
        ("trim", "(Ljava/lang/String;)Ljava/lang/String;", publicStatic),
        ("trim", "(Ljava/lang/String;I)Ljava/lang/String;", publicStatic),
        ("mix", "(ZBCSIJFD[BLjava/lang/String;)V", publicStatic),
        ("list", "([ILjava/util/List;[[J)V", publicStatic),
        ("made", "()I", 0x1009),
        ("hidden", "()I", 0x0008),
        ("instance", "()I", 0x0001),
    ]),
    "org/other/Text": classFile("org/other/Text", [("size", "()I", publicStatic)]),
    "com/example/Data": classFile("com/example/Data", [("size", "()I", publicStatic)]),
    "com/example/Out$In": classFile("com/example/Out$In", [("$get", "()I", publicStatic)]),
    "java/lang/Math": classFile("java/lang/Math", [("abs", "(I)I", publicStatic)]),
]

private func exports(_ options: String...) throws -> (methods: [ExportedMethod], skipped: [String]) {
    try exportedMethods(options, module: "Lib") { inputs[$0] }
}

@Suite("Libraries for Swift")
struct SwiftLibraryTests {
    @Test("A class exports its public static methods with known types")
    func classes() throws {
        let found = try exports("com.example.Text")
        #expect(found.methods.map(\.cName) == ["CLib_Text_trim_String", "CLib_Text_trim_String_int", "CLib_Text_mix"])
        #expect(found.methods[2].parameters.map(\.type) == [
            .boolean, .byte, .char, .short, .int, .long, .float, .double, .bytes, .string,
        ])
        #expect(found.methods[2].returns == nil)
        #expect(found.skipped == ["com.example.Text.list(int[], java.util.List, long[][]): Swift can't have int[] yet"])
    }

    @Test("A method alone, all of its overloads or one")
    func methods() throws {
        #expect(try exports("com.example.Text.trim").methods.count == 2)
        let one = try exports("com.example.Text.trim(Ljava/lang/String;I)Ljava/lang/String;").methods
        #expect(one.map(\.signature) == ["String com.example.Text.trim(String arg0, int arg1)"])
        #expect(one[0].cName == "CLib_Text_trim")
        // Named twice, it is there once.
        #expect(try exports("com.example.Text.trim", "com.example.Text").methods.count == 3)
        // By name, also one that the compiler made.
        #expect(try exports("com.example.Text.made").methods.count == 1)
    }

    @Test("What can't be exported is an error if nothing else is", arguments: [
        ("com.example.Text.list", "Swift can't have int[] yet"),
        ("com.example.Text.hidden", "com.example.Text.hidden() is not public and static"),
        ("com.example.Text.instance", "is not public and static"),
        ("com.example.Text.none", "nothing there can be exported"),
        ("com.example.None", "no such class or method"),
        ("java.lang.Math.abs", "no such class or method"),
    ])
    func problems(option: String, text: String) {
        #expect(performing: { try exports(option) }, throws: { "\($0)".contains(text) })
    }

    @Test("Names that two classes or Swift itself would share")
    func names() throws {
        let found = try exports("com.example.Text", "org.other.Text", "com.example.Data", "com.example.Out$In").methods
        #expect(Set(found.map(\.swiftType)) == ["com_example_Text", "org_other_Text", "com_example_Data", "Out_In"])
        #expect(found.last?.cName == "CLib_Out_In__get")
        #expect(Set(found.map(\.cName)).count == found.count)
    }

    @Test("The files of a package", arguments: ["arm64-apple-macosx14.0", "aarch64-unknown-linux-gnu"])
    func files(target: String) throws {
        let library = SwiftLibrary(name: "Lib", exports: [], directory: "/tmp/Lib")
        let layout = SwiftPackageLayout(library, target: target)
        let files = layout.files(methods: try exports("com.example.Text").methods)
        #expect(files.map(\.path) + [layout.archive] == layout.paths)
        let isApple = target.contains("apple")
        #expect(layout.archive == (isApple ? "CLib.xcframework/macos-arm64/libCLib.a" : "CLib/libCLib.a"))
        let source = files.first { $0.path == "Sources/Lib/Lib.swift" }!.text
        #expect(source.contains("public static func trim(_ arg0: String?, _ arg1: Int32) throws -> String! {"))
        let header = files.first { $0.path.hasSuffix("CLib.h") }!.text
        #expect(header.contains(
            "CLib_buffer CLib_Text_trim_String_int(const uint8_t *arg0, int64_t arg0_length, int32_t arg1, CLib_error *error);"))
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
