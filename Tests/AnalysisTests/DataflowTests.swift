import SpaceboundTestSupport
import Testing

@testable import Analysis
@testable import ClassFile

private func analyze(_ method: MethodInfo, in cls: ClassFile, hierarchy: ClassHierarchy = ClassHierarchy()) throws -> MethodAnalysis {
    try analyzeMethod(cls, method, hierarchy: hierarchy)
}

private func staticMethod(
    name: String, desc: String, code: [UInt8],
    maxStack: Int = 2, maxLocals: Int = 4,
    handlers: [(start: Int, end: Int, handler: Int, catch: String?)] = []
) -> Asm.AsmMethod {
    Asm.AsmMethod(
        access: 0x0009, name: name, desc: desc,
        maxStack: maxStack, maxLocals: maxLocals, code: code, handlers: handlers)
}

@Suite("Type dataflow")
struct DataflowTests {
    @Test("Large branch-heavy methods visit their contiguous instructions")
    func manyBlocks() throws {
        let jumps = 3_000
        var code: [UInt8] = []
        for _ in 0..<jumps { code += [0xA7, 0x00, 0x03] }
        code.append(0xB1)
        let cls = Asm().build(
            thisClass: "LongMethod", methods: [staticMethod(name: "work", desc: "()V", code: code)])
        let method = try #require(cls.methods.first)
        let analysis = try analyze(method, in: cls)
        #expect(analysis.blocks.count == jumps + 1)
        #expect(analysis.frames.count == jumps + 1)
        #expect(analysis.frames[jumps * 3]?.stack == [])
        let instructions = try #require(method.code).instructions
        let ranges = blockInstructionRanges(blocks: analysis.blocks, instructions: instructions)
        #expect(ranges.values.reduce(0) { $0 + $1.count } == instructions.count)
        #expect(ranges[jumps * 3] == (jumps..<(jumps + 1)))
    }

