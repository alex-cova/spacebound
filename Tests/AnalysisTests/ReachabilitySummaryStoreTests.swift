import ClassFile
import Foundation
import Testing

@testable import Analysis

@Suite("Reachability summary store")
struct ReachabilitySummaryStoreTests {
    private func ref(_ name: String) -> MethodRef {
        MethodRef(className: "Main", name: name, descriptor: "()V")
    }

    @Test("Body edits append a delta and leave the base archive untouched")
    func deltaAppendAndLoad() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = dir.appendingPathComponent("summary.bin")
        let delta = base.appendingPathExtension("delta")
        let first = ReachabilitySummaryStore(fileURL: base)
        first.record(ref("a"), classDigest: "d1", variant: "v", actions: [.noteClass("A")])
        first.save()
        #expect(first.fullWrites == 1)
        #expect(first.deltaWrites == 0)
        #expect(FileManager.default.fileExists(atPath: base.path))
        #expect(!FileManager.default.fileExists(atPath: delta.path))
        let originalBase = try Data(contentsOf: base)

        let second = ReachabilitySummaryStore(fileURL: base)
        #expect(second.priorCount == 1)
        #expect(second.lookup(ref("a"), classDigest: "d1", variant: "v") != nil)
        #expect(second.lookup(ref("a"), classDigest: "d2", variant: "v") == nil)
        second.record(ref("b"), classDigest: "d2", variant: "v", actions: [.noteClass("B")])
        second.save()
        #expect(second.deltaWrites == 1)
        #expect(second.fullWrites == 0)
        #expect(try Data(contentsOf: base) == originalBase)
        #expect(FileManager.default.fileExists(atPath: delta.path))

        let third = ReachabilitySummaryStore(fileURL: base)
        #expect(third.priorCount == 2)
        #expect(third.lookup(ref("a"), classDigest: "d1", variant: "v") != nil)
        #expect(third.lookup(ref("b"), classDigest: "d2", variant: "v") != nil)
        #expect(third.lookup(ref("c"), classDigest: "d3", variant: "v") == nil)
    }

    @Test("A large delta compacts back into the base archive")
    func deltaCompaction() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = dir.appendingPathComponent("summary.bin")
        let delta = base.appendingPathExtension("delta")
        let first = ReachabilitySummaryStore(fileURL: base)
        first.record(ref("a"), classDigest: "d1", variant: "v", actions: [.noteClass("A")])
        first.save()

        // The small base gives a 64 KiB delta limit; one huge action forces compaction.
        let second = ReachabilitySummaryStore(fileURL: base)
        second.record(
            ref("b"), classDigest: "d2", variant: "v",
            actions: [.noteClass(String(repeating: "x", count: 80_000))])
        second.save()
        #expect(second.fullWrites == 1)
        #expect(second.deltaWrites == 0)
        #expect(!FileManager.default.fileExists(atPath: delta.path))

        let third = ReachabilitySummaryStore(fileURL: base)
        #expect(third.priorCount == 2)
        #expect(third.lookup(ref("a"), classDigest: "d1", variant: "v") != nil)
        #expect(third.lookup(ref("b"), classDigest: "d2", variant: "v") != nil)
    }

    @Test("A damaged delta is ignored as a safe miss")
    func corruptDelta() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = dir.appendingPathComponent("summary.bin")
        let delta = base.appendingPathExtension("delta")
        let first = ReachabilitySummaryStore(fileURL: base)
        first.record(ref("a"), classDigest: "d1", variant: "v", actions: [.noteClass("A")])
        first.save()
        try "broken".write(to: delta, atomically: true, encoding: .utf8)
        let second = ReachabilitySummaryStore(fileURL: base)
        #expect(second.priorCount == 1)
        #expect(second.lookup(ref("a"), classDigest: "d1", variant: "v") != nil)
    }
    @Test("Huge cache counts are rejected before reserving storage")
    func hugeCounts() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-summary-bad-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("bad.bin")
        var bytes = Array("SBRH".utf8)
        bytes += [4, 0, 0, 0] // version 4
        bytes += [0xFF, 0xFF, 0xFF, 0xFF] // string count
        try Data(bytes).write(to: file)
        let store = ReachabilitySummaryStore(fileURL: file)
        #expect(store.unreadable)
        #expect(store.priorCount == 0)
    }

    @Test("The summaries that perform an action are found by any number of jobs")
    func performersFound() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = dir.appendingPathComponent("summary.bin")
        let count = 2000
        let first = ReachabilitySummaryStore(fileURL: base)
        for i in 0 ..< count {
            first.record(
                ref("m\(i)"), classDigest: "d", variant: "v", facts: [(fact: "f\(i)", answer: "a")],
                actions: [.noteClass("C\(i)"), .noteCall(ref("n\(i)"))])
        }
        first.save()

        for jobs in [1, 4] {
            let store = ReachabilitySummaryStore(fileURL: base)
            store.jobs = jobs
            let methods = (0 ..< count).map { (ref: ref("m\($0)"), digest: "d", variants: ["v"]) }
            let found = store.entries(
                performing: [.noteClass("C7"), .noteClass("C1999"), .noteClass("D")], of: methods,
                usesThreadPool: false)
            #expect(found.map(\.performed) == [[.noteClass("C7")], [.noteClass("C1999")]], "jobs \(jobs)")
            #expect(found.map { $0.facts.map(\.fact) } == [["f7"], ["f1999"]])
            // A fact is checked at each lookup.
            #expect(store.lookup(ref("m7"), classDigest: "d", variant: "v") { _ in "a" }
                == [.noteClass("C7"), .noteCall(ref("n7"))])
            #expect(store.lookup(ref("m7"), classDigest: "d", variant: "v") { _ in "other" } == nil)
        }

        // One changed byte, and nothing of the file is read.
        var bytes = try Data(contentsOf: base)
        bytes[bytes.count / 2] ^= 1
        try bytes.write(to: base)
        let damaged = ReachabilitySummaryStore(fileURL: base)
        damaged.jobs = 4
        #expect(damaged.unreadable)
        #expect(damaged.lookup(ref("m7"), classDigest: "d", variant: "v") { _ in "a" } == nil)
    }
}
