import Foundation
import Testing

@testable import ClassFile

private let repositoryTestJar = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("test.jar")
private let hasRepositoryTestJar = FileManager.default.fileExists(atPath: repositoryTestJar.path)

@Suite("Class index")
struct ClassIndexTests {
    @Test("Resource inventory omits only the bytes of intentionally excluded classes")
    func resourceBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("resource-filter-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        try Data([1]).write(to: input.appendingPathComponent("Keep.class"))
        try Data([2]).write(to: input.appendingPathComponent("Skip.class"))
        try Data([3]).write(to: input.appendingPathComponent("application.properties"))
        let resources = try ClassSource.resources(path: input.path, root: "app", includeClassBytes: ["Keep"])
        #expect(resources.first { $0.name == "Keep.class" }?.data == Data([1]))
        let omitted = try #require(resources.first { $0.name == "Skip.class" })
        #expect(omitted.data == nil)
        #expect(resources.first { $0.name == "application.properties" }?.data == Data([3]))
        let unfiltered = try ClassSource.resources(path: input.path, root: "app")
        #expect(unfiltered.first { $0.name == "Skip.class" }?.data == Data([2]))
    }

    @Test("Cached nested JARs preserve class and service resource lookup")
    func nestedResourceBytes() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("archive-filter-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let inner = root.appendingPathComponent("inner")
        let entries = root.appendingPathComponent("entries/BOOT-INF/lib")
        let services = inner.appendingPathComponent("META-INF/services")
        try FileManager.default.createDirectory(at: services, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: entries, withIntermediateDirectories: true)
        try Data([1]).write(to: inner.appendingPathComponent("Keep.class"))
        try Data([2]).write(to: inner.appendingPathComponent("Skip.class"))
        try Data("example.Provider\n".utf8).write(to: services.appendingPathComponent("example.Service"))
        func zip(from: URL, to: URL) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.currentDirectoryURL = from
            process.arguments = ["-q", "-r", to.path, "."]
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        try zip(from: inner, to: entries.appendingPathComponent("lib.jar"))
        let outer = root.appendingPathComponent("app.jar")
        try zip(from: root.appendingPathComponent("entries"), to: outer)
        let index = try ClassSource.buildIndex(path: outer.path)
        let reader = JarReader()
        let keep = try #require(index.locations["Keep"])
        #expect(try reader.read(keep) == Data([1]))
        #expect(Set(index.neighbors(of: "Keep") ?? []) == ["Keep", "Skip"])
        let found = try reader.resources(path: outer.path, root: "app", directory: "META-INF/services/")
        #expect(found.first { $0.name == "META-INF/services/example.Service" }?.data == Data("example.Provider\n".utf8))
        let named = try reader.resources(path: outer.path, root: "app", suffixes: [".Service", ".xml"])
        #expect(named.compactMap { $0.data == nil ? nil : $0.name } == ["META-INF/services/example.Service"])
        let filtered = try reader.resources(path: outer.path, root: "app", includeClassBytes: ["Keep"])
        #expect(filtered.first { $0.name == "Keep.class" }?.data == Data([1]))
        let omitted = try #require(filtered.first { $0.name == "Skip.class" })
        #expect(omitted.data == nil)
        #expect(filtered.first { $0.name == "BOOT-INF/lib/lib.jar" }?.data != nil)
    }