    @Test("Many conditions with variables of their own need few rounds")
    func manyConditions() throws {
        // if (f) { int v = 0; }, again and again. Each join gets a frame that
        // differs from the first one, so all that follows is looked at again.
        let conditions = 60
        var code: [UInt8] = []
        for i in 1...conditions {
            // iload_0, ifeq +6, iconst_0, istore i
            code += [0x1A, 0x99, 0x00, 0x06, 0x03, 0x36, UInt8(i)]
        }
        code.append(0xB1)
        let cls = Asm().build(
            thisClass: "Conditions",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "work", desc: "(I)V", maxStack: 1, maxLocals: conditions + 1,
                code: code, handlers: [])])
        let analysis = try analyze(try #require(cls.methods.first), in: cls)
        #expect(analysis.blocks.count == 2 * conditions + 1)
    }

    @Test("An instance method without a local for its receiver is diagnosed")
    func receiverWithoutLocal() throws {
        let cls = Asm().build(
            thisClass: "NoLocals",
            methods: [Asm.AsmMethod(
                access: 0x0001, name: "work", desc: "()V", maxStack: 0, maxLocals: 0,
                code: [0xB1], handlers: [])])
        let method = try #require(cls.methods.first)
        #expect(throws: UnsupportedDiagnostic.self) { try analyze(method, in: cls) }
    }

    @Test("Handler block indexing preserves order and partial coverage")
    func handlerIndex() {
        let blocks = [
            BasicBlock(id: 0, start: 0, end: 3, successors: [3]),
            BasicBlock(id: 1, start: 3, end: 6, successors: [6]),
            BasicBlock(id: 2, start: 6, end: 9, successors: [])
        ]
        let handlers = [
            ExceptionHandler(startPC: 2, endPC: 6, handlerPC: 10, catchType: nil),
            ExceptionHandler(startPC: 0, endPC: 9, handlerPC: 20, catchType: nil),
            ExceptionHandler(startPC: 6, endPC: 9, handlerPC: 30, catchType: nil)
        ]
        let indexed = blockExceptionHandlers(blocks: blocks, handlers: handlers)
        #expect(indexed?[0]?.map(\.handlerPC) == [10, 20])
        #expect(indexed?[3]?.map(\.handlerPC) == [10, 20])
        #expect(indexed?[6]?.map(\.handlerPC) == [20, 30])
        #expect(blockExceptionHandlers(blocks: blocks, handlers: handlers, maxCoverage: 1) == nil)
    }

    @Test("Join of two int paths verifies")
    func join() throws {
        let asm = Asm()
        // static int pick(int x, int f): if (f == 0) return 0; else return x.
        let code: [UInt8] = [
            0x1B, // 0: iload_1
            0x99, 0x00, 0x07, // 1: ifeq 8
            0x1A, // 4: iload_0
            0xA7, 0x00, 0x04, // 5: goto 9
            0x03, // 8: iconst_0
            0xAC, // 9: ireturn
        ]
        let cls = asm.build(
            thisClass: "T", methods: [staticMethod(name: "pick", desc: "(II)I", code: code)])
        let method = try #require(cls.methods.first { $0.name == "pick" })
        let analysis = try analyze(method, in: cls)
        // Offset 8 sees only the empty entry stack; the join is at 9.
        #expect(analysis.frames[8]?.stack == [])
        #expect(analysis.frames[9]?.stack == [.int])
        #expect(analysis.entryFrames[9]?.stack == [.int])
    }

    @Test("long and double occupy two slots")
    func twoSlots() throws {
        let asm = Asm()
        // static long id(long x): return x.
        let code: [UInt8] = [0x1E, 0xAD] // 0: lload_0, 1: lreturn
        let cls = asm.build(
            thisClass: "T", methods: [staticMethod(name: "id", desc: "(J)J", code: code, maxLocals: 2)])
        let method = try #require(cls.methods.first { $0.name == "id" })
        let analysis = try analyze(method, in: cls)
        let pre = try #require(analysis.frames[1])
        #expect(pre.locals[0] == .value(.long))
        #expect(pre.locals[1] == .top)
        // Reading the second half is an error.
        let bad: [UInt8] = [0x1B, 0xAC] // 0: iload_1 reads the second half, 1: ireturn
        let badCls = Asm().build(
            thisClass: "U", methods: [staticMethod(name: "bad", desc: "(J)I", code: bad, maxLocals: 2)])
        let badMethod = try #require(badCls.methods.first { $0.name == "bad" })
        do {
            _ = try analyze(badMethod, in: badCls)
            Issue.record("expected second-half read to fail")
        } catch let error as UnsupportedDiagnostic {
            #expect(error.offset == 0)
            #expect(error.message.contains("second half"))
        }
    }

    @Test("Inconsistent stack depth at a join fails with offset")
    func inconsistentDepth() throws {
        let asm = Asm()
        // static void h(int f): if (f != 0) { push 0 (leaked) }; return.
        let code: [UInt8] = [
            0x1A, // 0: iload_0 (the int parameter)
            0x9A, 0x00, 0x04, // 1: ifne 5
            0x03, // 4: iconst_0 (stack [int] on this path)
            // 5 joins [int] from fallthrough with [] from ifne.
            0xB1, // 5: return
        ]
        let cls = asm.build(
            thisClass: "T", methods: [staticMethod(name: "h", desc: "(I)V", code: code)])
        let method = try #require(cls.methods.first { $0.name == "h" })
        do {
            _ = try analyze(method, in: cls)
            Issue.record("expected depth mismatch to fail")
        } catch let error as UnsupportedDiagnostic {
            #expect(error.offset == 5)
            #expect(error.message.contains("stack depth"))
            #expect(error.context.methodName == "h")
            #expect(error.context.descriptor == "(I)V")
        }
    }

    @Test("Conflicting locals degrade to top instead of failing")
    func lenientLocalMerge() throws {
        let asm = Asm()
        let s = asm.string("x")
        // static int m(int f): slot1 = f ? 0 : "x"; return 5.
        // The normal-flow join sees int vs String and degrades the slot to
        // .top (javac reuses slots this way); slot 1 is never read after,
        // so the whole method verifies.
        let code: [UInt8] = [
            0x1A, // 0: iload_0
            0x9A, 0x00, 0x08, // 1: ifne 9
            0x03, // 4: iconst_0
            0x3C, // 5: istore_1
            0xA7, 0x00, 0x06, // 6: goto 12
            0x12, UInt8(s), // 9: ldc "x"
            0x4C, // 11: astore_1
            0x08, // 12: iconst_5
            0xAC, // 13: ireturn
        ]
        let cls = asm.build(
            thisClass: "T",
            methods: [staticMethod(name: "m", desc: "(I)I", code: code)])
        let method = try #require(cls.methods.first { $0.name == "m" })
        let analysis = try analyze(method, in: cls)
        #expect(analysis.entryFrames[12]?.locals[1] == .top)
    }

    @Test("aaload on a multi-dimensional array drops one dimension")
    func multidimensionalAaload() throws {
        let asm = Asm()
        let c = asm.klass("[[I")
        // static int rows(int n, int m): a = new int[n][m]; return a[0].length.
        let code: [UInt8] = [
            0x1A, // 0: iload_0
            0x1B, // 1: iload_1
            0xC5, UInt8(c >> 8), UInt8(c & 0xFF), 0x02, // 2: multianewarray [[I 2
            0x59, // 6: dup
            0x03, // 7: iconst_0
            0x32, // 8: aaload (int[][] -> int[])
            0xBE, // 9: arraylength
            0xAC, // 10: ireturn
        ]
        let cls = asm.build(
            thisClass: "T",
            methods: [staticMethod(name: "rows", desc: "(II)I", code: code, maxStack: 3)])
        let method = try #require(cls.methods.first { $0.name == "rows" })
        let analysis = try analyze(method, in: cls)
        #expect(analysis.frames[9]?.stack == [.array(.int, dimensions: 2), .array(.int, dimensions: 1)])
    }

    @Test("Type-confused receiver and argument are rejected")
    func typeConfusedCalls() throws {
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }

        // static void main(String[]): Integer.valueOf(5).length()
        let receiverAsm = Asm()
        let valueOf = receiverAsm.methodref(
            owner: "java/lang/Integer", name: "valueOf", desc: "(I)Ljava/lang/Integer;")
        let length = receiverAsm.methodref(
            owner: "java/lang/String", name: "length", desc: "()I")
        var receiverCode: [UInt8] = [0x08, 0xB8] + u16(valueOf)
        receiverCode += [0xB6] + u16(length) + [0x57, 0xB1]
        let receiverClass = receiverAsm.build(
            thisClass: "ReceiverConfusion",
            methods: [staticMethod(name: "main", desc: "([Ljava/lang/String;)V", code: receiverCode)])
        do {
            _ = try analyze(try #require(receiverClass.methods.first), in: receiverClass)
            Issue.record("expected receiver type confusion to fail")
        } catch let error as UnsupportedDiagnostic {
            #expect(error.message.contains("receiver"))
            #expect(error.message.contains("not assignable"))
        }

        // static void main(String[]): System.out.println(Integer.valueOf(5))
        let argumentAsm = Asm()
        let out = argumentAsm.fieldref(
            owner: "java/lang/System", name: "out", desc: "Ljava/io/PrintStream;")
        let valueOf2 = argumentAsm.methodref(
            owner: "java/lang/Integer", name: "valueOf", desc: "(I)Ljava/lang/Integer;")
        let println = argumentAsm.methodref(
            owner: "java/io/PrintStream", name: "println", desc: "(Ljava/lang/String;)V")
        var argumentCode: [UInt8] = [0xB2] + u16(out) + [0x08, 0xB8] + u16(valueOf2)
        argumentCode += [0xB6] + u16(println) + [0xB1]
        let argumentClass = argumentAsm.build(
            thisClass: "ArgumentConfusion",
            methods: [staticMethod(name: "main", desc: "([Ljava/lang/String;)V", code: argumentCode)])
        do {
            _ = try analyze(try #require(argumentClass.methods.first), in: argumentClass)
            Issue.record("expected argument type confusion to fail")
        } catch let error as UnsupportedDiagnostic {
            #expect(error.message.contains("argument"))
            #expect(error.message.contains("not assignable"))
        }
    }

    @Test("Incompatible stack merge (int vs reference) fails")
    func incompatibleMerge() throws {
        let asm = Asm()
        let s = asm.string("x")
        // static Object k(int f): f ? "x" : 0  -- int vs String.
        let code: [UInt8] = [
            0x1A, // 0: iload_0
            0x9A, 0x00, 0x06, // 1: ifne 7
            0x03, // 4: iconst_0
            0xA7, 0x00, 0x04, // 5: goto 9
            0x12, UInt8(s), // 7: ldc "x"
            0xB0, // 9: areturn
        ]
        let cls = asm.build(
            thisClass: "T",
            methods: [staticMethod(name: "k", desc: "(I)Ljava/lang/Object;", code: code)])
        let method = try #require(cls.methods.first { $0.name == "k" })
        #expect(throws: UnsupportedDiagnostic.self) {
            try analyze(method, in: cls)
        }
    }

    @Test("Least upper bound of siblings is their common superclass")
    func leastUpperBound() throws {
        let asmBase = Asm()
        let base = asmBase.build(thisClass: "Base", methods: [])
        let asm1 = Asm()
        let e1 = asm1.build(thisClass: "E1", superClass: "Base", methods: [])
        let asm2 = Asm()
        let e2 = asm2.build(thisClass: "E2", superClass: "Base", methods: [])
        let hierarchy = ClassHierarchy(classes: [
            "Base": base, "E1": e1, "E2": e2,
        ])
        let joined = try hierarchy.join(
            .object("E1"), .object("E2"),
            context: MethodContext(className: "T", methodName: "m", descriptor: "()V"), offset: 0)
        #expect(joined == .object("Base"))
    }

    @Test("Unknown hierarchy assumes assignability; loaded stays strict")
    func unknownHierarchy() throws {
        let hierarchy = ClassHierarchy()
        // With no hierarchy knowledge both sides are "assignable" to each
        // other, so the join deterministically falls back to Object: picking
        // either side would flip-flop with predecessor order and the fixpoint
        // would never converge. Codegen treats all references uniformly, so
        // this cannot miscompile (it only avoids false positives like
        // List-into-Collection on unloaded JDK types).
        let joined = try hierarchy.join(
            .object("com/foo/A"), .object("com/foo/B"),
            context: MethodContext(className: "T", methodName: "m", descriptor: "()V"), offset: 0)
        #expect(joined == .object("java/lang/Object"))
        let swapped = try hierarchy.join(
            .object("com/foo/B"), .object("com/foo/A"),
            context: MethodContext(className: "T", methodName: "m", descriptor: "()V"), offset: 0)
        #expect(swapped == joined)
        #expect(hierarchy.isAssignable(from: .object("com/foo/A"), to: .object("java/lang/Object")))
        #expect(hierarchy.isAssignable(from: .object("com/foo/A"), to: .object("com/foo/B")))
        // Loaded, unrelated classes stay strict.
        let loaded = hierarchyFixture()
        #expect(!loaded.isAssignable(
            from: .object("Base"), to: .object("Derived")))
        #expect(loaded.isAssignable(
            from: .object("Derived"), to: .object("Base")))
    }

    @Test("Exception handler enters with the catch type on the stack")
    func handlerFrame() throws {
        let asm = Asm()
        // static void t(): try { iconst_0; pop; goto end }
        // catch (E e) { /* e in slot 1 */ iconst_0; pop } end: return.
        let code: [UInt8] = [
            0x03, // 0: iconst_0
            0x57, // 1: pop
            0xA7, 0x00, 0x06, // 2: goto 8
            0x4C, // 5: astore_1 (handler stores the exception)
            0x03, // 6: iconst_0
            0x57, // 7: pop
            0xB1, // 8: return
        ]
        let cls = asm.build(
            thisClass: "T",
            methods: [staticMethod(
                name: "t", desc: "()V", code: code, maxLocals: 2,
                handlers: [(start: 0, end: 5, handler: 5, catch: "java/lang/Exception")])])
        let method = try #require(cls.methods.first { $0.name == "t" })
        let analysis = try analyze(method, in: cls)
        #expect(analysis.entryFrames[5]?.stack == [.object("java/lang/Exception")])
    }

    @Test("Handler merges are lenient where normal joins are strict")
    func handlerLeniency() throws {
        let asm = Asm()
        // Slot 0 holds an int in straight-line code, but the handler for
        // the try region binds an exception there (slot reuse across the
        // try boundary, as javac emits). Normal joins would reject this;
        // handler merges degrade to .top instead, and the handler's own
        // store makes the slot usable again.
        let code: [UInt8] = [
            0x03, // 0: iconst_0
            0x3B, // 1: istore_0 (slot 0 = int)
            0xA7, 0x00, 0x05, // 2: goto 7
            0x4B, // 5: astore_0 (handler binds the exception here)
            0xB1, // 6: return
            0xB1, // 7: return
        ]
        let cls = asm.build(
            thisClass: "T",
            methods: [staticMethod(
                name: "t", desc: "()V", code: code, maxLocals: 1,
                handlers: [(start: 0, end: 4, handler: 5, catch: "java/lang/Exception")])])
        let method = try #require(cls.methods.first { $0.name == "t" })
        let analysis = try analyze(method, in: cls)
        #expect(analysis.entryFrames[5]?.stack == [.object("java/lang/Exception")])
    }

    @Test("jsr/ret are reported with offset")
    func noSubroutines() throws {
        let asm = Asm()
        let code: [UInt8] = [0xA8, 0x00, 0x03, 0xB1, 0xA9, 0x00] // jsr 3; return; ret 0
        let cls = asm.build(
            thisClass: "T", methods: [staticMethod(name: "s", desc: "()V", code: code)])
        let method = try #require(cls.methods.first { $0.name == "s" })
        do {
            _ = try analyze(method, in: cls)
            Issue.record("expected jsr to fail")
        } catch let error as UnsupportedDiagnostic {
            #expect(error.offset == 0)
            #expect(error.message.contains("jsr"))
        }
    }

    @Test("Basic blocks split at branches with right successors")
    func blocks() throws {
        let asm = Asm()
        let code: [UInt8] = [
            0x1A, // 0: iload_0
            0x99, 0x00, 0x07, // 1: ifeq 8
            0x1A, // 4: iload_0
            0xA7, 0x00, 0x03, // 5: goto 8
            0x03, // 8: iconst_0
            0xAC, // 9: ireturn
        ]
        let insns = try disassemble(code, source: "test")
        let context = MethodContext(className: "T", methodName: "m", descriptor: "(I)I")
        let blocks = try buildBasicBlocks(insns, context: context, source: "test")
        #expect(blocks.map(\.start) == [0, 4, 8])
        #expect(blocks[0].successors.sorted() == [4, 8])
        #expect(blocks[1].successors == [8])
        #expect(blocks[2].successors == [])
    }
}

