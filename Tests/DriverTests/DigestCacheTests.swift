import Foundation
import Testing

@testable import Driver

@Suite struct DigestCacheTests {
    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-digests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func cache(_ dir: URL, settling: Double = 0) -> DigestCache {
        DigestCache(cacheDir: dir.appendingPathComponent("cache").path, key: ["k"], settling: settling)
    }

    @Test func unchangedFilesAreNotReadAgain() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a")
        try Data("one".utf8).write(to: file)
        let first = cache(dir)
        let digest = try #require(first.digest(of: file.path))
        first.save()
        let second = cache(dir)
        #expect(second.digest(of: file.path) == digest)
        #expect(second.filesRead == 0)
    }

    @Test func sameSizeEditWithRestoredTimeIsSeen() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a")
        try Data("one".utf8).write(to: file)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let first = cache(dir)
        let digest = try #require(first.digest(of: file.path))
        first.save()
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: Data("two".utf8))
        try handle.close()
        try FileManager.default.setAttributes(
            [.modificationDate: attributes[.modificationDate]!], ofItemAtPath: file.path)
        #expect(cache(dir).digest(of: file.path) != digest)
    }

    @Test func replacedFileIsSeen() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a")
        try Data("one".utf8).write(to: file)
        let first = cache(dir)
        let digest = try #require(first.digest(of: file.path))
        first.save()
        try Data("two".utf8).write(to: file, options: .atomic)
        #expect(cache(dir).digest(of: file.path) != digest)
    }

    @Test func recentlyWrittenFilesAreReadAgain() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a")
        try Data("one".utf8).write(to: file)
        let first = cache(dir, settling: 3600)
        _ = first.digest(of: file.path)
        first.save()
        let second = cache(dir, settling: 3600)
        _ = second.digest(of: file.path)
        #expect(second.filesRead == 1)
    }
}
