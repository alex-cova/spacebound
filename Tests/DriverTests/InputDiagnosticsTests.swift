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
}
