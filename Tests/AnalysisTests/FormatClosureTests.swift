import SpaceboundTestSupport
import Foundation
import Testing

@testable import Analysis
@testable import ClassFile

@Suite("Format closure")
struct FormatClosureTests {
    @Test("Preconditions format strings are string conversions")
    func parsesPreconditionsStrings() {
        let index = "Index %s out of bounds for length %s"
        let range = "Range [%s, %s) out of bounds for length %s"
        let relative = "Range [%s, %<s + %s) out of bounds for length %s"
        let failed = "Range check failed: %s %s"
        for text in [index, range, relative, failed] {
            let needs = parseFormatNeeds(text)
            #expect(needs?.string == true)
            #expect(needs?.upper == false)
            #expect(needs?.dateTime == false)
            #expect(needs?.float == false)
            #expect(needs?.integer == false)
            #expect(needs?.text == false)
        }
        let upper = parseFormatNeeds("%S")
        #expect(upper?.string == true)
        #expect(upper?.upper == true)
        #expect(parseFormatNeeds("%tH")?.dateTime == true)
        #expect(parseFormatNeeds("%tH")?.string == false)
        #expect(parseFormatNeeds("%TY")?.dateTime == true)
        #expect(parseFormatNeeds("%TY")?.upper == false)
        #expect(parseFormatNeeds("%d")?.integer == true)
        #expect(parseFormatNeeds("%X")?.integer == true)
        #expect(parseFormatNeeds("%X")?.upper == false)
        #expect(parseFormatNeeds("%f")?.float == true)
        #expect(parseFormatNeeds("%B")?.boolean == true)
        #expect(parseFormatNeeds("%B")?.upper == true)
        #expect(parseFormatNeeds("%n")?.text == true)
        #expect(parseFormatNeeds("%%")?.text == true)
        #expect(parseFormatNeeds("Range check failed")?.string == false)
        #expect(parseFormatNeeds("%q") == nil)
        #expect(parseFormatNeeds("%") == nil)
        #expect(parseFormatNeeds("%t") == nil)
        #expect(parseFormatNeeds("%1$s")?.string == true)
    }

