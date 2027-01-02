import Foundation
import Testing

@testable import Codegen

@Suite struct InlineAllocationTests {
    /// Compiled code has the allocator's size classes built in.
    @Test func cellSizesAreTheRuntimes() throws {
        let header = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("runtime/sb_gc.h")
        let text = try String(contentsOf: header, encoding: .utf8)
        let start = try #require(text.range(of: "sb_gc_sizes[] = {"))
        let end = try #require(text.range(of: "}", range: start.upperBound..<text.endIndex))
        let sizes = text[start.upperBound..<end.lowerBound]
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        #expect(Array(sizes.prefix(InlineAllocation.cellSizes.count)) == InlineAllocation.cellSizes)
    }

    @Test func sizesTakeTheSmallestCellThatFits() {
        #expect(InlineAllocation.sizeClass(8) == 0)
        #expect(InlineAllocation.sizeClass(16) == 0)
        #expect(InlineAllocation.sizeClass(17) == 1)
        #expect(InlineAllocation.sizeClass(256) == InlineAllocation.cellSizes.count - 1)
        #expect(InlineAllocation.sizeClass(257) == nil)
    }
}
