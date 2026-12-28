import Foundation
import Testing

@testable import Driver

@Suite("Default build JDK version")
struct JDKVersionTests {
    private func release(_ text: String) throws -> (dir: String, release: JDKRelease) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-jdk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try text.write(to: dir.appendingPathComponent("release"), atomically: true, encoding: .utf8)
        return (dir.path, try readJDKRelease(javaHome: dir.path))
    }

    @Test("Parses major versions")
    func parsesMajor() {
        #expect(javaMajorVersion("21.0.11") == 21)
        #expect(javaMajorVersion("27.0.1.1") == 27)
        #expect(javaMajorVersion("1.8.0_402") == 8)
        #expect(javaMajorVersion("") == nil)
        #expect(javaMajorVersion("garbage") == nil)
        #expect(javaMajorVersion("21-ea") == nil)
    }

    @Test("Accepts JDK 21 and rejects JDK 27 with path and suggestion")
    func versions() throws {
        let ok = try release("""
            JAVA_VERSION="21.0.11"
            JAVA_RUNTIME_VERSION="21.0.11+9-LTS"
            """)
        defer { try? FileManager.default.removeItem(atPath: ok.dir) }
        #expect(throws: Never.self) { try requireDefaultBuildJDK(ok.release) }

        let old = try release("""
            JAVA_VERSION="27.0.1.1"
            JAVA_RUNTIME_VERSION="27.0.1.1+4-LTS"
            """)
        defer { try? FileManager.default.removeItem(atPath: old.dir) }
        do {
            try requireDefaultBuildJDK(old.release)
            Issue.record("JDK 27 was accepted")
        } catch {
            let message = String(describing: error)
            #expect(message.contains("JDK 27"))
            #expect(message.contains(old.dir))
            #expect(message.contains("--jdk <JDK 21>"))
        }
    }

    @Test("Missing and malformed release files are clear errors")
    func missingAndMalformed() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-no-jdk-\(UUID().uuidString)")
        do {
            _ = try readJDKRelease(javaHome: missing.path)
            Issue.record("missing release file was accepted")
        } catch {
            let message = String(describing: error)
            #expect(message.contains(missing.path))
            #expect(message.contains("--jdk <JDK 21>"))
        }

        let malformed = try release("""
            IMPLEMENTOR="Broken"
            JAVA_VERSION="not-a-version"
            """)
        defer { try? FileManager.default.removeItem(atPath: malformed.dir) }
        do {
            try requireDefaultBuildJDK(malformed.release)
            Issue.record("malformed release was accepted")
        } catch {
            let message = String(describing: error)
            #expect(message.contains(malformed.dir))
            #expect(message.contains("not-a-version"))
            #expect(message.contains("--jdk <JDK 21>"))
        }
    }
}