    @Test("A parameter passed through String.format stays the caller's constant")
    func interproceduralConstant() throws {
        let formatDesc = "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;"
        let formatterDesc = "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/util/Formatter;"
        let literal = "Index %s out of bounds for length %s"

        let stringAsm = Asm()
        let formatterRef = stringAsm.methodref(
            owner: "java/util/Formatter", name: "format", desc: formatterDesc)
        // aconst_null, aload_0, aconst_null, invokevirtual, return
        var stringCode: [UInt8] = [0x01, 0x2A, 0x01]
        stringCode += [0xB6, UInt8(formatterRef >> 8), UInt8(formatterRef & 0xFF), 0xB1]
        let stringClass = stringAsm.build(
            thisClass: "java/lang/String",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "format", desc: formatDesc,
                maxStack: 3, maxLocals: 2, code: stringCode, handlers: [])])

        let callerAsm = Asm()
        let stringRef = callerAsm.methodref(owner: "java/lang/String", name: "format", desc: formatDesc)
        let literalIndex = callerAsm.string(literal)
        var callerCode: [UInt8] = []
        if literalIndex < 256 {
            callerCode += [0x12, UInt8(literalIndex)]
        } else {
            callerCode += [0x13, UInt8(literalIndex >> 8), UInt8(literalIndex & 0xFF)]
        }
        callerCode += [0x01, 0xB8, UInt8(stringRef >> 8), UInt8(stringRef & 0xFF), 0xB1]
        let caller = callerAsm.build(
            thisClass: "Caller",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "m", desc: "()V",
                maxStack: 2, maxLocals: 1, code: callerCode, handlers: [])])

        let format = MethodRef(className: "java/lang/String", name: "format", descriptor: formatDesc)
        let entry = MethodRef(className: "Caller", name: "m", descriptor: "()V")
        let strings = constantFormatStrings(
            methods: [format, entry],
            classes: ["java/lang/String": stringClass, "Caller": caller])
        #expect(strings == [literal])
    }

    @Test("A format parameter with no constant caller is not specialized")
    func unknownFormatParameter() throws {
        let formatDesc = "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;"
        let asm = Asm()
        let stringRef = asm.methodref(owner: "java/lang/String", name: "format", desc: formatDesc)
        // aload_0, aconst_null, invokestatic String.format, return
        let code: [UInt8] = [0x2A, 0x01, 0xB8, UInt8(stringRef >> 8), UInt8(stringRef & 0xFF), 0xB1]
        let helper = asm.build(
            thisClass: "Helper",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "m", desc: "(Ljava/lang/String;)V",
                maxStack: 2, maxLocals: 2, code: code, handlers: [])])
        let ref = MethodRef(className: "Helper", name: "m", descriptor: "(Ljava/lang/String;)V")
        let strings = constantFormatStrings(methods: [ref], classes: ["Helper": helper])
        #expect(strings == nil)
    }

    /// `Helper.log(String)` formats its argument. `Caller.m()` passes a constant
    /// to `callee`, a method with the same name.
    private func helperAndCaller(callee: String, _ literal: String) -> [String: ClassFile] {
        let formatDesc = "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;"
        let helperAsm = Asm()
        let format = helperAsm.methodref(owner: "java/lang/String", name: "format", desc: formatDesc)
        let helper = helperAsm.build(
            thisClass: "Helper",
            methods: [Asm.AsmMethod(
                access: 0x0001, name: "log", desc: "(Ljava/lang/String;)V", maxStack: 2, maxLocals: 2,
                code: [0x2B, 0x01, 0xB8, UInt8(format >> 8), UInt8(format & 0xFF), 0x57, 0xB1], handlers: [])])
        let callerAsm = Asm()
        let log = callerAsm.methodref(owner: callee, name: "log", desc: "(Ljava/lang/String;)V")
        let constant = callerAsm.string(literal)
        let caller = callerAsm.build(
            thisClass: "Caller",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "m", desc: "()V", maxStack: 2, maxLocals: 1,
                code: [0x01, 0x12, UInt8(constant), 0xB6, UInt8(log >> 8), UInt8(log & 0xFF), 0xB1], handlers: [])])
        return ["Helper": helper, "Caller": caller]
    }

    @Test("A constant counts where it can reach an override, and says nothing about an entry")
    func passedFormats() {
        let log = MethodRef(className: "Helper", name: "log", descriptor: "(Ljava/lang/String;)V")
        let methods: Set = [log, MethodRef(className: "Caller", name: "m", descriptor: "()V")]
        for callee in ["Helper", "SuperclassOfHelper"] {
            let classes = helperAndCaller(callee: callee, "%d")
            #expect(constantFormatStrings(methods: methods, classes: classes) == ["%d"])
            #expect(constantFormatStrings(methods: methods, classes: classes, entries: [log]) == nil)
        }
    }

    @Test("%s keeps printString and drops printDateTime")
    func suppressesDateTimeForString() throws {
        let classes = try specifierAndCaller("%s")
        let caller = MethodRef(className: "Caller", name: "m", descriptor: "()V")
        let result = formatSuppression(methods: [caller], classes: classes)
        guard case .suppress(let dead) = result else {
            Issue.record("expected suppression, got \(result)")
            return
        }
        #expect(dead.contains { $0.name == "printDateTime" && $0.conversion == "date-time" })
        #expect(!dead.contains { $0.name == "printString" })
    }

    @Test("%t keeps printDateTime and drops printString")
    func suppressesStringForDateTime() throws {
        let classes = try specifierAndCaller("%tH")
        let caller = MethodRef(className: "Caller", name: "m", descriptor: "()V")
        let result = formatSuppression(methods: [caller], classes: classes)
        guard case .suppress(let dead) = result else {
            Issue.record("expected suppression, got \(result)")
            return
        }
        #expect(dead.contains { $0.name == "printString" && $0.conversion == "string" })
        #expect(!dead.contains { $0.name == "printDateTime" })
    }

    @Test("Unknown conversion syntax disables suppression")
    func unknownSyntax() throws {
        let classes = try specifierAndCaller("%q")
        let caller = MethodRef(className: "Caller", name: "m", descriptor: "()V")
        let result = formatSuppression(methods: [caller], classes: classes)
        #expect(result == .unknown)
    }

    @Test("A dead invoke is not enqueued and does not mark the owner external")
    func deadInvokeSkipsCallee() throws {
        let asm = Asm()
        let foo = asm.methodref(owner: "Helper", name: "foo", desc: "()V")
        let main = asm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 1, maxLocals: 1,
                code: [0xB8, UInt8(foo >> 8), UInt8(foo & 0xFF), 0xB1],
                handlers: [])])
        let entry = MethodRef(className: "Main", name: "main", descriptor: "()V")
        let dead = DeadInvoke(
            caller: entry, owner: "Helper", name: "foo", descriptor: "()V", conversion: "date-time")
        let open = computeReachability(
            entries: [entry], classes: ["Main": main], includeObjectToString: false)
        #expect(open.externalClasses.contains("Helper"))
        let closed = computeReachability(
            entries: [entry], classes: ["Main": main], includeObjectToString: false,
            deadInvokes: [dead])
        #expect(!closed.methods.contains(
            MethodRef(className: "Helper", name: "foo", descriptor: "()V")))
        #expect(!closed.externalClasses.contains("Helper"))
    }

    @Test("outOfBoundsMessage constants survive the real bytecode")
    func preconditionsJmod() throws {
        let home = try #require(javaHomeForTests())
        let platform = try openPlatform(javaHome: home, source: .auto)
        var classes: [String: ClassFile] = [:]
        for name in ["jdk/internal/util/Preconditions", "java/util/Formatter$FormatSpecifier"] {
            let data = try #require(try platform.readClass(name, in: "java.base"))
            classes[name] = try ClassFile.parse(data, source: name)
        }
        guard let pre = classes["jdk/internal/util/Preconditions"],
            let message = pre.methods.first(where: { $0.name == "outOfBoundsMessage" })
        else {
            Issue.record("Preconditions.outOfBoundsMessage missing")
            return
        }
        let ref = MethodRef(
            className: pre.thisClass, name: message.name, descriptor: message.descriptor)
        let strings = constantFormatStrings(methods: [ref], classes: classes)
        let four = [
            "Index %s out of bounds for length %s",
            "Range [%s, %s) out of bounds for length %s",
            "Range [%s, %<s + %s) out of bounds for length %s",
            "Range check failed: %s %s",
        ]
        for text in four {
            #expect(strings?.contains(text) == true)
        }
        let result = formatSuppression(methods: [ref], classes: classes)
        guard case .suppress(let dead) = result else {
            Issue.record("expected suppression, got \(result)")
            return
        }
        #expect(dead.contains { $0.name == "printDateTime" })
        #expect(dead.contains { $0.name == "printFloat" })
        #expect(dead.contains { $0.name == "toUpperCaseWithLocale" })
        #expect(!dead.contains { $0.name == "printString" })
    }
}

