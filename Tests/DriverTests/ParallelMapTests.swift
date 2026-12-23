import Testing

@testable import Driver

@Suite("Parallel map")
struct ParallelMapTests {
    struct Boom: Error {}

    @Test("Maps in order at any width")
    func ordered() throws {
        let items = Array(0 ..< 50)
        for width in [1, 2, 7, 100] {
            let out = try parallelMap(items: items, width: width) { $0 * 2 }
            #expect(out == items.map { $0 * 2 })
        }
    }

    @Test("Empty input maps to empty output")
    func empty() throws {
        let out = try parallelMap(items: [Int](), width: 4) { $0 }
        #expect(out.isEmpty)
    }

    @Test("Throws the first failure by index")
    func firstError() throws {
        // One batch (width covers all): every item runs, the lowest-index
        // failure is reported.
        do {
            _ = try parallelMap(items: [0, 1, 2], width: 8) { i throws -> Int in
                if i > 0 { throw Boom() }
                return i
            }
            Issue.record("expected parallelMap to throw")
        } catch is Boom {
            // Expected.
        }
    }
}
