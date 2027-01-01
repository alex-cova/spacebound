import Foundation
import SpaceboundTestSupport
import Testing

/// A build with an earlier build's cache must reject what a build without one
/// rejects. Every method is verified in each build today; these cases are what
/// reusing a verdict would have to get right.
@Suite("Verification with a cache")
struct IncrementalVerificationTests {
    private static let aload0: UInt8 = 0x2A
    private static let areturn: UInt8 = 0xB0
    private static let `return`: UInt8 = 0xB1

    private func main(calling owner: String, _ name: String, _ descriptor: String, _ before: [UInt8]) -> Data {
        let asm = Asm()
        let method = asm.methodref(owner: owner, name: name, desc: descriptor)
        // invokestatic, pop, return
        let code = before + [0xB8, UInt8(method >> 8), UInt8(method & 0xFF), 0x57, Self.return]
        return asm.buildData(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V", maxStack: 1, maxLocals: 1, code: code)])
    }

    private func helper(_ name: String, _ descriptor: String, locals: Int, _ code: [UInt8]) -> Data {
        Asm().buildData(
            thisClass: "Helper",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: name, desc: descriptor, maxStack: 1, maxLocals: locals, code: code)])
    }

    private func plain(_ name: String, extends superClass: String = "java/lang/Object") -> Data {
        Asm().buildData(thisClass: name, superClass: superClass, methods: [])
    }

    private struct Outcome: Equatable {
        var status: Int32
        var stderr: String
    }

    private func build(_ classes: [String: Data], in root: URL, _ cache: [String]) throws -> Outcome {
        let input = root.appendingPathComponent("classes")
        try? FileManager.default.removeItem(at: input)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        for (name, data) in classes { try data.write(to: input.appendingPathComponent(name + ".class")) }
        let process = Process()
        process.executableURL = try builtSpaceboundURL()
        process.arguments = [
            "build", "--no-default-jdk", "--main-class", "Main", "-o", root.appendingPathComponent("program").path,
        ] + cache + [input.path]
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        let text = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Outcome(status: process.terminationStatus, stderr: String(decoding: text, as: UTF8.self))
    }

    /// Builds `valid`, then `invalid` with the same cache, and then `valid` again.
    private func check(valid: [String: Data], invalid: [String: Data], mentioning message: String) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-verify-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = ["--cache-dir", root.appendingPathComponent("cache").path]
        let first = try build(valid, in: root, cache)
        #expect(first.status == 0, "\(first.stderr)")
        let incremental = try build(invalid, in: root, cache)
        let clean = try build(invalid, in: root, ["--no-cache"])
        #expect(clean.status != 0)
        #expect(clean.stderr.contains(message), "\(clean.stderr)")
        #expect(incremental == clean)
        let restored = try build(valid, in: root, cache)
        #expect(restored.status == 0, "\(restored.stderr)")
    }

    @Test("A method body that becomes invalid")
    func invalidBody() throws {
        let caller = main(calling: "Helper", "get", "()Ljava/lang/Object;", [])
        try check(
            // aconst_null, areturn
            valid: ["Main": caller, "Helper": helper("get", "()Ljava/lang/Object;", locals: 0, [0x01, Self.areturn])],
            // iconst_0, areturn
            invalid: ["Main": caller, "Helper": helper("get", "()Ljava/lang/Object;", locals: 0, [0x03, Self.areturn])],
            mentioning: "areturn")
    }

    @Test("A change of the hierarchy that makes an unchanged method invalid")
    func changedHierarchy() throws {
        let classes = [
            "Main": main(calling: "Helper", "get", "(LSub;)LBase;", [0x01]),
            "Helper": helper("get", "(LSub;)LBase;", locals: 1, [Self.aload0, Self.areturn]),
            "Base": plain("Base"),
        ]
        try check(
            valid: classes.merging(["Sub": plain("Sub", extends: "Base")]) { $1 },
            invalid: classes.merging(["Sub": plain("Sub")]) { $1 },
            mentioning: "areturn")
    }
}
