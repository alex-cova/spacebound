import ClassFile
import SpaceboundTestSupport
import Testing

@testable import Analysis

@Suite("Reachability")
struct ReachabilityTests {
    @Test("Calls to unloaded classes are recorded external")
    func externalCall() throws {
        let asm = Asm()
        let fooRef = asm.methodref(owner: "Ext", name: "foo", desc: "()V")
        let main = asm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 1, maxLocals: 1,
                code: [
                    0xB8, UInt8(fooRef >> 8), UInt8(fooRef & 0xFF),
                    0xB1,
                ],
                handlers: [])])
        let result = computeReachability(
            entry: MethodRef(className: "Main", name: "main", descriptor: "()V"),
            classes: ["Main": main])
        #expect(result.externalClasses.contains("Ext"))
        #expect(!result.methods.contains(MethodRef(className: "Ext", name: "foo", descriptor: "()V")))
    }

    @Test("Static calls and instantiation pull in targets and clinits")
    func staticAndInit() throws {
        let driverAsm = Asm()
        let workRef = driverAsm.methodref(owner: "Helper", name: "work", desc: "()V")
        let driver = driverAsm.build(
            thisClass: "Driver",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 1, maxLocals: 1,
                code: [0xB8, UInt8(workRef >> 8), UInt8(workRef & 0xFF), 0xB1],
                handlers: [])])
        let helperAsm = Asm()
        let targetClass = helperAsm.klass("Target")
        let helper = helperAsm.build(
            thisClass: "Helper",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "work", desc: "()V",
                maxStack: 2, maxLocals: 1,
                code: [
                    0xBB, UInt8(targetClass >> 8), UInt8(targetClass & 0xFF),
                    0x57,
                    0xB1,
                ],
                handlers: [])])
        let targetAsm = Asm()
        let target = targetAsm.build(
            thisClass: "Target",
            methods: [Asm.AsmMethod(
                access: 0x0008, name: "<clinit>", desc: "()V",
                maxStack: 0, maxLocals: 0, code: [0xB1], handlers: [])])
        let result = computeReachability(
            entry: MethodRef(className: "Driver", name: "main", descriptor: "()V"),
            classes: ["Driver": driver, "Helper": helper, "Target": target])
        #expect(result.methods.contains(MethodRef(className: "Helper", name: "work", descriptor: "()V")))
        #expect(result.initializedClasses.contains("Target"))
        #expect(result.methods.contains(MethodRef(className: "Target", name: "<clinit>", descriptor: "()V")))
    }

    @Test("Virtual calls discover overrides in instantiated subclasses")
    func overrideEdge() throws {
        let mainAsm = Asm()
        let fooRef = mainAsm.methodref(owner: "Base", name: "foo", desc: "()V")
        let derivedClass = mainAsm.klass("Derived")
        let main = mainAsm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 2, maxLocals: 1,
                code: [
                    0xBB, UInt8(derivedClass >> 8), UInt8(derivedClass & 0xFF),
                    0xB6, UInt8(fooRef >> 8), UInt8(fooRef & 0xFF),
                    0xB1,
                ],
                handlers: [])])
        let baseAsm = Asm()
        let base = baseAsm.build(
            thisClass: "Base",
            methods: [Asm.AsmMethod(
                access: 0x0001, name: "foo", desc: "()V",
                maxStack: 0, maxLocals: 1, code: [0xB1], handlers: [])])
        let derivedAsm = Asm()
        let derived = derivedAsm.build(
            thisClass: "Derived", superClass: "Base",
            methods: [Asm.AsmMethod(
                access: 0x0001, name: "foo", desc: "()V",
                maxStack: 0, maxLocals: 1, code: [0xB1], handlers: [])])
        let result = computeReachability(
            entry: MethodRef(className: "Main", name: "main", descriptor: "()V"),
            classes: ["Main": main, "Base": base, "Derived": derived])
        #expect(result.methods.contains(MethodRef(className: "Derived", name: "foo", descriptor: "()V")))
        // No object is a plain `Base`.
        #expect(!result.methods.contains(MethodRef(className: "Base", name: "foo", descriptor: "()V")))
    }

    /// `main` calls `Base.foo` on a parameter, before and after `rest`.
    private func overrides(rest: (Asm) -> [UInt8], isLibrary: Bool = false) throws -> Set<String> {
        func foo(_ name: String, extends superClass: String) -> ClassFile {
            let asm = Asm()
            let method = { (access: UInt16, name: String) in
                Asm.AsmMethod(access: access, name: name, desc: "()V", maxStack: 0, maxLocals: 1, code: [0xB1], handlers: [])
            }
            return asm.build(
                thisClass: name, superClass: superClass,
                methods: [method(0x0001, "foo"), method(0x0009, "helper"), method(0x0001, "<init>")])
        }
        let asm = Asm()
        let call = asm.methodref(owner: "Base", name: "foo", desc: "()V")
        let invoke: [UInt8] = [0x01, 0xB6, UInt8(call >> 8), UInt8(call & 0xFF)]
        let main = asm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V", maxStack: 2, maxLocals: 1,
                code: invoke + rest(asm) + [0xB1], handlers: [])])
        let result = computeReachability(
            entries: [MethodRef(className: "Main", name: "main", descriptor: "()V")],
            classes: [
                "Main": main, "Base": foo("Base", extends: "java/lang/Object"),
                "Middle": foo("Middle", extends: "Base"), "Leaf": foo("Leaf", extends: "Middle"),
            ], externalOwnerSites: !isLibrary)
        return Set(result.methods.filter { $0.name == "foo" }.map(\.className))
    }

    @Test("A virtual call reaches only classes that have objects")
    func classesWithObjects() throws {
        func use(_ opcode: UInt8, _ name: String) -> (Asm) -> [UInt8] {
            { asm in let index = asm.klass(name); return [0x01, opcode, UInt8(index >> 8), UInt8(index & 0xFF), 0x57] }
        }
        // `checkcast` and an array name the class, and make no object of it.
        #expect(try overrides(rest: use(0xC0, "Leaf")) == [])
        #expect(try overrides(rest: use(0xBD, "Leaf")) == [])
        // A static method runs without one too.
        #expect(try overrides(rest: { asm in
            let index = asm.methodref(owner: "Leaf", name: "helper", desc: "()V")
            return [0xB8, UInt8(index >> 8), UInt8(index & 0xFF)]
        }) == [])
        // An object made after the call may have been there before it.
        #expect(try overrides(rest: use(0xBB, "Leaf")) == ["Leaf"])
        #expect(try overrides(rest: use(0xBB, "Middle")) == ["Middle"])
        // Those who use a library make objects that it does not.
        #expect(try overrides(rest: use(0xC0, "Leaf"), isLibrary: true) == ["Base", "Middle", "Leaf"])
    }

    @Test("Object-rooted sites reach overrides under unloaded supers")
    func objectSiteThroughUnloadedMiddle() throws {
        // A record-like class: `java/lang/Record` is not loaded, so the
        // ancestor walk stops at it and the child walk from Object cannot
        // cross it. The synthetic `Object.toString` site must still pull
        // the override in, or string concatenation traps at runtime.
        let mainAsm = Asm()
        let recClass = mainAsm.klass("Rec")
        let initRef = mainAsm.methodref(owner: "Rec", name: "<init>", desc: "()V")
        let main = mainAsm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 2, maxLocals: 1,
                code: [
                    0xBB, UInt8(recClass >> 8), UInt8(recClass & 0xFF),
                    0x59,
                    0xB7, UInt8(initRef >> 8), UInt8(initRef & 0xFF),
                    0x57,
                    0xB1,
                ],
                handlers: [])])
        let recAsm = Asm()
        let rec = recAsm.build(
            thisClass: "Rec", superClass: "java/lang/Record",
            methods: [
                Asm.AsmMethod(
                    access: 0x0001, name: "<init>", desc: "()V",
                    maxStack: 0, maxLocals: 1, code: [0xB1], handlers: []),
                Asm.AsmMethod(
                    access: 0x0001, name: "toString", desc: "()Ljava/lang/String;",
                    maxStack: 0, maxLocals: 1, code: [0x01, 0xB0], handlers: []),
            ])
        let result = computeReachability(
            entry: MethodRef(className: "Main", name: "main", descriptor: "()V"),
            classes: ["Main": main, "Rec": rec])
        #expect(result.methods.contains(MethodRef(
            className: "Rec", name: "toString", descriptor: "()Ljava/lang/String;")))
    }

    @Test("invokedynamic is recorded, not followed")
    func dynamicSite() throws {
        let asm = Asm()
        let site = asm.indy(name: "makeConcat", desc: "(I)Ljava/lang/String;")
        let main = asm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 2, maxLocals: 1,
                code: [
                    0x10, 0x2A, // bipush 42
                    0xBA, UInt8(site >> 8), UInt8(site & 0xFF), 0x00, 0x00,
                    0x57, // pop
                    0xB1,
                ],
                handlers: [])])
        let result = computeReachability(
            entry: MethodRef(className: "Main", name: "main", descriptor: "()V"),
            classes: ["Main": main])
        #expect(result.dynamicSites == [DynamicSite(
            className: "Main", methodName: "main", descriptor: "()V", offset: 2)])
        #expect(result.methods.count == 1)
    }

    @Test("Interface calls resolve through the receiver hierarchy")
    func interfaceCall() throws {
        let mainAsm = Asm()
        let getRef = mainAsm.interfaceMethodref(owner: "I", name: "get", desc: "()V")
        let implClass = mainAsm.klass("Impl")
        let main = mainAsm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 1, maxLocals: 1,
                code: [
                    0xBB, UInt8(implClass >> 8), UInt8(implClass & 0xFF),
                    0xB9, UInt8(getRef >> 8), UInt8(getRef & 0xFF), 0x01, 0x00,
                    0xB1,
                ],
                handlers: [])])
        let iAsm = Asm()
        let i = iAsm.build(
            thisClass: "I", superClass: nil, access: 0x0601, methods: [])
        let implAsm = Asm()
        let impl = implAsm.build(
            thisClass: "Impl", interfaces: ["I"],
            methods: [Asm.AsmMethod(
                access: 0x0001, name: "get", desc: "()V",
                maxStack: 0, maxLocals: 1, code: [0xB1], handlers: [])])
        let result = computeReachability(
            entry: MethodRef(className: "Main", name: "main", descriptor: "()V"),
            classes: ["Main": main, "I": i, "Impl": impl])
        #expect(result.methods.contains(MethodRef(className: "Impl", name: "get", descriptor: "()V")))
    }

    @Test("A reached interface keeps its superinterfaces")
    func superinterfaceStaysLoaded() throws {
        let mainAsm = Asm()
        let clearRef = mainAsm.interfaceMethodref(owner: "Mid", name: "clear", desc: "()V")
        let main = mainAsm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 1, maxLocals: 1,
                code: [
                    0xB9, UInt8(clearRef >> 8), UInt8(clearRef & 0xFF), 0x01, 0x00,
                    0xB1,
                ],
                handlers: [])])
        let base = Asm().build(thisClass: "Base", superClass: nil, access: 0x0601, methods: [
            Asm.AsmMethod(
                access: 0x0401, name: "clear", desc: "()V",
                maxStack: 0, maxLocals: 1, code: [], handlers: []),
        ])
        let mid = Asm().build(
            thisClass: "Mid", superClass: nil, interfaces: ["Base"], access: 0x0601, methods: [])
        let result = computeReachability(
            entry: MethodRef(className: "Main", name: "main", descriptor: "()V"),
            classes: ["Main": main, "Mid": mid, "Base": base])
        #expect(result.classes.contains("Mid"))
        #expect(result.classes.contains("Base"))
    }

    /// `main` that instantiates `created`, then calls `owner.name(desc)`.
    private func mainCalling(
        interface owner: String, _ name: String, _ desc: String, creating created: String
    ) -> ClassFile {
        let asm = Asm()
        let cls = asm.klass(created)
        let ref = asm.interfaceMethodref(owner: owner, name: name, desc: desc)
        return asm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V",
                maxStack: 2, maxLocals: 1,
                code: [
                    0xBB, UInt8(cls >> 8), UInt8(cls & 0xFF),
                    0xB9, UInt8(ref >> 8), UInt8(ref & 0xFF), 0x01, 0x00,
                    0xB1,
                ],
                handlers: [])])
    }

    private func method(_ name: String, _ desc: String, access: UInt16 = 0x0001) -> Asm.AsmMethod {
        Asm.AsmMethod(
            access: access, name: name, desc: desc,
            maxStack: 1, maxLocals: 3, code: access & 0x0400 == 0 ? [0xB1] : [], handlers: [])
    }

    private func reach(_ classes: [String: ClassFile]) -> ReachabilityResult {
        computeReachability(
            entry: MethodRef(className: "Main", name: "main", descriptor: "()V"), classes: classes)
    }

    @Test("An interface call reaches a body inherited from a superclass outside the interface")
    func inheritedInterfaceBody() {
        // HashMap$KeyIterator implements Iterator but inherits hasNext from
        // HashMap$HashIterator, which does not.
        let iface = Asm().build(
            thisClass: "Iter", access: 0x0601, methods: [method("more", "()V", access: 0x0401)])
        let base = Asm().build(thisClass: "Base", methods: [method("more", "()V")])
        let leaf = Asm().build(
            thisClass: "Leaf", superClass: "Base", interfaces: ["Iter"], methods: [])
        let result = reach([
            "Main": mainCalling(interface: "Iter", "more", "()V", creating: "Leaf"),
            "Iter": iface, "Base": base, "Leaf": leaf,
        ])
        #expect(result.methods.contains(
            MethodRef(className: "Base", name: "more", descriptor: "()V")))
    }

    @Test("Only application text names classes outside Class.forName")
    func textNamedClasses() {
        func program(by textClass: String, named: Set<String>) -> ReachabilityResult {
            let asm = Asm()
            let text = asm.string("pkg.Target")
            let main = asm.build(
                thisClass: textClass,
                methods: [Asm.AsmMethod(
                    access: 0x0009, name: "main", desc: "()V", maxStack: 1, maxLocals: 1,
                    code: [0x12, UInt8(text), 0x57, 0xB1], handlers: [])])
            let target = Asm().build(
                thisClass: "pkg/Target",
                methods: [Asm.AsmMethod(
                    access: 0x0001, name: "<init>", desc: "()V", maxStack: 1, maxLocals: 1,
                    code: [0xB1], handlers: [])])
            var classes = [textClass: main, "pkg/Target": target]
            let result = computeReachability(
                entries: [MethodRef(className: textClass, name: "main", descriptor: "()V")],
                classes: &classes, keepsNamedConstructors: true, namedTextClasses: named)
            return result
        }
        #expect(program(by: "Main", named: ["Main"]).namedClasses.contains("pkg/Target"))
        #expect(!program(by: "Library", named: ["Main"]).namedClasses.contains("pkg/Target"))
    }

    @Test("Thymeleaf expression objects keep their public methods")
    func thymeleafExpressionObjects() {
        let temporalsClass = "org/thymeleaf/expression/Temporals"
        let asm = Asm()
        let temporals = asm.klass(temporalsClass)
        let main = asm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V", maxStack: 1, maxLocals: 1,
                code: [0x12, UInt8(temporals), 0x57, 0xB1], handlers: [])])
        let temporalsClassFile = Asm().build(
            thisClass: temporalsClass,
            methods: [
                Asm.AsmMethod(
                    access: 0x0001, name: "format", desc: "(Ljava/time/temporal/Temporal;Ljava/lang/String;)Ljava/lang/String;",
                    maxStack: 1, maxLocals: 4, code: [0x01, 0xB0], handlers: []),
                method("helper", "()V"),
            ])
        let result = reach(["Main": main, temporalsClass: temporalsClassFile])
        #expect(result.methods.contains(MethodRef(
            className: temporalsClass, name: "format",
            descriptor: "(Ljava/time/temporal/Temporal;Ljava/lang/String;)Ljava/lang/String;")))
        #expect(result.methods.contains(MethodRef(
            className: temporalsClass, name: "helper", descriptor: "()V")))
        #expect(result.namedClasses.contains(temporalsClass))
    }

    @Test("Jackson keeps public accessors of actuator and health response types")
    func jacksonAccessors() {
        let linkClass = "org/springframework/boot/actuate/endpoint/web/Link"
        let statusClass = "org/springframework/boot/health/contributor/Status"
        let asm = Asm()
        let link = asm.klass(linkClass)
        let status = asm.klass(statusClass)
        let main = asm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V", maxStack: 1, maxLocals: 1,
                code: [0x12, UInt8(link), 0x57, 0x12, UInt8(status), 0x57, 0xB1], handlers: [])])
        let linkClassFile = Asm().build(
            thisClass: linkClass,
            methods: [
                Asm.AsmMethod(
                    access: 0x0001, name: "getHref", desc: "()Ljava/lang/String;",
                    maxStack: 1, maxLocals: 1, code: [0x01, 0xB0], handlers: []),
                method("hidden", "()V", access: 0x0002),
            ])
        let statusClassFile = Asm().build(
            thisClass: statusClass,
            methods: [Asm.AsmMethod(
                access: 0x0001, name: "getDescription", desc: "()Ljava/lang/String;",
                maxStack: 1, maxLocals: 1, code: [0x01, 0xB0], handlers: [])])
        let result = reach([
            "Main": main, linkClass: linkClassFile, statusClass: statusClassFile,
        ])
        #expect(result.methods.contains(MethodRef(
            className: linkClass, name: "getHref", descriptor: "()Ljava/lang/String;")))
        #expect(result.methods.contains(MethodRef(
            className: statusClass, name: "getDescription", descriptor: "()Ljava/lang/String;")))
        #expect(!result.methods.contains(MethodRef(
            className: linkClass, name: "hidden", descriptor: "()V")))
    }

    @Test("Spring Data repository implementations keep called interface methods")
    func springDataRepositoryMethods() {
        let implClass = "org/springframework/data/jpa/repository/support/SimpleJpaRepository"
        let repoClass = "org/springframework/data/repository/Repository"
        let appRepo = "shop/VetRepository"
        let asm = Asm()
        let call = asm.interfaceMethodref(owner: appRepo, name: "findAll", desc: "()Ljava/util/List;")
        let impl = asm.klass(implClass)
        let main = asm.build(
            thisClass: "Main",
            methods: [Asm.AsmMethod(
                access: 0x0009, name: "main", desc: "()V", maxStack: 2, maxLocals: 1,
                code: [
                    0x01,
                    0xB9, UInt8(call >> 8), UInt8(call & 0xFF), 0x01, 0x00,
                    0x57,
                    0x12, UInt8(impl), 0x57,
                    0xB1,
                ], handlers: [])])
        let repository = Asm().build(
            thisClass: repoClass, superClass: nil, access: 0x0601, methods: [])
        let vetRepository = Asm().build(
            thisClass: appRepo, superClass: nil, interfaces: [repoClass], access: 0x0601,
            methods: [Asm.AsmMethod(
                access: 0x0401, name: "findAll", desc: "()Ljava/util/List;",
                maxStack: 0, maxLocals: 1, code: [], handlers: [])])
        let implClassFile = Asm().build(
            thisClass: implClass, interfaces: [appRepo],
            methods: [
                Asm.AsmMethod(
                    access: 0x0001, name: "findAll", desc: "()Ljava/util/List;",
                    maxStack: 1, maxLocals: 1, code: [0x01, 0xB0], handlers: []),
                method("deleteAll", "()V"),
            ])
        var classes = [
            "Main": main, repoClass: repository, appRepo: vetRepository, implClass: implClassFile,
        ]
        let result = computeReachability(
            entries: [MethodRef(className: "Main", name: "main", descriptor: "()V")],
            classes: &classes, keepsNamedConstructors: true)
        #expect(result.methods.contains(MethodRef(
            className: implClass, name: "findAll", descriptor: "()Ljava/util/List;")))
        #expect(!result.methods.contains(MethodRef(
            className: implClass, name: "deleteAll", descriptor: "()V")))
    }
}
