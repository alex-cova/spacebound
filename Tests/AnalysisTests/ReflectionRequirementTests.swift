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
}
