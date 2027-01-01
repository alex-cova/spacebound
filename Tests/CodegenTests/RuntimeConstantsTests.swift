import Foundation
import Testing

@testable import Codegen

@Suite("Runtime/codegen shared constants")
struct RuntimeConstantsTests {
    @Test("Card-table constants match runtime/internal/gc.h")
    func cardConstants() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let header = try String(
            contentsOf: root.appendingPathComponent("runtime/internal/gc.h"), encoding: .utf8)
        #expect(header.contains("#define SB_GC_CARD_SHIFT \(gcCardShift)"))
        #expect(header.contains("#define SB_GC_CARDS ((size_t)1 << \(Int(log2(Double(gcCardCount)))))"))
        #expect(header.contains("unsigned char *spacebound_gc_cards"))
    }
}
