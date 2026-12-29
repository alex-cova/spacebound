import Foundation
import Testing

@testable import Driver

private func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent(name)
}

private let hasRepositoryTestJar = FileManager.default.fileExists(atPath: fixturePath("test.jar").path)

private func fixturePath(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent(name)
}

@Suite("Lib jar policy")
struct LibJarPolicyTests {
    @Test("Unrooted lib over a jar is rejected", .enabled(if: hasRepositoryTestJar))
    func unrootedJar() throws {
        let jar = fixture("test.jar")
        let universe = try prepareUniverse(inputs: [jar.path], libs: [], verbose: false)
        #expect(universe.lazyCatalog != nil)
        #expect(throws: BuildError.self) {
            try requireRootedJarLib(universe: universe, rooted: false)
        }
    }

    @Test("Unrooted lib over a directory still allowed")
    func unrootedDirectory() throws {
        let dir = fixture("fixtures/phase6/build")
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        let universe = try prepareUniverse(inputs: [dir.path], libs: [], verbose: false)
        #expect(universe.lazyCatalog == nil)
        try requireRootedJarLib(universe: universe, rooted: false)
    }
}