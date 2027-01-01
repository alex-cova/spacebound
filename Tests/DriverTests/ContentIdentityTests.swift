import Foundation
import Testing

@testable import Driver

@Suite("Identities by content")
struct ContentIdentityTests {
    private let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("identity-\(UUID().uuidString)")

    @Test("A file of a JDK that is rewritten with its size and time is another one")
    func platformFiles() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let jmods = root.appendingPathComponent("jmods")
        try FileManager.default.createDirectory(at: jmods, withIntermediateDirectories: true)
        let file = jmods.appendingPathComponent("java.base.jmod")
        let time = Date(timeIntervalSince1970: 1_000_000)
        func parts(_ text: String) throws -> [String] {
            // In place, which keeps the inode.
            if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
            let handle = try FileHandle(forWritingTo: file)
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
            try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: file.path)
            return platformKeyParts(javaHome: root.path, source: .jmod)
        }
        let first = try parts("one")
        #expect(try parts("two") != first)
        #expect(try parts("one") == first)
    }
}
