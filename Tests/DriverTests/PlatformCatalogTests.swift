import ClassFile
import Foundation
import Testing

@testable import Driver

/// A JDK with `java.base` alone, whose classes cannot be read.
private struct UnreadableJDK: PlatformModuleProvider {
    var source: PlatformSource { .jimage }
    var javaHome: String { "/jdk" }
    func location(ofModule module: String) -> String { "/jdk/lib/modules" }
    func modules() throws -> [ModuleDescriptor] { [] }
    func hasModule(_ module: String) -> Bool { module == "java.base" }
    func classNames(in module: String) throws -> [String] { [] }
    func containsClass(_ name: String, in module: String) throws -> Bool { try fail(module) }
    func readClass(_ name: String, in module: String) throws -> Data? { try fail(module) }
    func resourcePaths(in module: String) throws -> [String] { [] }
    func readResource(_ path: String, in module: String) throws -> Data? { nil }
    func readRuntimeFile(_ path: String, in module: String) throws -> Data? { nil }

    private func fail<T>(_ module: String) throws -> T {
        throw PlatformError.damaged(path: "/jdk/lib/modules", why: "test")
    }
}

/// The same JDK with no classes at all, and no failures.
private struct SmallJDK: PlatformModuleProvider {
    var source: PlatformSource { .jimage }
    var javaHome: String { "/jdk" }
    func location(ofModule module: String) -> String { "/jdk/lib/modules" }
    func modules() throws -> [ModuleDescriptor] { [] }
    func hasModule(_ module: String) -> Bool { module == "java.base" }
    func classNames(in module: String) throws -> [String] { [] }
    func containsClass(_ name: String, in module: String) throws -> Bool { false }
    func readClass(_ name: String, in module: String) throws -> Data? { nil }
    func resourcePaths(in module: String) throws -> [String] { [] }
    func readResource(_ path: String, in module: String) throws -> Data? { nil }
    func readRuntimeFile(_ path: String, in module: String) throws -> Data? { nil }
}

@Suite struct PlatformCatalogTests {
    /// A class that is there and cannot be read must not pass for an absent one:
    /// `--missing-classes=runtime` would compile a `NoClassDefFoundError`.
    @Test func aClassThatCannotBeReadIsNotAbsent() {
        let catalog = OnDemandJDKCatalog(platform: UnreadableJDK(), runtimeDirectory: "/none")
        #expect(catalog.canProvide(binary: "java/util/ArrayList"))
        #expect(!catalog.isOutsideModules("java/util/ArrayDeque"))
        #expect(throws: PlatformError.self) { try catalog.load(binary: "java/util/HashMap") }
        #expect(catalog.loadFailures.count == 3)
        #expect(catalog.loadFailures.allSatisfy { $0.contains("damaged") })
        #expect(throws: (any Error).self) { try throwJDKLoadFailures(catalog) }
    }

    @Test func namesTheModuleThatAJDKLacks() {
        let catalog = OnDemandJDKCatalog(platform: SmallJDK(), runtimeDirectory: "/none")
        #expect(catalog.absentModule(of: "javax/naming/Context") == "java.naming")
        #expect(catalog.absentModule(of: "java/util/NoSuchClass") == nil)
        #expect(catalog.loadFailures.isEmpty)
    }

    @Test func aRewrittenImageChangesTheCacheKey() throws {
        let home = NSTemporaryDirectory() + "platform-key-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: home + "/lib", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data([1]).write(to: URL(fileURLWithPath: home + "/lib/modules"))
        let before = platformKeyParts(javaHome: home, source: .auto)
        #expect(platformKeyParts(javaHome: home, source: .auto) == before)
        #expect(platformKeyParts(javaHome: home, source: .jmod) != before)
        try Data([1, 2]).write(to: URL(fileURLWithPath: home + "/lib/modules"))
        #expect(platformKeyParts(javaHome: home, source: .auto) != before)
    }
}
