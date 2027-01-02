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

    @Test func compressesColdStandalonePayloadsOnlyWhenSmaller() {
        let cold = Data(repeating: 65, count: 4096)
        let tiny = Data([1, 2, 3])
        let image = ResourceImage([
            Resource(root: "app", name: "cold", data: cold),
            Resource(root: "app", name: "tiny", data: tiny),
        ], classes: [], compress: true)
        #expect(image.entries[0].compressedSize > 0)
        #expect(image.entries[0].compressedSize < cold.count)
        #expect(image.entries[1].compressedSize == 0)
        #expect(image.stats.compressedEntries == 1)
        #expect(image.stats.compressedBytesSaved == cold.count - image.entries[0].compressedSize)
    }

    @Test func compactSelectionPreservesApplicationServicesAndRootOverrides() {
        let jar = Data("jar".utf8)
        let resources = [
            Resource(root: "app", name: "inner.jar", data: jar, isArchive: true),
            Resource(root: "app/inner.jar", name: "", data: nil),
            Resource(root: "app/inner.jar", name: "META-INF", data: nil),
            Resource(root: "app/inner.jar", name: "META-INF/services/x.Y", data: Data("a.B\n".utf8)),
            Resource(root: "app/inner.jar", name: "wanted.txt", data: Data("keep".utf8)),
            Resource(root: "app/inner.jar", name: "unused.txt", data: Data("drop".utf8)),
            Resource(root: "app", name: "application.properties", data: Data("x=y".utf8)),
        ]
        let selected = selectResources(
            resources, mode: .compact, patterns: ["wanted.txt"], applicationRoots: ["app"])
        #expect(selected.report.omittedEntries == 2)
        #expect(selected.resources.contains { $0.name == "application.properties" })
        #expect(selected.resources.contains { $0.name == "wanted.txt" })
        #expect(selected.resources.contains { $0.name == "META-INF/services/x.Y" })
        #expect(!selected.resources.contains { $0.name == "unused.txt" })
        #expect(!selected.resources.contains { $0.name == "inner.jar" })
        #expect(selected.report.virtualRoots == 1)

        let whole = selectResources(
            resources, mode: .compact, patterns: ["inner.jar"], applicationRoots: ["app"])
        #expect(whole.resources.contains { $0.name == "inner.jar" })
        #expect(whole.resources.contains { $0.name == "unused.txt" })
        #expect(whole.report.fullArchiveRoots == 1)
    }

    @Test func compactSelectionWithoutPatternsFallsBackConservatively() {
        let resources = [
            Resource(root: "app", name: "a.txt", data: Data("a".utf8)),
            Resource(root: "dep", name: "b.txt", data: Data("b".utf8)),
        ]
        let selected = selectResources(
            resources, mode: .compact, patterns: [], applicationRoots: ["app"])
        #expect(selected.resources.count == resources.count)
        #expect(selected.report.conservativeFallbacks == 1)
    }

    @Test func resourcePatternsSupportGlobsAndDirectories() {
        #expect(resourcePatternMatches("application*.properties", "application-formal.properties"))
        #expect(resourcePatternMatches("META-INF/services/**", "META-INF/services/x.Y"))
        #expect(!resourcePatternMatches("data", "data/words.txt"))
        #expect(resourcePatternMatches("data/**", "data/words.txt"))
        #expect(!resourcePatternMatches("/", "weather/IMG_0770.heic"))
        #expect(resourcePatternMatches("/", ""))
        #expect(resourcePatternMatches("data/*.txt", "data/words.txt"))
        #expect(!resourcePatternMatches("data/*.txt", "data/sub/words.txt"))
        #expect(resourcePatternMatches("**/*.sql", "a/b/schema.sql"))
    }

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
}
