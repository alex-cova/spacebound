import ClassFile
import SpaceboundTestSupport
import Testing

@testable import Analysis

@Suite("Dead branches")
struct DeadBranchTests {
    /// The opcodes left of a static method, by offset, after `code` with the
    /// index of `System.getSecurityManager` in place of each `0xFF, 0xFF`.
    private func left(_ code: [UInt8], in name: String = "java/lang/Any", question: String = "getSecurityManager") throws -> [Int: UInt8] {
        let asm = Asm()
        let index = question == "isVirtual"
            ? asm.methodref(owner: "java/lang/Thread", name: question, desc: "()Z")
            : asm.methodref(owner: "java/lang/System", name: question, desc: "()Ljava/lang/SecurityManager;")
        var bytes = code
        for i in bytes.indices.dropLast() where bytes[i] == 0xFF && bytes[i + 1] == 0xFF {
            (bytes[i], bytes[i + 1]) = (UInt8(index >> 8), UInt8(index & 0xFF))
        }
        let file = asm.build(
            thisClass: name,
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "m", desc: "()V", maxStack: 3, maxLocals: 3, code: bytes, handlers: [])])
        let method = try #require(withoutDeadBranches(file).methods.first?.code)
        return Dictionary(uniqueKeysWithValues: method.instructions.map { ($0.offset, $0.opcode.rawValue) })
    }

    @Test("There is no security manager to ask")
    func securityManager() throws {
        // sm = getSecurityManager(); if (sm != null) nop; return
        #expect(try left([0xB8, 0xFF, 0xFF, 0x4C, 0x2B, 0xC6, 0, 4, 0x00, 0xB1])
            == [0: 0xB8, 3: 0x4C, 4: 0x00, 5: 0xA7, 9: 0xB1])
        // if (getSecurityManager() == null) nop; return
        #expect(try left([0xB8, 0xFF, 0xFF, 0xC7, 0, 4, 0x00, 0xB1]) == [0: 0x00, 3: 0x00, 6: 0x00, 7: 0xB1])
        // if ((sm = getSecurityManager()) != null) nop; return
        #expect(try left([0xB8, 0xFF, 0xFF, 0x59, 0x4C, 0xC6, 0, 4, 0x00, 0xB1])
            == [0: 0xB8, 3: 0x00, 4: 0x4C, 5: 0xA7, 9: 0xB1])
    }

    @Test("A variable that another path sets decides nothing")
    func joinedPaths() throws {
        // sm = getSecurityManager(); if (0 == 0) else sm = this class; if (sm != null) nop
        let code: [UInt8] = [
            0xB8, 0xFF, 0xFF, 0x4C, // sm = getSecurityManager()
            0x03, 0x99, 0, 5, // iconst_0; ifeq 10
            0x2A, 0x4C, // sm = variable 0
            0x2B, 0xC6, 0, 4, // if (sm == null) goto 15
            0x00, 0xB1,
        ]
        #expect(try left(code).count == 10)
        // Without the other path it is known again.
        var known = code
        (known[8], known[9]) = (0x00, 0x00)
        #expect(try left(known)[14] == nil)
        // A loop brings the later value back.
        #expect(try left([
            0xB8, 0xFF, 0xFF, 0x4C, 0x2B, 0xC7, 0, 8, // sm = getSecurityManager(); if (sm != null) goto 13
            0x2A, 0x4C, 0xA7, 0xFF, 0xFA, // sm = variable 0; goto 4
            0xB1,
        ]).count == 8)
    }

    @Test("Only the JDK's own threads are known to exist")
    func virtualThreads() throws {
        // if (thread.isVirtual()) nop; return
        let code: [UInt8] = [0x2A, 0xB6, 0xFF, 0xFF, 0x99, 0, 4, 0x00, 0xB1]
        #expect(try left(code, question: "isVirtual") == [0: 0x2A, 1: 0x57, 4: 0xA7, 8: 0xB1])
        #expect(try left(code, in: "app/Any", question: "isVirtual").count == 5)
    }

    @Test("Virtual threads have no continuations")
    func continuationSupport() throws {
        let asm = Asm()
        let question = asm.methodref(
            owner: "jdk/internal/vm/ContinuationSupport", name: "isSupported", desc: "()Z")
        let file = asm.build(
            thisClass: "java/lang/Any",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "m", desc: "()V", maxStack: 1, maxLocals: 1,
                code: [
                    0xB8, UInt8(question >> 8), UInt8(question & 0xFF),
                    0x99, 0, 4, 0x00, 0xB1,
                ], handlers: [])])
        let method = try #require(withoutDeadBranches(file).methods.first?.code)
        let opcodes = Dictionary(uniqueKeysWithValues: method.instructions.map { ($0.offset, $0.opcode.rawValue) })
        #expect(opcodes[0] == 0x00)
        #expect(opcodes[3] == 0xA7)
        #expect(opcodes[7] == 0xB1)
        #expect(opcodes[6] == nil)
    }

    @Test("The boot module layer is not initialized")
    func moduleSystem() throws {
        let asm = Asm()
        let question = asm.methodref(
            owner: "jdk/internal/misc/VM", name: "isModuleSystemInited", desc: "()Z")
        let file = asm.build(
            thisClass: "java/lang/Any",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "m", desc: "()V", maxStack: 1, maxLocals: 1,
                code: [
                    0xB8, UInt8(question >> 8), UInt8(question & 0xFF),
                    0x99, 0, 4, 0x00, 0xB1,
                ], handlers: [])])
        let method = try #require(withoutDeadBranches(file).methods.first?.code)
        let opcodes = Dictionary(uniqueKeysWithValues: method.instructions.map { ($0.offset, $0.opcode.rawValue) })
        #expect(opcodes[0] == 0x00)
        #expect(opcodes[3] == 0xA7)
        #expect(opcodes[7] == 0xB1)
        #expect(opcodes[6] == nil)
    }
}
