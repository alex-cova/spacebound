import Foundation
import Testing

@testable import Driver

@Suite("Compressed resources of an archive")
struct DeflateMatchTests {
    @Test("Deflate data matches the bytes that it expands to, and no others")
    func expandsTo() {
        // `echo -n hellohellohello | raw deflate`
        let compressed = Data([0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0xCF, 0x80, 0x13, 0x00])
        let text = Data("hellohellohello".utf8)
        #expect(expands(compressed, to: text))
        #expect(!expands(compressed, to: Data("hellohellohellO".utf8)))
        #expect(!expands(compressed, to: text.dropLast()))
        #expect(!expands(compressed, to: text + Data([0])))
        #expect(!expands(compressed.dropLast(3), to: text))
    }
}
