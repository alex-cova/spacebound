import Analysis
import ClassFile
import Foundation
import SpaceboundTestSupport
import Testing

@testable import Driver

@Suite("Reachability session continuation")
struct ReachabilityContinuationTests {
    private static func classFile(
        _ name: String, methods: [Asm.AsmMethod], superClass: String = "java/lang/Object"
    ) -> ClassFile {
        let asm = Asm()
        return asm.build(thisClass: name, superClass: superClass, methods: methods)
    }

    @Test("Continuing a session matches a fresh computation for new roots, expressions and call classes")
    func continuationMatchesFresh() throws {
        let mainA = Asm()
        let oneRef = mainA.methodref(owner: "Helper", name: "one", desc: "()V")
        let twoRef = mainA.methodref(owner: "Helper", name: "two", desc: "()V")
        let main = mainA.build(
            thisClass: "Main",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                    maxStack: 1, maxLocals: 1,
                    code: [0xB8, UInt8(oneRef >> 8), UInt8(oneRef & 0xFF), 0xB1]),
                Asm.AsmMethod(
                    access: 0x0009, name: "second", desc: "()V",
                    maxStack: 1, maxLocals: 1,
                    code: [0xB8, UInt8(twoRef >> 8), UInt8(twoRef & 0xFF), 0xB1]),
            ])
        let helper = Self.classFile(
            "Helper",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "one", desc: "()V",
                    maxStack: 0, maxLocals: 0, code: [0xB1]),
                Asm.AsmMethod(
                    access: 0x0009, name: "two", desc: "()V",
                    maxStack: 0, maxLocals: 0, code: [0xB1]),
            ])
        let widget = Self.classFile(
            "java/lang/Widget",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "act", desc: "()V",
                    maxStack: 0, maxLocals: 0, code: [0xB1])
            ])
        var classes = ["Main": main, "Helper": helper, "java/lang/Widget": widget]
        let entry = MethodRef(className: "Main", name: "main", descriptor: "([Ljava/lang/String;)V")
        let continuation = ReachabilityContinuation()

        func run(entries: [MethodRef], expressions: ExpressionNames) -> (ReachabilityResult, [String: ClassFile]) {
            var copy = classes
            return (
                computeProgramReachability(
                    entries: entries, classes: &copy, expressions: expressions,
                    summaryStore: nil, continuation: continuation),
                copy
            )
        }

        func check(_ entries: [MethodRef], _ expressions: ExpressionNames, step: String) {
            let (continued, continuedClasses) = run(entries: entries, expressions: expressions)
            var freshClasses = classes
            let fresh = computeProgramReachability(
                entries: entries, classes: &freshClasses, expressions: expressions,
                summaryStore: nil, continuation: nil)
            var normalizedContinued = continued
            var normalizedFresh = fresh
            normalizedContinued.foundIn = [:]
            normalizedFresh.foundIn = [:]
            #expect(normalizedContinued == normalizedFresh, "\(step)")
            #expect(Set(continuedClasses.keys) == Set(freshClasses.keys), "\(step) classes")
            classes = continuedClasses
        }

        let expressions0 = ExpressionNames()
        check([entry], expressions0, step: "initial")
        #expect(continuation.session != nil)

        var expressions1 = expressions0
        expressions1.add(template: "#{T(java.lang.Widget).act()}")
        check(
            [entry, MethodRef(className: "Main", name: "second", descriptor: "()V")],
            expressions1, step: "new root and expressions")
        #expect(continuation.session != nil)

        let callClass = try CallClass.make(
            calling: [helper.methods[0]], reading: [], of: helper)
        let callName = CallClass.method(calling: helper.methods[0], of: "Helper")
        classes[callClass.thisClass] = callClass
        check(
            [
                entry, MethodRef(className: "Main", name: "second", descriptor: "()V"),
                MethodRef(className: callClass.thisClass, name: callName.name, descriptor: callName.descriptor),
            ], expressions1, step: "call class")
        #expect(continuation.session != nil)
    }
    @Test("Loading a class later rechecks callers that named it while missing")
    func delayedClassLoad() throws {
        let mainAsm = Asm()
        let fooRef = mainAsm.methodref(owner: "Later", name: "foo", desc: "()V")
        let main = mainAsm.build(
            thisClass: "Main",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "main", desc: "()V",
                    maxStack: 1, maxLocals: 0,
                    code: [0xB8, UInt8(fooRef >> 8), UInt8(fooRef & 0xFF), 0xB1]),
                Asm.AsmMethod(
                    access: 0x0009, name: "second", desc: "()V",
                    maxStack: 1, maxLocals: 0,
                    code: [0xB8, UInt8(fooRef >> 8), UInt8(fooRef & 0xFF), 0xB1]),
            ])
        let later = Asm().build(
            thisClass: "Later",
            methods: [
                Asm.AsmMethod(
                    access: 0x0009, name: "foo", desc: "()V",
                    maxStack: 0, maxLocals: 0, code: [0xB1])
            ])
        final class Availability: @unchecked Sendable {
            var later = false
        }
        let availability = Availability()
        let load: ClassLoadHook = { name in
            guard name == "Later", availability.later else { return nil }
            return later
        }
        let entry = MethodRef(className: "Main", name: "main", descriptor: "()V")
        let second = MethodRef(className: "Main", name: "second", descriptor: "()V")
        let continuation = ReachabilityContinuation()
        var classes = ["Main": main]
        let first = computeProgramReachability(
            entries: [entry], classes: &classes, loadClass: load, summaryStore: nil,
            continuation: continuation)
        #expect(first.externalClasses.contains("Later"))
        availability.later = true
        let continued = computeProgramReachability(
            entries: [entry, second], classes: &classes, loadClass: load, summaryStore: nil,
            continuation: continuation)
        var freshClasses = ["Main": main]
        let fresh = computeProgramReachability(
            entries: [entry, second], classes: &freshClasses,
            loadClass: { name in name == "Later" ? later : nil }, summaryStore: nil,
            continuation: nil)
        var normalizedContinued = continued
        var normalizedFresh = fresh
        normalizedContinued.foundIn = [:]
        normalizedFresh.foundIn = [:]
        #expect(normalizedContinued == normalizedFresh)
        #expect(continued.methods.contains(MethodRef(className: "Later", name: "foo", descriptor: "()V")))
    }

}
