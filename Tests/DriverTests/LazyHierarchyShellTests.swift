import Analysis
import ClassFile
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

/// Lazy jar ingest materializes reachable classes during reachability, after
/// the first JDK hierarchy-shell expansion. The shells must be expanded
/// again once the closure is complete, or assignability walks stop at the
/// first unloaded middle (Spring's `ManagedProperties` → `Map`) and valid
/// bytecode rejects. The eager directory path never had this gap, so the
/// jar build must report the same diagnostics as the directory build.
@Suite("Lazy jar hierarchy shells")
struct LazyHierarchyShellTests {
    @Test("Lazy jar ingest sees the same JDK supers as eager dirs")
    func lazyJarSeesJDKSsupers() throws {
        let spacebound = try builtSpaceboundURL()
        let jdkHome = try #require(testJDKHome())

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-lazyshell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        try InventoryProbeClasses.writePropsSubclass(to: work)

        let jarURL = work.appendingPathComponent("sub.jar")
        let jarTool = URL(fileURLWithPath: jdkHome).appendingPathComponent("bin/jar").path
        try runChecked(executable: "/usr/bin/env", args: [
            jarTool, "-c", "-f", jarURL.path, "-C", work.path, "Sub.class",
        ])

        let jarErr = try runBuild(
            spacebound: spacebound.path, jdkHome: jdkHome, input: jarURL.path,
            output: work.appendingPathComponent("out-jar").path,
            cache: work.appendingPathComponent("cache-jar").path)
        #expect(!jarErr.contains("not assignable"))

        let dirErr = try runBuild(
            spacebound: spacebound.path, jdkHome: jdkHome, input: work.path,
            output: work.appendingPathComponent("out-dir").path,
            cache: work.appendingPathComponent("cache-dir").path)
        #expect(!dirErr.contains("not assignable"))
    }

    @Test("Shell expansion skips supers outside java.base")
    func skipsNonJavaBaseSupers() throws {
        let jdkHome = try #require(testJDKHome())
        // `java.beans` lives in java.desktop, not java.base: a shell source
        // that only ships java.base must skip it, not fail the build.
        let fake = Asm().build(
            thisClass: "Fake", superClass: "java/beans/PropertyDescriptor", methods: [])
        let fake2 = Asm().build(
            thisClass: "Fake2", superClass: "java/util/AbstractMap", methods: [])
        var universe = Universe(
            app: ["Fake": fake, "Fake2": fake2], loadOrder: ["Fake", "Fake2"], libNames: [],
            archives: [], all: ["Fake": fake, "Fake2": fake2],
            hierarchy: ClassHierarchy(classes: ["Fake": fake, "Fake2": fake2]),
            reserved: [], lazyCatalog: nil, indexedClassCount: nil)
        try expandJDKHierarchyShells(
            platform: try openPlatform(javaHome: jdkHome, source: .auto), runtimeDirectory: "", into: &universe)
        #expect(universe.app["Fake"] != nil)
        #expect(universe.app["java/beans/PropertyDescriptor"] == nil)
        #expect(universe.app["java/util/Map"] != nil)
    }

    private func runBuild(
        spacebound: String, jdkHome: String, input: String, output: String, cache: String
    ) throws -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = [
            spacebound, "build", "--jdk", jdkHome, "--admit", "java/util/Map",
            "--main-class", "Sub", "-o", output, "--cache-dir", cache, input,
        ]
        let err = Pipe()
        proc.standardError = err
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        return String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    private func runChecked(executable: String, args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
    }
}

private func testJDKHome() -> String? {
    let fm = FileManager.default
    func hasClasses(_ home: String) -> Bool {
        ["lib/modules", "jmods/java.base.jmod"].contains {
            fm.fileExists(atPath: (home as NSString).appendingPathComponent($0))
        }
    }
    if let env = ProcessInfo.processInfo.environment["JAVA_HOME"], hasClasses(env) {
        return env
    }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    proc.arguments = ["java", "-XshowSettings:properties", "-version"]
    let err = Pipe()
    proc.standardError = err
    proc.standardOutput = Pipe()
    do {
        try proc.run()
    } catch {
        return nil
    }
    proc.waitUntilExit()
    let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    for line in text.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("java.home"), let eq = trimmed.firstIndex(of: "=") else { continue }
        let home = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if hasClasses(home) { return home }
    }
    return nil
}
