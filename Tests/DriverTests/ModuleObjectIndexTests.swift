import Foundation
import Testing

@testable import Driver

@Suite("Index of the objects of earlier builds")
struct ModuleObjectIndexTests {
    @Test("A damaged index is a miss")
    func damaged() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("module-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(ModuleObjectIndex.load(file, count: 2) == nil)
        let digests = [String(repeating: "a1", count: 32), String(repeating: "0f", count: 32)]
        for (text, expected) in [
            (digests.joined(separator: "\n") + "\n", digests),
            (digests[0] + "\n", nil),
            (digests[0] + "\n" + digests[1].dropLast(), nil),
            (digests[0] + "\n../" + digests[1].dropLast(3), nil),
        ] as [(String, [String]?)] {
            try text.write(to: file, atomically: true, encoding: .utf8)
            #expect(ModuleObjectIndex.load(file, count: 2) == expected)
        }
    }
}
