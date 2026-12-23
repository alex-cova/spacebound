import Foundation
import Testing

@testable import ClassFile

@Suite("Class index")
struct ClassIndexTests {
    @Test("Lazy index matches eager load count for test.jar")
    func testJarIndexCount() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let jar = root.appendingPathComponent("test.jar")
        guard FileManager.default.fileExists(atPath: jar.path) else { return }
        let index = try ClassSource.buildIndex(path: jar.path)
        let eager = try ClassSource.load(path: jar.path)
        // Eager ingest may list duplicate paths for the same binary name.
        #expect(index.count > 50_000)
        #expect(index.count <= eager.count)
        for entry in eager.prefix(200) {
            let parsed = try ClassFile.parse(entry.data, source: entry.name)
            #expect(index.locations[parsed.thisClass] != nil)
        }
    }
}