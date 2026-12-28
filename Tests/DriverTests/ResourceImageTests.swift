import ClassFile
import Foundation
import Testing
@testable import Driver

@Suite("Embedded resource storage")
struct ResourceImageTests {
    @Test func duplicatesAndSentinels() {
        let bytes = Data([1, 2, 3])
        let image = ResourceImage([
            Resource(root: "a", name: "same", data: bytes),
            Resource(root: "b", name: "same", data: bytes),
            Resource(root: "a", name: "empty", data: Data()),
            Resource(root: "a", name: "directory", data: nil),
            Resource(root: "a", name: "Missing.class", data: bytes),
        ], classes: [])
        #expect(image.data == bytes)
        #expect(image.entries.map(\.size) == [3, 3, 0, -1, -2])
        #expect(image.entries[1].offset == 0)
    }

    #if canImport(Compression)
    @Test func nestedArchive() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bytes = Data(repeating: 42, count: 8192)
        try bytes.write(to: dir.appendingPathComponent("compressed"))
        try Data([1]).write(to: dir.appendingPathComponent("stored"))
        let zip = Process()
        zip.currentDirectoryURL = dir
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "inner.jar", "compressed", "stored"]
        try zip.run()
        zip.waitUntilExit()
        #expect(zip.terminationStatus == 0)
        let archive = try Data(contentsOf: dir.appendingPathComponent("inner.jar"))
        let jar = Resource(root: "app", name: "inner.jar", data: archive)
        let image = ResourceImage([
            jar, Resource(root: "app/inner.jar", name: "compressed", data: bytes),
            Resource(root: "app/inner.jar", name: "stored", data: Data([1])),
        ], classes: [])
        #expect(image.data == archive)
        #expect(image.entries[1].compressedSize > 0)
        #expect(image.entries[2].compressedSize == 0)
        let different = Data(repeating: 43, count: bytes.count)
        let fallback = ResourceImage([jar, Resource(root: "app/inner.jar", name: "compressed", data: different)], classes: [])
        #expect(fallback.data == archive + different)
    }
    #endif
}
