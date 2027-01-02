import Foundation
import SpringSupport
import Testing

@testable import Driver

@Suite struct SpringAotTests {
    private func input(_ classes: [String], manifest: [String: String] = [:]) -> SpringAotInput {
        SpringAotInput(
            path: "in", manifest: manifest, contains: { classes.contains($0) },
            initializers: { classes.filter { $0.hasSuffix(springAotInitializerSuffix) } })
    }

    private let generated = ["a/App", "a/App__ApplicationContextInitializer"]

    @Test func findsTheInitializerOfTheEntryClass() {
        let found = SpringAotDetection.processed(application: "a/App")
        #expect(detectSpringAot([input(generated, manifest: ["Start-Class": "a.App"])], mainClass: nil) == found)
        #expect(detectSpringAot([input(generated)], mainClass: "a.App") == found)
        // Without a name, one initializer beside its class tells.
        #expect(detectSpringAot([input(generated)], mainClass: nil) == found)
    }

    @Test func leavesOtherProgramsAlone() {
        let boot = input(["a/App"], manifest: ["Start-Class": "a.App", "Main-Class": "org.Launcher"])
        #expect(detectSpringAot([boot], mainClass: nil) == .none)
        // The initializer of another application, or of a library, does not count.
        #expect(detectSpringAot([input(generated + ["b/Tool"])], mainClass: "b.Tool") == .none)
        #expect(detectSpringAot([input(["a/App__ApplicationContextInitializer"])], mainClass: nil) == .none)
        let two = input(generated + ["b/App", "b/App__ApplicationContextInitializer"])
        #expect(detectSpringAot([two], mainClass: nil) == .none)
    }

    @Test func reportsAManifestWithoutTheGeneratedClasses() {
        let claimed = input(["a/App"], manifest: ["Start-Class": "a.App", "Spring-Boot-Native-Processed": "true"])
        #expect(detectSpringAot([claimed], mainClass: nil) == .incomplete(expected: "a/App__ApplicationContextInitializer"))
    }

    private func directory(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sb-aot-\(UUID().uuidString)")
        for (name, text) in files {
            let file = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        return root
    }

    private func resolve(
        _ root: URL, _ mode: SpringAotMode, _ change: (inout BuildRequest) -> Void = { _ in }
    ) throws -> (BuildRequest, [String]) {
        var request = BuildRequest(output: "out", runtimeDir: "runtime", inputs: [root.path])
        request.springAot = mode
        change(&request)
        var warnings: [String] = []
        try resolveSpringAot(&request, warn: { warnings.append($0) })
        return (request, warnings)
    }

    private var classes: [String: String] {
        ["a/App.class": "", "a/App__ApplicationContextInitializer.class": ""]
    }

    @Test func givesADetectedApplicationWhatItNeeds() throws {
        let root = try directory(classes)
        defer { try? FileManager.default.removeItem(at: root) }
        let (auto, said) = try resolve(root, .auto)
        #expect(auto.springAotApplication == "a.App")
        #expect(auto.reflection == .app && auto.missingClasses == .runtime)
        #expect(said.count == 1)
        let (chosen, _) = try resolve(root, .enabled) {
            $0.reflection = .full
            $0.reflectionGiven = true
        }
        #expect(chosen.reflection == .full && chosen.missingClasses == .runtime)
        let (off, nothing) = try resolve(root, .disabled)
        #expect(off.springAotApplication == nil && off.reflection == .minimal && nothing.isEmpty)
    }

    /// Detection may choose options for the user, but never an experimental reflection mode.
    @Test func neverChoosesAnExperimentalReflectionMode() throws {
        for files in [classes, ["a/App.class": ""], classes.merging(["spring.properties": "spring.aot.enabled=false\n"]) { a, _ in a }] {
            let root = try directory(files)
            defer { try? FileManager.default.removeItem(at: root) }
            for mode in [SpringAotMode.auto, .enabled, .disabled] {
                guard let (request, _) = try? resolve(root, mode) else { continue }
                #expect(!request.reflection.isExperimental)
            }
        }
    }

    @Test func reportsTheOptionsAndTheGeneratedClasses() throws {
        let root = try directory(classes)
        defer { try? FileManager.default.removeItem(at: root) }
        let (request, _) = try resolve(root, .auto)
        let report = springAotReport(request, classes: ["a/App__ApplicationContextInitializer", "a/B__BeanDefinitions", "a/B"])
        #expect(report["reflection"] as? String == "app")
        #expect(report["reflection_chosen_by"] as? String == "detection")
        #expect(report["missing_classes"] as? String == "runtime")
        let generated = report["generated"] as? [String: [String]]
        #expect(generated?["initializers"] == ["a.App__ApplicationContextInitializer"])
        #expect(generated?["bean_definitions"] == ["a.B__BeanDefinitions"])
        #expect(generated?["autowiring"] == [])
    }

    @Test func refusesEnabledWithoutGeneratedClasses() throws {
        let root = try directory(["a/App.class": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: (any Error).self) { try resolve(root, .enabled) }
        let (auto, said) = try resolve(root, .auto)
        #expect(auto.springAotApplication == nil && auto.reflection == .minimal && said.isEmpty)
    }

    @Test func respectsSpringPropertiesThatTurnItOff() throws {
        let root = try directory(classes.merging(["spring.properties": "spring.aot.enabled=false\n"]) { a, _ in a })
        defer { try? FileManager.default.removeItem(at: root) }
        let (auto, said) = try resolve(root, .auto)
        #expect(auto.springAotApplication == nil && auto.reflection == .minimal && said.count == 1)
        #expect(throws: (any Error).self) { try resolve(root, .enabled) }
    }
}
