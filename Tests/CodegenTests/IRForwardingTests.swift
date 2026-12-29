import Testing

@testable import Codegen

private func forwarded(_ lines: [String]) -> [String] {
    String(decoding: forwardingSlots(Array(lines.joined(separator: "\n").utf8)), as: UTF8.self)
        .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
}

@Suite struct IRForwardingTests {
    @Test func aStoredValueIsUsedWithoutItsConversions() {
        let out = forwarded([
            "define i32 @f(i32 %p0) {", "entry:", "  %s0 = alloca i64",
            "  %e1 = sext i32 %p0 to i64", "  store i64 %e1, ptr %s0",
            "  %v2 = load i64, ptr %s0", "  %t3 = trunc i64 %v2 to i32",
            "  ret i32 %t3", "}",
        ])
        #expect(out == ["define i32 @f(i32 %p0) {", "entry:", "  %s0 = alloca i64", "  ret i32 %p0", "}"])
    }

    @Test func aStoreThatALaterBlockReadsStays() {
        let lines = [
            "entry:", "  %s0 = alloca i64", "  store i64 7, ptr %s0", "  br label %L1",
            "L1:", "  %v1 = load i64, ptr %s0", "  ret i64 %v1", "}",
        ]
        #expect(forwarded(lines) == lines)
    }

    @Test func aSlotThatHeldAValueIsStillCleared() {
        let lines = [
            "entry:", "  %s0 = alloca i64", "  store i64 7, ptr %s0", "  br label %L1",
            "L1:", "  %v1 = load i64, ptr %s0", "  store i64 0, ptr %s0", "  ret i64 %v1", "}",
        ]
        #expect(forwarded(lines) == lines)
    }

    @Test func aLocalKeepsItsStore() {
        let out = forwarded([
            "entry:", "  %l0 = alloca i64", "  store i64 7, ptr %l0",
            "  %v1 = load i64, ptr %l0", "  ret i64 %v1", "}",
        ])
        #expect(out == ["entry:", "  %l0 = alloca i64", "  store i64 7, ptr %l0", "  ret i64 7", "}"])
    }

    @Test func aSlotWhoseAddressIsPassedOnIsLeftAlone() {
        let lines = [
            "entry:", "  %s0 = alloca i64", "  store i64 7, ptr %s0", "  call void @g(ptr %s0)",
            "  %v1 = load i64, ptr %s0", "  ret i64 %v1", "}",
        ]
        #expect(forwarded(lines) == lines)
    }

    @Test func aTypedStoreForgetsWhatTheSlotHeld() {
        let lines = [
            "entry:", "  %s0 = alloca i64", "  store i64 7, ptr %s0", "  store ptr null, ptr %s0",
            "  %v1 = load i64, ptr %s0", "  ret i64 %v1", "}",
        ]
        #expect(forwarded(lines) == lines)
    }
}