@Suite("Copies of stack values")
struct StackCopyTests {
    private func copy(_ opcode: Opcode, _ stack: [JvmType]) -> [Int]? {
        StackCopy(opcode, stack: stack).map { [$0.copied, $0.skipped] }
    }

    @Test("Every form of JVMS 6.5, with a long as one value")
    func forms() {
        #expect(copy(.dup, [.int]) == [1, 0])
        #expect(copy(.dupX1, [.int, .float]) == [1, 1])
        #expect(copy(.dupX2, [.int, .int, .int]) == [1, 2])
        #expect(copy(.dupX2, [.long, .int]) == [1, 1])
        #expect(copy(.dup2, [.int, .int]) == [2, 0])
        #expect(copy(.dup2, [.double]) == [1, 0])
        #expect(copy(.dup2X1, [.int, .int, .int]) == [2, 1])
        #expect(copy(.dup2X1, [.int, .long]) == [1, 1])
        #expect(copy(.dup2X2, [.int, .int, .int, .int]) == [2, 2])
        #expect(copy(.dup2X2, [.int, .int, .long]) == [1, 2])
        #expect(copy(.dup2X2, [.long, .int, .int]) == [2, 1])
        #expect(copy(.dup2X2, [.long, .double]) == [1, 1])
    }

    @Test("A long is never split")
    func split() {
        #expect(copy(.dup, [.long]) == nil)
        #expect(copy(.dupX1, [.long, .int]) == nil)
        #expect(copy(.dup2, [.long, .int]) == nil)
        #expect(copy(.dupX2, [.long, .int, .int]) == nil)
        #expect(copy(.dup2X2, [.int, .long]) == nil)
        #expect(copy(.dup2X2, [.int]) == nil)
    }

    @Test("Control must not pass the last instruction")
    func fallsOff() throws {
        let cls = Asm().build(
            thisClass: "FallsOff", methods: [staticMethod(name: "work", desc: "()V", code: [0x04, 0x57])])
        let method = try #require(cls.methods.first)
        #expect(throws: UnsupportedDiagnostic.self) { try analyze(method, in: cls) }
    }
}
