import Foundation
import Testing

@testable import Codegen

/// Compiled code reads String fields at the offsets of StringLayout; the
/// runtime's string_t must have them there (its static asserts name them).
@Suite("String layout")
struct StringLayoutTests {
    // The offsets are asserted in the unit, the codings in its header.
    private func header() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try ["runtime/strings/strings.c", "runtime/internal/strings.h"]
            .map { try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }
            .joined()
    }

    @Test func offsetsAgreeWithTheRuntime() throws {
        let text = try header()
        for (field, offset) in [
            ("length_", StringLayout.lengthOffset), ("coder_", StringLayout.coderOffset),
            ("value_", StringLayout.valueOffset),
        ] {
            #expect(text.contains("_Static_assert(offsetof(string_t, \(field)) == \(offset),"), "\(field)")
        }
        #expect(text.contains("enum { STRING_LATIN1 = \(StringLayout.latin1), STRING_UTF16 = \(StringLayout.utf16) };"))
    }
}
