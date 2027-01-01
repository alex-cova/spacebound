import Testing

@testable import Analysis

private func method(_ name: String) -> MethodRef {
    MethodRef(className: "a/B", name: name, descriptor: "()V")
}

/// A result with something in every field that is kept.
private func full() -> ReachabilityResult {
    var result = ReachabilityResult()
    result.reflection = [
        ReflectionRequirement(.type("a/B"), .construction): [
            ReflectionOrigin("reflection metadata"),
            ReflectionOrigin(
                "inferred", member: method("m"), parameter: 0, property: "p", source: "s", offset: 0),
        ],
        ReflectionRequirement(.method(method("m")), .invocation): [],
        ReflectionRequirement(.field(owner: "a/B", name: "f", descriptor: "I"), .fieldAccess): [],
    ]
    result.methods = [method("m"), method("n")]
    result.foundIn = [method("n"): method("m")]
    result.classes = ["a/B"]
    result.initializedClasses = ["a/C"]
    result.classesWithObjects = ["a/D"]
    result.externalClasses = ["a/E"]
    result.dynamicSites = [DynamicSite(className: "a/B", methodName: "m", descriptor: "()V", offset: 7)]
    result.deadInvokes = [
        DeadInvoke(caller: method("m"), owner: "a/F", name: "g", descriptor: "()V", conversion: "d")
    ]
    result.findsResources = true
    result.namedClasses = ["a/G"]
    result.namedMembers = ["a/B": ["x", "y"]]
    result.setterClasses = ["a/H"]
    result.copiedThrowables = ["a/I"]
    result.namedPlatformInterfaces = ["a/J"]
    result.serviceProviders = ["a/K"]
    result.classesOfJDK = ["a/L"]
    result.convertsCharsets = true
    result.findsOtherCharsets = true
    result.classesOfExpressions = ["a/M"]
    result.makesProxies = true
    result.proxiedPlatformInterfaces = ["a/N"]
    result.readsGenerics = true
    result.platformTargets = [method("t")]
    result.reflectedExternalMethods = ["a/O": ["z"]]
    return result
}

@Test func aResultIsTheSameAfterItsBytes() throws {
    let result = full()
    let decoded = try #require(decodeReachabilityResult(encodeReachabilityResult(result)))
    #expect(decoded == result)
}

/// A field that `full` does not set would come back as it was whether or not
/// the bytes have it.
@Test func everyFieldOfAResultIsInItsBytes() {
    let empty = Mirror(reflecting: ReachabilityResult()).children
    let set = Mirror(reflecting: full()).children
    for (before, after) in zip(empty, set) where before.label != "unresolvedReflection" {
        #expect("\(before.value)" != "\(after.value)", "\(before.label ?? "?") is not set")
    }
}

@Test func damagedBytesGiveNoResult() {
    let bytes = encodeReachabilityResult(full())
    #expect(decodeReachabilityResult([]) == nil)
    #expect(decodeReachabilityResult(Array(bytes.dropLast())) == nil)
    #expect(decodeReachabilityResult(bytes + [0]) == nil)
}

@Test func aSnapshotIsTheSameAfterItsBytes() throws {
    let contents = ReachabilitySnapshotContents(
        identities: ["a/B": "digest archive"], classes: ["a/B": .init([1, 2, 3])],
        calls: [
            .init(key: "k", loaded: ["a/C"], searched: ["m()V"], read: ["f()V"], usesThreadPool: true, result: [4, 5])
        ])
    let bytes = contents.encoded()
    #expect(ReachabilitySnapshotContents(bytes: bytes) == contents)
    #expect(ReachabilitySnapshotContents(bytes: Array(bytes.dropLast())) == nil)
    #expect(ReachabilitySnapshotContents(bytes: bytes + [0]) == nil)
    // The version leads. Another one is not read.
    var other = bytes
    other[0] &+= 1
    #expect(ReachabilitySnapshotContents(bytes: other) == nil)
}

/// One more call is no change unless the proofs about strings read calls of it.
@Test func aCallMattersIfTheProofsAboutStringsReadIt() {
    let other = method("other")
    let invoke = MethodRef(className: "java/lang/reflect/Method", name: "invoke", descriptor: "()V")
    #expect(!callCanMatter(other, read: []))
    #expect(!callCanMatter(invoke, read: []))
    #expect(callCanMatter(other, read: ["other()V"]))
    // With a string to follow, reflection can call any method.
    #expect(callCanMatter(invoke, read: ["m()V"]))
    #expect(callCanMatter(compileWithFlags, read: []))
}
