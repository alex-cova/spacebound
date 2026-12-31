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

    // Enough slots for more than one word of the live sets, and a read that is
    // only reached round a loop.
    @Test func aStoreReadRoundALoopStaysAmongManySlots() {
        var lines = ["entry:"]
        for slot in 0 ..< 70 { lines.append("  %s\(slot) = alloca i64") }
        lines += [
            "  store i64 7, ptr %s3", "  store i64 8, ptr %s69", "  br label %Head",
            "Head:", "  br i1 %c, label %Body, label %End",
            "Body:", "  call void @g(i64 1)", "  br label %Latch",
            "Latch:", "  br i1 %d, label %Head, label %Read",
            "Read:", "  %v1 = load i64, ptr %s69", "  call void @g(i64 %v1)", "  br label %Head",
            "End:", "  ret void", "}",
        ]
        let out = forwarded(lines)
        #expect(out.contains("  store i64 8, ptr %s69"))
        #expect(!out.contains("  store i64 7, ptr %s3"))
    }
}
