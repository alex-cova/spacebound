import ClassFile
import SpaceboundTestSupport
import Testing

@testable import Analysis

struct ReflectionRequirementTests {
    @Test func metadataAndInvocationAreIndependent() {
        let asm = Asm()
        let file = asm.build(thisClass: "Target", methods: [
            .init(access: 0x0008, name: "<clinit>", desc: "()V", maxStack: 0, maxLocals: 0, code: [0xb1], handlers: []),
            .init(access: 0x0009, name: "call", desc: "()V", maxStack: 0, maxLocals: 0, code: [0xb1], handlers: []),
            .init(access: 0x0009, name: "call", desc: "(I)V", maxStack: 0, maxLocals: 1, code: [0xb1], handlers: []),
        ])
        let ref = MethodRef(className: "Target", name: "call", descriptor: "()V")
        let query = ReflectionRequirement(.method(ref), .introspection)
        let invoke = ReflectionRequirement(.method(ref), .invocation)
        let origins: Set<ReflectionOrigin> = [.init("mapping", member: ref), .init("hint", source: "test.json")]
        let metadata = computeReachability(entries: [], classes: ["Target": file], requirements: [query: origins])
        #expect(metadata.reflection[query] == origins)
        #expect(metadata.namedClasses.contains("Target"))
        #expect(metadata.methods.isEmpty)
        #expect(metadata.initializedClasses.isEmpty)
        #expect(metadata.classesWithObjects.isEmpty)
        let executable = computeReachability(
            entries: [], classes: ["Target": file], requirements: [query: origins, invoke: origins])
        #expect(executable.methods.contains(ref))
        #expect(executable.initializedClasses.contains("Target"))
        #expect(executable.classesWithObjects.isEmpty)
        #expect(!executable.methods.contains(MethodRef(className: "Target", name: "call", descriptor: "(I)V")))
    }

