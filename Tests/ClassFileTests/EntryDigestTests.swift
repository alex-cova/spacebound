import Foundation
import Testing

@testable import ClassFile

/// The CRC-32 register after `bytes`, without the final complement.
private func crcRegister(_ bytes: [UInt8]) -> UInt32 {
    var register: UInt32 = 0xFFFF_FFFF
    for byte in bytes {
        register ^= UInt32(byte)
        for _ in 0 ..< 8 { register = register & 1 == 1 ? (register >> 1) ^ 0xEDB8_8320 : register >> 1 }
    }
    return register
}

/// `prefix` and four bytes that give it the CRC-32 of `other`.
private func forged(_ prefix: [UInt8], like other: [UInt8]) -> [UInt8] {
    var before = crcRegister(other)
    for _ in 0 ..< 32 {
        before = before & 0x8000_0000 != 0 ? ((before ^ 0xEDB8_8320) << 1) | 1 : before << 1
    }
    let patch = crcRegister(prefix) ^ before
    return prefix + (0 ..< 4).map { UInt8(truncatingIfNeeded: patch >> ($0 * 8)) }
}

@Suite("Identities of jar entries")
struct EntryDigestTests {
    @Test("Entries with one CRC-32 and size have their own fingerprints", arguments: [false, true])
    func checksumCollision(nested: Bool) throws {
        let first = Array("the first class file, 0000".utf8)
        let second = forged(Array("another class file 22".utf8) + [0], like: first)
        #expect(second.count == first.count)
        #expect(crcRegister(second) == crcRegister(first))
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("digests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func zip(_ arguments: [String], in directory: URL) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.currentDirectoryURL = directory
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        func fingerprint(_ bytes: [UInt8], _ name: String) throws -> String {
            let entries = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: entries, withIntermediateDirectories: true)
            try Data(bytes).write(to: entries.appendingPathComponent("A.class"))
            var jar = root.appendingPathComponent(name + ".jar")
            try zip(["-q", "-X", jar.path, "A.class"], in: entries)
            if nested {
                let outer = root.appendingPathComponent(name + "-outer")
                try FileManager.default.createDirectory(at: outer, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: jar, to: outer.appendingPathComponent("lib.jar"))
                jar = root.appendingPathComponent(name + "-outer.jar")
                try zip(["-q", "-X", jar.path, "lib.jar"], in: outer)
            }
            return try #require(try ClassSource.buildIndex(path: jar.path).locations["A"]).fingerprint
        }
        let one = try fingerprint(first, "one")
        #expect(try fingerprint(second, "two") != one)
        #expect(try fingerprint(first, "again") == one)
    }
}
