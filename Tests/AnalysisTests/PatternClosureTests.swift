import SpaceboundTestSupport
import Testing

@testable import Analysis
@testable import ClassFile

@Suite("Constant regular expressions")
struct PatternClosureTests {
    private let caller = MethodRef(className: "Caller", name: "m", descriptor: "(Ljava/lang/String;)V")

    /// `Caller.m` passes `expression`, or its own argument, to a method.
    private func needs(
        _ expression: String?, owner: String = "java/util/regex/Pattern", name: String = "compile",
        flags: Int? = nil, alsoCalls other: (String, String)? = nil
    ) -> PatternNeeds? {
        let text = "Ljava/lang/String;"
        let isStatic = owner != "java/lang/String"
        let result = name == "compile" ? "Ljava/util/regex/Pattern;" : "[\(text)"
        let asm = Asm()
        let method = asm.methodref(owner: owner, name: name, desc: "(\(text)\(flags == nil ? "" : "I"))\(result)")
        if let other { _ = asm.methodref(owner: other.0, name: other.1, desc: "()V") }
        var code: [UInt8] = isStatic ? [] : [0x2A]
        if let expression {
            let constant = asm.string(expression)
            code += [0x13, UInt8(constant >> 8), UInt8(constant & 0xFF)]
        } else {
            code += [0x2A]
        }
        if let flags { code += [0x11, UInt8(flags >> 8), UInt8(flags & 0xFF)] }
        code += [isStatic ? 0xB8 : 0xB6, UInt8(method >> 8), UInt8(method & 0xFF), 0x57, 0xB1]
        let classFile = asm.build(
            thisClass: "Caller",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "m", desc: caller.descriptor, maxStack: 3, maxLocals: 1, code: code,
                handlers: [])])
        return patternNeeds(methods: [caller], classes: ["Caller": classFile], entries: [])
    }

    @Test("An expression needs only the tables that it names")
    func parts() {
        #expect(needs("(a|b)+\\d") == PatternNeeds())
        #expect(needs("\\p{InGreek}")?.blocks == true)
        #expect(needs("\\p{InGreek}")?.scripts == false)
        #expect(needs("\\P{IsLatin}")?.scripts == true)
        #expect(needs("\\p{blk=Greek}")?.blocks == true)
        #expect(needs("\\pL")?.properties == true)
        #expect(needs("\\pL")?.blocks == false)
        #expect(needs("\\N{DIGIT ONE}")?.names == true)
        #expect(needs("a", flags: 2)?.canonicalForms == false)
        #expect(needs("a", flags: 0x80)?.canonicalForms == true)
        #expect(needs("a", flags: 0x80)?.unicodeClasses == false)
        #expect(needs("\\w", flags: 0x100)?.unicodeClasses == true)
        #expect(needs("(?iU)\\w")?.unicodeClasses == true)
        #expect(needs("\\b{g}")?.clusters == true)
        #expect(needs("\\X")?.clusters == true)
    }

    @Test("A text that only the running program knows needs everything")
    func open() {
        #expect(needs(nil) == nil)
        #expect(needs("a", alsoCalls: ("java/lang/reflect/Method", "invoke")) == nil)
        #expect(needs("a", alsoCalls: ("java/lang/invoke/MethodHandles$Lookup", "findVirtual")) == nil)
    }

    @Test("Splitting at a character needs no expression")
    func splitting() {
        #expect(needs(",", owner: "java/lang/String", name: "split") == PatternNeeds())
        #expect(needs("\\s", owner: "java/lang/String", name: "split")?.split == true)
        #expect(isSplitUnit("\\."))
        #expect(isSplitUnit("}"))
        for expression in ["", ".", "|", "\\d", "ab", "\\", "\u{1F600}", "\u{FFFD}"] { #expect(!isSplitUnit(expression)) }
    }
}