    @Test func genericArgumentsAndMethodVariables() throws {
        let signature = try #require(GenericSignature("<T:Ljava/lang/Object;>([TT;)Ljava/util/Map<TT;+Ljava/util/List<TU;>;>;"))
        let string = SignatureType.named("java/lang/String", arguments: [], owner: nil)
        let resolved = signature.substituting(["T": string, "U": string])
        #expect(resolved.types == [.array(.variable("T"))])
        #expect(resolved.result == .named("java/util/Map", arguments: [
            .variable("T"), .extends(.named("java/util/List", arguments: [string], owner: nil)),
        ], owner: nil))
        let nested = try #require(GenericSignature("Lpkg/Outer<TT;>.Inner<*>;"))
        #expect(nested.types.first == .named("pkg/Outer$Inner", arguments: [.wildcard],
            owner: .named("pkg/Outer", arguments: [.variable("T")], owner: nil)))
        #expect(GenericSignature("Ljava/util/List<TT;") == nil)
    }

    @Test func bytecodeInferenceSeparatesLookupAndInvocation() {
        let asm = Asm()
        let forName = asm.methodref(
            owner: "java/lang/Class", name: "forName",
            desc: "(Ljava/lang/String;ZLjava/lang/ClassLoader;)Ljava/lang/Class;")
        let targetString = asm.string("Target")
        let getDeclaredMethod = asm.methodref(
            owner: "java/lang/Class", name: "getDeclaredMethod",
            desc: "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;")
        let callString = asm.string("call")
        let classArray = asm.klass("java/lang/Class")
        let objectArray = asm.klass("java/lang/Object")
        let invoke = asm.methodref(
            owner: "java/lang/reflect/Method", name: "invoke",
            desc: "(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;")
        func hi(_ value: Int) -> UInt8 { UInt8((value >> 8) & 0xFF) }
        func lo(_ value: Int) -> UInt8 { UInt8(value & 0xFF) }
        let code: [UInt8] = [
            0x12, UInt8(targetString), 0x03, 0x01,
            0xb8, hi(forName), lo(forName),
            0x4b, // astore_0
            0x2a, // aload_0
            0x12, UInt8(callString), 0x03, 0xbd, hi(classArray), lo(classArray),
            0xb6, hi(getDeclaredMethod), lo(getDeclaredMethod),
            0x4c, // astore_1
            0x2b, 0x01, 0x03, 0xbd, hi(objectArray), lo(objectArray),
            0xb6, hi(invoke), lo(invoke),
            0x57, 0xb1,
        ]
        let main = asm.build(thisClass: "Main", methods: [
            .init(access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                  maxStack: 4, maxLocals: 2, code: code, handlers: []),
        ])
        let target = asm.build(thisClass: "Target", methods: [
            .init(access: 0x0009, name: "call", desc: "()V", maxStack: 0, maxLocals: 0, code: [0xb1], handlers: []),
            .init(access: 0x0009, name: "unused", desc: "()V", maxStack: 0, maxLocals: 0, code: [0xb1], handlers: []),
        ])
        let mainEntry = MethodRef(className: "Main", name: "main", descriptor: "([Ljava/lang/String;)V")
        let result = computeReachability(
            entries: [mainEntry], classes: ["Main": main, "Target": target], inferReflection: true)
        let call = MethodRef(className: "Target", name: "call", descriptor: "()V")
        let unused = MethodRef(className: "Target", name: "unused", descriptor: "()V")
        #expect(result.unresolvedReflection.isEmpty)
        #expect(result.methods.contains(call))
        #expect(!result.methods.contains(unused))
        // Invoking a static method reflectively initializes its class.
        #expect(result.initializedClasses.contains("Target"))
        #expect(result.reflection[ReflectionRequirement(.method(call), .invocation)] != nil)
        #expect(result.reflection[ReflectionRequirement(.method(call), .introspection)] != nil)
        #expect(result.reflection[ReflectionRequirement(.method(unused), .invocation)] == nil)
    }

    @Test func jacksonMappingOfAClassLiteralIsReportedUnresolved() {
        let asm = Asm()
        let read = asm.methodref(
            owner: "com/fasterxml/jackson/databind/ObjectMapper", name: "readValue",
            desc: "(Ljava/lang/String;Ljava/lang/Class;)Ljava/lang/Object;")
        let json = asm.string("{}")
        let dto = asm.klass("Dto")
        func hi(_ value: Int) -> UInt8 { UInt8((value >> 8) & 0xFF) }
        func lo(_ value: Int) -> UInt8 { UInt8(value & 0xFF) }
        let code: [UInt8] = [0x01, 0x12, UInt8(json), 0x12, UInt8(dto), 0xb6, hi(read), lo(read), 0x57, 0xb1]
        let main = asm.build(thisClass: "Main", methods: [
            .init(access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                  maxStack: 3, maxLocals: 1, code: code, handlers: []),
        ])
        let target = asm.build(thisClass: "Dto", methods: [])
        let entry = MethodRef(className: "Main", name: "main", descriptor: "([Ljava/lang/String;)V")
        let result = computeReachability(
            entries: [entry], classes: ["Main": main, "Dto": target], inferReflection: true)
        #expect(result.unresolvedReflection.contains { $0.operation == "Jackson.readValue" })
    }

    @Test func dynamicClassNameIsReportedUnresolved() {
        let asm = Asm()
        let forName = asm.methodref(
            owner: "java/lang/Class", name: "forName", desc: "(Ljava/lang/String;)Ljava/lang/Class;")
        func hi(_ value: Int) -> UInt8 { UInt8((value >> 8) & 0xFF) }
        func lo(_ value: Int) -> UInt8 { UInt8(value & 0xFF) }
        let code: [UInt8] = [
            0x2a, 0x03, 0x32, // aload_0, iconst_0, aaload
            0xb8, hi(forName), lo(forName),
            0x57, 0xb1,
        ]
        let main = asm.build(thisClass: "Main", methods: [
            .init(access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                  maxStack: 2, maxLocals: 1, code: code, handlers: []),
        ])
        let entry = MethodRef(className: "Main", name: "main", descriptor: "([Ljava/lang/String;)V")
        let result = computeReachability(
            entries: [entry], classes: ["Main": main], inferReflection: true)
        #expect(result.unresolvedReflection.contains {
            $0.operation == "Class.forName" && $0.kind == .computedClassName
        })
        let sites = computedClassNameReflectionSites(
            methods: [entry], classes: ["Main": main], applicationClasses: ["Main"])
        #expect(sites.count == 1)
        #expect(sites.first?.kind == .computedClassName)
        #expect(computedClassNameReflectionSites(
            methods: [entry], classes: ["Main": main], applicationClasses: []).isEmpty)
    }

    @Test func onlyComputedClassNamesProduceWarnings() {
        let asm = Asm()
        let forName = asm.methodref(
            owner: "java/lang/Class", name: "forName", desc: "(Ljava/lang/String;)Ljava/lang/Class;")
        let target = asm.string("Target")
        func hi(_ value: Int) -> UInt8 { UInt8((value >> 8) & 0xFF) }
        func lo(_ value: Int) -> UInt8 { UInt8(value & 0xFF) }
        let code: [UInt8] = [
            0x12, UInt8(target),
            0xb8, hi(forName), lo(forName),
            0x57, 0xb1,
        ]
        let main = asm.build(thisClass: "Main", methods: [
            .init(access: 0x0009, name: "main", desc: "([Ljava/lang/String;)V",
                  maxStack: 1, maxLocals: 1, code: code, handlers: []),
        ])
        let entry = MethodRef(className: "Main", name: "main", descriptor: "([Ljava/lang/String;)V")
        #expect(computedClassNameReflectionSites(
            methods: [entry], classes: ["Main": main], applicationClasses: ["Main"]).isEmpty)
    }
}
