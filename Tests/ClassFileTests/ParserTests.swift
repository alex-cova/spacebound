import Foundation
import Testing

@testable import ClassFile

private func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent(name)
}

private let testJarPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("test.jar")

private let hasTestJar = FileManager.default.fileExists(atPath: testJarPath.path)

@Suite("Class-file parsing")
struct ParserTests {
    @Test("Rejects bad magic")
    func badMagic() {
        #expect(throws: ClassFileError.self) {
            try ClassFile.parse(Data([0x00, 0x01, 0x02, 0x03]), source: "bad")
        }
    }

    @Test("Parses every top-level class in test.jar", .enabled(if: hasTestJar))
    func topLevelClasses() throws {
        let jar = fixture("test.jar")
        let entries = try ClassSource.load(path: jar.path)
        let topLevel = entries.filter { !$0.name.contains("BOOT-INF/lib/") }
        #expect(topLevel.count == 229)
        for entry in topLevel {
            _ = try ClassFile.parse(entry.data, source: entry.name)
        }
    }

    @Test("Parses every class in test.jar, including nested jars", .enabled(if: hasTestJar))
    func entireJar() throws {
        let jar = fixture("test.jar")
        let entries = try ClassSource.load(path: jar.path)
        #expect(entries.count > 50_000)
        var failures: [String] = []
        for entry in entries {
            do {
                _ = try ClassFile.parse(entry.data, source: entry.name)
            } catch {
                failures.append("\(entry.name): \(error)")
            }
        }
        #expect(failures.isEmpty, "\(failures.count) parse failures:\n\(failures.prefix(10).joined(separator: "\n"))")
    }

}
