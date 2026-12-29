import Cache
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

private func packCLI() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build/debug/spacebound")
}

private func runTool(_ path: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

private func mainClassData(name: String) -> Data {
    let asm = Asm()
    let out = asm.fieldref(owner: "java/lang/System", name: "out", desc: "Ljava/io/PrintStream;")
    let value = asm.methodref(owner: "shared/Helper", name: "value", desc: "()I")
    let println = asm.methodref(owner: "java/io/PrintStream", name: "println", desc: "(I)V")
    func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
    var code: [UInt8] = [0xB2]
    code += u16(out)
    code += [0xB8]
    code += u16(value)
    code += [0xB6]
    code += u16(println)
    code += [0xB1]
    return asm.buildData(
        thisClass: name,
        methods: [
            Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                maxStack: 2, maxLocals: 1, code: code)
        ])
}

private func helperClassData() -> Data {
    let asm = Asm()
    return asm.buildData(
        thisClass: "shared/Helper",
        methods: [
            Asm.AsmMethod(
                access: 0x0009, name: "value", desc: "()I",
                maxStack: 1, maxLocals: 0, code: [0x10, 7, 0xAC])
        ])
}

@Suite("Dependency packs")
struct PackTests {
    @Test("Pack manifests validate library digests and reject tampering")
    func manifestValidation() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-pack-meta-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = root.appendingPathComponent("pack")
        let libs = entry.appendingPathComponent("libs")
        try FileManager.default.createDirectory(at: libs, withIntermediateDirectories: true)
        let lib = libs.appendingPathComponent("lib.sbmeta")
        let bytes = Data("metadata".utf8)
        try bytes.write(to: lib)
        let resourceBytes = Data("resource".utf8)
        let resource = entry.appendingPathComponent("resources.zip")
        try resourceBytes.write(to: resource)
        let meta = PackMeta(
            name: "test", key: "key", target: "arm64-apple-darwin", runtimeABI: Toolchain.runtimeABIVersion,
            libraries: [
                PackLibrary(
                    path: "libs/lib.sbmeta", metaSha256: SHA256.hex([UInt8](bytes)),
                    archiveSha256: nil, classes: 1)
            ],
            classes: 1, roots: [], options: PackOptions(
                reflection: "minimal", reflectionStrict: false, missingClasses: "error",
                springClasses: false, defaultJDKAdmits: false, optimization: "0",
                roots: [], admits: [], includeClasses: []),
            inputs: [],
            resources: PackResources(
                path: "resources.zip", sha256: SHA256.hex([UInt8](resourceBytes)), entries: 1))
        try JSONEncoder().encode(meta).write(to: entry.appendingPathComponent("pack.json"))
        let resolved = try resolvePackReference(entry.path, cacheDir: root.path)
        #expect(resolved.libraries == [lib.path])
        #expect(resolved.resources == resource.path)
        #expect(resolved.meta.name == "test")
        // A changed library or resource archive is rejected before linking.
        try Data("changed".utf8).write(to: lib)
        #expect(throws: BuildError.self) {
            try resolvePackReference(entry.path, cacheDir: root.path)
        }
        try bytes.write(to: lib)
        try Data("changed-resource".utf8).write(to: resource)
        #expect(throws: BuildError.self) {
            try resolvePackReference(entry.path, cacheDir: root.path)
        }
    }

    @Test("Pack create caches, probe roots compile, and another project reuses the pack")
    func crossProjectReuse() throws {
        let binary = packCLI()
        guard FileManager.default.fileExists(atPath: binary.path) else { return }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-pack-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared")
        let projectA = root.appendingPathComponent("a")
        let projectB = root.appendingPathComponent("b")
        for directory in [shared.appendingPathComponent("shared"),
                          projectA.appendingPathComponent("a"),
                          projectB.appendingPathComponent("b")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try helperClassData().write(to: shared.appendingPathComponent("shared/Helper.class"))
        try mainClassData(name: "a/Main").write(to: projectA.appendingPathComponent("a/Main.class"))
        try mainClassData(name: "b/Main").write(to: projectB.appendingPathComponent("b/Main.class"))
        let packCache = root.appendingPathComponent("pack-cache")

        let createArgs = [
            "pack", "create", "--name", "helper", "--cache-dir", packCache.path,
            "--from-project", projectA.path, "--main-class", "a.Main", "--no-default-jdk",
            shared.path,
        ]
        let first = try runTool(binary.path, createArgs)
        #expect(first.status == 0, "\(first.output)")
        #expect(first.output.contains("created dependency pack helper"))
        let lines = first.output.split(separator: "\n").map(String.init)
        let packPath = try #require(lines.last)
        #expect(FileManager.default.fileExists(atPath: packPath + "/pack.json"))

        let second = try runTool(binary.path, createArgs)
        #expect(second.status == 0, "\(second.output)")
        #expect(second.output.contains("reused dependency pack helper"))
        #expect(second.output.split(separator: "\n").last.map(String.init) == packPath)

        // Project B has its own classes/package and a fresh build cache.
        let buildCache = root.appendingPathComponent("build-cache")
        let output = root.appendingPathComponent("b-main")
        let statsA = root.appendingPathComponent("stats-b.json")
        let build = try runTool(binary.path, [
            "build", "--no-default-jdk", "--pack", packPath,
            "--cache-dir", buildCache.path, "--main-class", "b.Main",
            "--stats-json", statsA.path, "-o", output.path, projectB.path,
        ])
        #expect(build.status == 0, "\(build.output)")
        let ran = try runTool(output.path, [])
        #expect(ran.status == 0)
        #expect(ran.output == "7\n")
        let stats = try JSONSerialization.jsonObject(
            with: Data(contentsOf: statsA)) as! [String: Any]
        #expect(stats["linked"] as? Bool == true)
        #expect((stats["packs"] as? [String]) == [packPath])
        #expect((stats["libs"] as? [String])?.isEmpty == false)
        #expect((stats["jdk_classes_compiled"] as? [String]) == [])

        // A different output reuses project B's modules through the module index
        // even with a linked pack.
        let output2 = root.appendingPathComponent("b-main2")
        let statsB = root.appendingPathComponent("stats-b2.json")
        let again = try runTool(binary.path, [
            "build", "--no-default-jdk", "--pack", packPath,
            "--cache-dir", buildCache.path, "--main-class", "b.Main",
            "--stats-json", statsB.path, "-o", output2.path, projectB.path,
        ])
        #expect(again.status == 0, "\(again.output)")
        let stats2 = try JSONSerialization.jsonObject(
            with: Data(contentsOf: statsB)) as! [String: Any]
        #expect(stats2["modules_regenerated"] as? Int == 0)
        #expect((stats2["modules_reused"] as? Int ?? 0) > 0)
        let layers = stats2["cache_layers"] as? [String: [String: Any]]
        #expect((layers?["module_index"]?["hits"] as? Int) == stats2["modules_reused"] as? Int)
        let ran2 = try runTool(output2.path, [])
        #expect(ran2.output == "7\n")

        // The pack cache lists the pack and clean removes it.
        let list = try runTool(binary.path, ["pack", "list", "--cache-dir", packCache.path, "--json"])
        #expect(list.status == 0)
        let packs = try JSONDecoder().decode([PackMeta].self, from: Data(list.output.utf8))
        #expect(packs.map(\.name) == ["helper"])
        #expect((packs.first?.rootCount ?? 0) > 0)
        let clean = try runTool(binary.path, ["pack", "clean", "--cache-dir", packCache.path])
        #expect(clean.status == 0)
        #expect(!FileManager.default.fileExists(atPath: packCache.appendingPathComponent("packs").path))
    }
}
