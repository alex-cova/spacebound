import Analysis
import ClassFile
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

@Suite("Layout cache")
struct LayoutCacheTests {
    private static func classFile(_ name: String, code: [UInt8]) -> ClassFile {
        let asm = Asm()
        return asm.build(
            thisClass: name,
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "run", desc: "()I",
                    maxStack: 1, maxLocals: 0, code: code)
            ])
    }

    @Test("Layout cache round-trips slots, shared numbers and enum classes")
    func roundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spacebound-layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = LayoutCacheData(
            slots: [("foo", "()V"), ("bar", "(I)I")],
            sharedSlots: ["foo\n()V": 3, "bar\n(I)I": 7],
            enumClasses: ["A", "B"])
        LayoutCache.store(data, cacheDir: dir.path, key: "test")
        let loaded = try #require(LayoutCache.load(cacheDir: dir.path, key: "test"))
        #expect(loaded.slots.map { "\($0.name)\t\($0.descriptor)" } == ["foo\t()V", "bar\t(I)I"])
        #expect(loaded.sharedSlots == data.sharedSlots)
        #expect(loaded.enumClasses == data.enumClasses)
        let nilShared = LayoutCacheData(slots: [], sharedSlots: nil, enumClasses: [])
        LayoutCache.store(nilShared, cacheDir: dir.path, key: "none")
        let loadedNil = try #require(LayoutCache.load(cacheDir: dir.path, key: "none"))
        #expect(loadedNil.sharedSlots == nil)
        #expect(loadedNil.slots.isEmpty)
        LayoutCache.store(data, cacheDir: dir.path, key: "corrupt")
        let url = dir.appendingPathComponent("layout/v1/corrupt.txt")
        try "garbage\n".write(to: url, atomically: true, encoding: .utf8)
        #expect(LayoutCache.load(cacheDir: dir.path, key: "corrupt") == nil)
    }

    @Test("Layout key ignores method body changes but changes with member shape or hierarchy")
    func keyStability() throws {
        let a1 = Self.classFile("A", code: [0x04, 0xAC]) // iconst_1; ireturn
        let a2 = Self.classFile("A", code: [0x05, 0xAC]) // iconst_2; ireturn
        func key(_ classes: [String: ClassFile], compiler: String = "one") -> String {
            LayoutCache.key(
                compiler: compiler, classes: classes, reserved: [], libraries: [], pinnedNumbers: [:],
                extraParts: ["test"], cacheDir: nil)
        }
        #expect(key(["A": a1]) == key(["A": a2]))
        #expect(key(["A": a1]) != key(["A": a1], compiler: "another"))
        let asm = Asm()
        let changed = asm.build(
            thisClass: "A",
            methods: [
                Asm.AsmMethod(
                    access: 0x0001, name: "run", desc: "()I",
                    maxStack: 1, maxLocals: 1, code: [0x04, 0xAC]),
                Asm.AsmMethod(
                    access: 0x0009, name: "other", desc: "()V",
                    maxStack: 0, maxLocals: 0, code: [0xB1]),
            ])
        #expect(key(["A": a1]) != key(["A": changed]))
        let sub = Asm().build(
            thisClass: "A", superClass: "B",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "run", desc: "()I",
                    maxStack: 1, maxLocals: 0, code: [0x04, 0xAC])
            ])
        #expect(key(["A": a1]) != key(["A": sub]))
    }
}