    @Test("A jar with classes for later releases gives those of the release of the build")
    func multiReleaseJar() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("releases-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func jar(_ name: String, manifest: String) throws -> [String: Data] {
            let entries = root.appendingPathComponent(name)
            let files: [String: UInt8] = [
                "a/Same.class": 1, "a/Newer.class": 2, "META-INF/versions/9/a/Newer.class": 3,
                "META-INF/versions/21/a/Newer.class": 4, "META-INF/versions/22/a/Newer.class": 5,
                "META-INF/versions/11/a/Added.class": 6, "module-info.class": 7,
                "META-INF/versions/9/module-info.class": 8,
            ]
            for (path, byte) in files {
                let file = entries.appendingPathComponent(path)
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data([byte]).write(to: file)
            }
            try Data(manifest.utf8).write(to: entries.appendingPathComponent("META-INF/MANIFEST.MF"))
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.currentDirectoryURL = entries
            let archive = root.appendingPathComponent(name + ".jar")
            process.arguments = ["-q", "-r", archive.path, "."]
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
            let reader = JarReader()
            let found = try ClassSource.buildIndex(path: archive.path).locations.mapValues { try reader.read($0) }
            #expect(try ClassSource.load(path: archive.path).count == found.count)
            return found
        }
        let releases = try jar("releases", manifest: "Manifest-Version: 1.0\r\nMulti-Re\r\n lease: true\r\n\r\n")
        #expect(releases == ["a/Same": Data([1]), "a/Newer": Data([4]), "a/Added": Data([6])])
        let plain = try jar("plain", manifest: "Manifest-Version: 1.0\n\nName: a/\nMulti-Release: true\n")
        #expect(plain == ["a/Same": Data([1]), "a/Newer": Data([2])])
    }

    @Test("A jar with files for later releases gives those under their names")
    func multiReleaseResources() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("resources-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let entries = root.appendingPathComponent("entries")
        let files = [
            "META-INF/MANIFEST.MF": "Manifest-Version: 1.0\nMulti-Release: true\n", "a/which.txt": "base",
            "META-INF/versions/9/a/which.txt": "9", "META-INF/versions/25/a/which.txt": "25",
            "META-INF/versions/9/a/added.txt": "added", "META-INF/versions/9/META-INF/services/s": "no",
        ]
        for (path, text) in files {
            let file = entries.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = entries
        let archive = root.appendingPathComponent("app.jar")
        process.arguments = ["-q", "-r", archive.path, "."]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        func found(release: Int) throws -> [String: String] {
            let resources = try ClassSource.$release.withValue(release) {
                try ClassSource.resources(path: archive.path, root: "app")
            }
            return Dictionary(
                uniqueKeysWithValues: resources.compactMap { resource in
                    guard !resource.name.hasPrefix("META-INF"), let data = resource.data else { return nil }
                    return (resource.name, String(decoding: data, as: UTF8.self))
                })
        }
        #expect(try found(release: 21) == ["a/which.txt": "9", "a/added.txt": "added"])
        #expect(try found(release: 25) == ["a/which.txt": "25", "a/added.txt": "added"])
        #expect(try found(release: 8) == ["a/which.txt": "base"])
    }

    @Test("Malformed jars name the file and explain the zip failure")
    func malformedJarErrors() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("archive-errors-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let text = root.appendingPathComponent("bad.jar")
        try Data("not a zip".utf8).write(to: text)
        let empty = root.appendingPathComponent("empty.jar")
        try Data().write(to: empty)
        for path in [text.path, empty.path] {
            do {
                _ = try ClassSource.buildIndex(path: path)
                Issue.record("expected \(path) to fail")
            } catch {
                let message = String(describing: error)
                #expect(message.contains(path))
                #expect(message.contains("not a valid jar/zip"))
                #expect(message.contains("truncated or not a zip"))
                #expect(!message.contains("missingEndOfCentralDirectoryRecord"))
            }
        }

        let nested = root.appendingPathComponent("nested/lib")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("not a zip".utf8).write(to: nested.appendingPathComponent("bad.jar"))
        let outer = root.appendingPathComponent("badnested.jar")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = root.appendingPathComponent("nested")
        process.arguments = ["-q", "-r", outer.path, "lib/bad.jar"]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        do {
            _ = try ClassSource.buildIndex(path: outer.path)
            Issue.record("expected the nested jar to fail")
        } catch {
            let message = String(describing: error)
            #expect(message.contains("\(outer.path)!lib/bad.jar"))
            #expect(message.contains("not a valid jar/zip"))
            #expect(!message.contains("missingEndOfCentralDirectoryRecord"))
        }
    }

    @Test("Lazy index matches eager load count for test.jar", .enabled(if: hasRepositoryTestJar))
    func testJarIndexCount() throws {
        let jar = repositoryTestJar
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
    @Test("Nested archive limits reject oversized and too-deep archives with the entry name")
    func archiveLimits() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("archive-limits-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let innerDir = root.appendingPathComponent("inner")
        let middleDir = root.appendingPathComponent("middle")
        try FileManager.default.createDirectory(at: innerDir, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 64).write(to: innerDir.appendingPathComponent("Inner.class"))
        func zip(_ from: URL, _ to: URL, _ names: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.currentDirectoryURL = from
            process.arguments = ["-q", "-r", to.path] + names
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        try zip(innerDir, root.appendingPathComponent("inner.jar"), ["."])
        try FileManager.default.createDirectory(at: middleDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: middleDir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: root.appendingPathComponent("inner.jar"),
            to: middleDir.appendingPathComponent("sub/inner.jar"))
        let middleJar = root.appendingPathComponent("middle.jar")
        try zip(middleDir, middleJar, ["sub"])
        let outerDir = root.appendingPathComponent("outer")
        try FileManager.default.createDirectory(at: outerDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: middleJar, to: outerDir.appendingPathComponent("middle.jar"))
        try zip(outerDir, root.appendingPathComponent("outer.jar"), ["middle.jar"])
        // A small per-entry cap fails while naming the nested entry.
        do {
            _ = try ClassSource.buildIndex(
                path: root.appendingPathComponent("outer.jar").path,
                limits: ArchiveLimits(
                    perEntryBytes: 32, totalBytes: 1 << 20, maxNestedArchives: 100, maxDepth: 8))
            Issue.record("expected the oversized nested archive to fail")
        } catch {
            let message = String(describing: error)
            #expect(message.contains("outer.jar!middle.jar"))
            #expect(message.contains("over the limit"))
        }
        // A depth cap fails with the archive chain, not a silent miss.
        do {
            _ = try ClassSource.buildIndex(
                path: root.appendingPathComponent("outer.jar").path,
                limits: ArchiveLimits(
                    perEntryBytes: 1 << 20, totalBytes: 1 << 20, maxNestedArchives: 100, maxDepth: 1))
            Issue.record("expected the too-deep archive to fail")
        } catch {
            let message = String(describing: error)
            #expect(message.contains("depth limit"))
            #expect(message.contains("outer.jar!middle.jar!sub/inner.jar"))
        }
    }

    @Test("Malformed fixed-length class attributes are rejected with the class name")
    func malformedAttributes() throws {
        var bytes: [UInt8] = [0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 52]
        bytes += [0, 4] // constant pool count
        bytes += [1, 0, 3] + Array("Bad".utf8)
        bytes += [7, 0, 1]
        bytes += [1, 0, 15] + Array("EnclosingMethod".utf8)
        bytes += [0, 0, 0, 2, 0, 0, 0, 0] // access, this, super, interfaces
        bytes += [0, 0, 0, 0] // fields, methods
        bytes += [0, 1, 0, 3, 0, 0, 0, 2, 0, 0] // one 2-byte EnclosingMethod attribute
        do {
            _ = try ClassFile.parse(Data(bytes), source: "Bad.class")
            Issue.record("expected malformed EnclosingMethod to fail")
        } catch let error as ClassFileError {
            #expect(error.source == "Bad.class")
            #expect(error.description.contains("EnclosingMethod"))
        }
    }

}