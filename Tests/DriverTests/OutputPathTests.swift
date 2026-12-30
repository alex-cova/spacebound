import BuildSupport
import Foundation
import Testing

@testable import Driver

@Suite("Output paths")
struct OutputPathTests {
    private func check(stats: String, contents: String, inputs: (String) -> [String]) throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("spacebound-outputs-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let classes = root.appendingPathComponent("classes")
        try files.createDirectory(at: classes, withIntermediateDirectories: true)
        let statsPath = classes.appendingPathComponent(stats).path
        try contents.write(toFile: statsPath, atomically: true, encoding: .utf8)
        let request = BuildRequest(
            output: root.appendingPathComponent("app").path, statsJson: statsPath, runtimeDir: root.path,
            inputs: inputs(classes.path))
        try validateOutputPaths(request, packDirectories: [])
    }

    private let ownStats = #"{"spacebound_version": "0.1.0", "linked": true}"#

    @Test("A build writes over the statistics that the last build left in an input directory")
    func ownStatistics() throws {
        try check(stats: "stats.json", contents: ownStats) { [$0] }
    }

    @Test("Other files of an input directory are not overwritten by --stats-json")
    func otherFiles() {
        #expect(throws: BuildError.self) {
            try check(stats: "config.json", contents: #"{"linked": true}"#) { [$0] }
        }
        #expect(throws: BuildError.self) {
            try check(stats: "Main.class", contents: "not statistics") { [$0] }
        }
    }

    @Test("Statistics that are named as an input are not overwritten")
    func namedInput() {
        #expect(throws: BuildError.self) {
            try check(stats: "stats.json", contents: ownStats) { [$0, $0 + "/stats.json"] }
        }
    }
}