private func specifierAndCaller(_ format: String) throws -> [String: ClassFile] {
    let printDesc = "(Ljava/util/Formatter;Ljava/lang/Object;Ljava/util/Locale;)V"
    let owner = "java/util/Formatter$FormatSpecifier"
    let spec = Asm()
    let dateTime = spec.methodref(owner: owner, name: "printDateTime", desc: printDesc)
    let printString = spec.methodref(owner: owner, name: "printString", desc: printDesc)
    func invoke(_ index: Int) -> [UInt8] {
        [0x2A, 0x2B, 0x2C, 0x2D, 0xB6, UInt8(index >> 8), UInt8(index & 0xFF)]
    }
    var body = invoke(dateTime)
    body += invoke(printString)
    body.append(0xB1)
    let specifier = spec.build(
        thisClass: owner,
        methods: [Asm.AsmMethod(
            access: 0x0002, name: "print", desc: printDesc,
            maxStack: 4, maxLocals: 4, code: body, handlers: [])])

    let formatDesc = "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;"
    let callerAsm = Asm()
    let stringRef = callerAsm.methodref(owner: "java/lang/String", name: "format", desc: formatDesc)
    let literal = callerAsm.string(format)
    var code: [UInt8] = []
    if literal < 256 {
        code += [0x12, UInt8(literal)]
    } else {
        code += [0x13, UInt8(literal >> 8), UInt8(literal & 0xFF)]
    }
    code += [0x01, 0xB8, UInt8(stringRef >> 8), UInt8(stringRef & 0xFF), 0xB1]
    let caller = callerAsm.build(
        thisClass: "Caller",
        methods: [Asm.AsmMethod(
            access: 0x0009, name: "m", desc: "()V",
            maxStack: 2, maxLocals: 1, code: code, handlers: [])])
    return [owner: specifier, "Caller": caller]
}

private func javaHomeForTests() -> String? {
    let fm = FileManager.default
    func hasClasses(_ home: String) -> Bool {
        ["lib/modules", "jmods/java.base.jmod"].contains {
            fm.fileExists(atPath: (home as NSString).appendingPathComponent($0))
        }
    }
    if let env = ProcessInfo.processInfo.environment["JAVA_HOME"], hasClasses(env) {
        return env
    }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    proc.arguments = ["java", "-XshowSettings:properties", "-version"]
    let err = Pipe()
    proc.standardError = err
    proc.standardOutput = Pipe()
    do {
        try proc.run()
    } catch {
        return nil
    }
    proc.waitUntilExit()
    let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    for line in text.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("java.home"), let eq = trimmed.firstIndex(of: "=") else { continue }
        let home = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if hasClasses(home) { return home }
    }
    return nil
}
