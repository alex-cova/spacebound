import Foundation
import Testing

@testable import Driver

@Suite("Runtime sources")
struct RuntimeSourcesTests {
    /// A runtime of two units with a shared header, in a temporary directory.
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-runtime-\(UUID().uuidString)")

        init() throws {
            try write("spacebound_runtime.h", "int abi;\n")
            try write("internal/common.h", "#include \"../spacebound_runtime.h\"\n")
            try write("internal/object.h", "int shape;\n")
            try write("a.c", "#include \"internal/common.h\"\n#include <stdio.h>\n")
            try write("io/b.c", "#include \"internal/common.h\"\n#ifdef NOT_SET\n  # include \"internal/object.h\"\n#endif\n")
            try write("data/t.dat", "1234")
            try manifest(#"[{"source":"a.c"},{"source":"io/b.c","assets":["data/t.dat"]}]"#)
        }

        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }

        func manifest(_ units: String) throws { try write("manifest.json", "{\"units\":\(units)}") }

        func load(_ target: String = "arm64-apple-macosx26.0") throws -> RuntimeSources {
            try RuntimeSources.load(directory: root, targetTriple: target)
        }

        func digests() throws -> [String] { try load().units.map(\.digest) }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private func changed(_ edit: (Fixture) throws -> Void) throws -> (units: [Bool], header: Bool) {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let before = try fixture.load()
        try edit(fixture)
        let after = try fixture.load()
        return (
            zip(before.units, after.units).map { $0.digest != $1.digest },
            before.headerDigest != after.headerDigest)
    }

    @Test("Units keep the manifest order and name their objects after their paths")
    func order() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sources = try fixture.load()
        #expect(sources.units.map(\.source) == ["a.c", "io/b.c"])
        #expect(sources.units.map(\.objectName) == ["runtime_a.o", "runtime_io_b.o"])
        #expect(try fixture.load().units == sources.units)
    }

    @Test("An edit changes only the units that see it")
    func edits() throws {
        #expect(try changed { _ in } == ([false, false], false))
        // The same size as before.
        #expect(try changed { try $0.write("data/t.dat", "4321") } == ([false, true], false))
        #expect(try changed { try $0.write("internal/object.h", "int other;\n") } == ([false, true], false))
        #expect(try changed { try $0.write("internal/common.h", "#include \"spacebound_runtime.h\"\n\n") } == ([true, true], false))
        #expect(try changed { try $0.write("spacebound_runtime.h", "int abj;\n") } == ([true, true], true))
    }

    @Test("A header that comes or goes counts")
    func addedAndRemoved() throws {
        #expect(try changed {
            try $0.write("internal/new.h", "int more;\n")
            try $0.write("a.c", "#include \"internal/common.h\"\n#include \"internal/new.h\"\n")
        } == ([true, false], false))
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.removeItem(at: fixture.root.appendingPathComponent("internal/object.h"))
        #expect(throws: BuildError.self) { try fixture.load() }
    }

    @Test("A platform takes only its units")
    func platforms() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.manifest(#"[{"source":"a.c"},{"source":"io/b.c","platforms":["apple"]}]"#)
        #expect(try fixture.load().units.count == 2)
        #expect(try fixture.load("x86_64-unknown-linux-gnu").units.map(\.source) == ["a.c"])
    }

    @Test(
        "A wrong manifest is an error",
        arguments: [
            #"[{"source":"a.c"},{"source":"a.c"}]"#, #"[{"source":"missing.c"}]"#,
            #"[{"source":"../a.c"}]"#, #"[{"source":"/a.c"}]"#, #"[{"source":"internal/common.h"}]"#,
            #"[{"source":"a.c","platforms":["windows"]}]"#, #"[{"source":"a.c","assets":["no.dat"]}]"#,
            #"[]"#,
        ])
    func wrong(units: String) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.manifest(units)
        #expect(throws: BuildError.self) { try fixture.load() }
    }

    @Test("Units whose objects would have one name are an error")
    func objectNames() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("io_b.c", "int x;\n")
        try fixture.manifest(#"[{"source":"io/b.c"},{"source":"io_b.c"}]"#)
        #expect(throws: BuildError.self) { try fixture.load() }
    }

    @Test("The manifest of the runtime lists every C file and every data file")
    func complete() throws {
        let runtime = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../runtime").standardized
        struct Manifest: Decodable {
            struct Unit: Decodable {
                var source: String
                var assets: [String]?
            }
            var units: [Unit]
        }
        let manifest = try JSONDecoder().decode(
            Manifest.self, from: Data(contentsOf: runtime.appendingPathComponent("manifest.json")))
        let files = try #require(FileManager.default.enumerator(atPath: runtime.path)?.compactMap { $0 as? String })
        #expect(Set(files.filter { $0.hasSuffix(".c") }) == Set(manifest.units.map(\.source)))
        #expect(Set(files.filter { $0.hasSuffix(".dat") }) == Set(manifest.units.flatMap { $0.assets ?? [] }))
        for target in ["arm64-apple-macosx26.0", "x86_64-unknown-linux-gnu"] {
            _ = try RuntimeSources.load(directory: runtime, targetTriple: target)
        }
    }
}
