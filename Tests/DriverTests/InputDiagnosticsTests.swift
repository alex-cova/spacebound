import ClassFile
import Foundation
import Testing

@testable import Driver

@Suite("Input diagnostics")
struct InputDiagnosticsTests {
    @Test("A class that fails to parse is remembered with its jar entry and cause")
    func classLoadFailure() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("class-load-failure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let classes = root.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        try Data([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 0]).write(
            to: classes.appendingPathComponent("Helper.class"))
        let jar = root.appendingPathComponent("app.jar")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = classes
        zip.arguments = ["-q", "-r", jar.path, "Helper.class"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)

        let catalog = LazyClassCatalog(index: try ClassSource.buildIndex(path: jar.path))
        do {
            _ = try catalog.load(binary: "Helper")
            Issue.record("expected Helper.class to fail to parse")
        } catch {
            let message = String(describing: error)
            #expect(message.contains("\(jar.path)!Helper.class"))
            #expect(message.contains("offset"))
        }
        let failure = try #require(catalog.loadFailures["Helper"])
        #expect(failure.location.contains("\(jar.path)!Helper.class"))
        #expect(failure.reason.contains("offset"))
        do {
            try throwInputLoadFailures(catalog)
            Issue.record("expected the recorded failure to fail the build")
        } catch let error as BuildError {
            let message = error.description
            #expect(message.contains("cannot load class Helper"))
            #expect(message.contains("\(jar.path)!Helper.class"))
            #expect(!message.contains("unloaded class"))
        }
    }

    @Test("Preparing classes changes nothing that loading them answers")
    func preparedClasses() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("class-prepare-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let classes = root.appendingPathComponent("classes")
        try FileManager.default.createDirectory(at: classes, withIntermediateDirectories: true)
        // Class files that are checked in, under the names they have.
        let compiled = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("runtime/classes")
        var names: [String] = []
        for path in try FileManager.default.subpathsOfDirectory(atPath: compiled.path).sorted()
        where path.hasSuffix(".class") && names.count < 40 {
            let name = String(path.dropLast(".class".count))
            let parsed = try ClassFile.parse(try Data(contentsOf: compiled.appendingPathComponent(path)), source: path)
            guard parsed.thisClass == name else { continue }
            let copy = classes.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: compiled.appendingPathComponent(path), to: copy)
            names.append(name)
        }
        try #require(names.count > 2)
        try Data([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 0]).write(to: classes.appendingPathComponent("Broken.class"))
        let jar = root.appendingPathComponent("app.jar")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = classes
        zip.arguments = ["-q", "-r", jar.path, "."]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)

        let catalog = LazyClassCatalog(index: try ClassSource.buildIndex(path: jar.path))
        catalog.prepare(names + ["Broken", "Absent"], jobs: 4)
        // Nothing is loaded, and nothing has failed, until it is asked for.
        #expect(catalog.orderedNames.isEmpty)
        #expect(catalog.snapshot().isEmpty)
        #expect(catalog.loadFailures.isEmpty)
        // The order is the one that classes are asked for in.
        for name in names.reversed() { #expect(try catalog.load(binary: name)?.thisClass == name) }
        #expect(catalog.orderedNames == names.reversed())
        #expect(throws: (any Error).self) { try catalog.load(binary: "Broken") }
        #expect(catalog.loadFailures.keys.sorted() == ["Broken"])
        #expect(try catalog.load(binary: "Absent") == nil)
    }
}
