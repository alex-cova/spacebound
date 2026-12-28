import Analysis
import ClassFile
import Foundation
import Testing

@testable import Driver

struct SpringReflectionTests {
    @Test func springRoots() throws {
        guard let location = ProcessInfo.processInfo.environment["SPACEBOUND_SPRING_PROBE"] else { return }
        let files = try ClassSource.load(path: location + "/app")
            + ClassSource.load(path: location + "/outside.jar")
        var classes: [String: ClassFile] = [:]
        for file in files {
            let parsed = try ClassFile.parse(file.data, source: file.name)
            classes[parsed.thisClass] = parsed
        }
        let framework = LazyClassCatalog(index: try ClassSource.buildIndex(path: "fixtures/boot/target/beta.jar"))
        let names = Set(classes.keys)
        var analyzer = SpringReflection(names: names, application: names, load: {
            classes[$0] ?? (try? framework.load(binary: $0))
        })
        let roots = analyzer.analyze(main: "app/Controllers")
        let identities = Set(roots.keys.map { $0.target.identity })
        #expect(identities.contains("app/Controllers$Handler.echo(Ljava/util/Map;)Ljava/util/List;"))
        #expect(identities.contains("app/Controllers$Base.setValue(Ljava/lang/Object;)V"))
        #expect(identities.contains("app/Controllers$Base.getValue()Ljava/lang/Object;"))
        #expect(identities.contains("app/Controllers$Nested.text()Ljava/lang/String;"))
        #expect(!identities.contains { $0.contains("unused") || $0.contains("Outside") })
        let entry = MethodRef(className: "app/Controllers", name: "main", descriptor: "([Ljava/lang/String;)V")
        let result = computeReachability(entries: [entry], classes: classes, requirements: roots)
        #expect(!result.methods.contains { $0.name == "unused" })
        #expect(!result.classes.contains("app/Controllers$Dependency"))
        #expect(!result.classes.contains("dependency/Outside"))
        #expect(result.methods.contains { $0.name == "echo" && $0.className == "app/Controllers$Handler" })

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var request = BuildRequest(
            output: location + "/fresh", mainClass: "app.Controllers",
            runtimeDir: root.appendingPathComponent("runtime").path,
            inputs: [location + "/app", location + "/outside.jar"],
            jdkHome: ProcessInfo.processInfo.environment["JAVA_HOME"], reflection: .app,
            optimization: .speed, missingClasses: .runtime)
        request.inferApplicationReflection = true
        try runBuild(request)
        request.cacheDir = location + "/cache"
        request.output = location + "/cold"
        try runBuild(request)
        request.output = location + "/warm"
        request.verifyModuleIndex = true
        try runBuild(request)
        // Mach-O UUIDs and code signatures depend on the output path.
        // Compare the linked sections and run both images.
        func output(_ executable: String, _ arguments: [String]) throws -> Data {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            return bytes
        }
        let fresh = location + "/fresh"
        let warm = location + "/warm"
        #expect(try output(fresh, []) == output(warm, []))
        #if os(macOS)
        for (segment, section) in [("__TEXT", "__text"), ("__TEXT", "__const"), ("__DATA", "__data")] {
            let a = try output("/usr/bin/otool", ["-s", segment, section, fresh])
            let b = try output("/usr/bin/otool", ["-s", segment, section, warm])
            #expect(a.split(separator: 10).dropFirst() == b.split(separator: 10).dropFirst())
        }
        #endif
    }

    @Test func buildSpringFixture() throws {
        guard let directory = ProcessInfo.processInfo.environment["SPACEBOUND_BOOT_GATE"] else { return }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let properties = URL(fileURLWithPath: directory).appendingPathComponent("app")
        try FileManager.default.createDirectory(at: properties, withIntermediateDirectories: true)
        try "spring.aot.enabled=true\n".write(to: properties.appendingPathComponent("spring.properties"),
            atomically: true, encoding: .utf8)
        var request = BuildRequest(
            output: directory + "/beta", statsJson: directory + "/stats.json",
            runtimeDir: root.appendingPathComponent("runtime").path,
            inputs: [properties.path, root.appendingPathComponent("fixtures/boot/target/beta.jar").path],
            jdkHome: ProcessInfo.processInfo.environment["JAVA_HOME"],
            reflection: .app, optimization: .speed, missingClasses: .runtime)
        request.inferApplicationReflection = true
        try runBuild(request)
    }
}
