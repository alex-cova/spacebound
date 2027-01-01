import Foundation
import Testing

// A build takes the result of an earlier search if it can show that an edit
// changed nothing that the search reads. A new read of the code or the constant
// pool of a class can be one that no comparison covers, and then a build is
// wrong without any other test failing. This one fails for each new read, until
// its function says how it is covered.

private enum Coverage: Equatable {
    /// Only a scan reads it, so what follows is among the actions.
    case scan
    /// Only the proofs about format and pattern strings, whose input is compared.
    case collection
    /// A class as a whole: `ReachabilityEffects` compares what is read.
    case `class`
    /// Only classes of the JDK, which cannot differ between the two builds.
    case jdk
    /// Only annotations and the like, which the metadata digest has.
    case metadata
    /// Replays an action that `ScanAction.proof` calls `readsCode`.
    case readsCode
    /// Part of the key of a search.
    case key
    /// No part of a search.
    case unused
}

/// Each function of `Sources/Analysis` that reads code or a constant pool, with
/// the number of its lines that do.
private let reads: [String: (Coverage, Int)] = [
    "AnnotationReflection.swift names": (.metadata, 1),
    "Expressions.swift add": (.key, 1),
    "FormatClosure.swift optionalArms": (.jdk, 1),
    "FormatClosure.swift areNamed": (.class, 3),
    "FormatClosure.swift handledMethods": (.collection, 7),
    "FormatClosure.swift collectFormatUsesForMethod": (.collection, 4),
    "FormatClosure.swift ldcValue": (.scan, 3),
    "FormatClosure.swift fieldSlots": (.collection, 2),
    "FormatClosure.swift invokeSymbol": (.collection, 5),
    "FormatClosure.swift operands": (.scan, 3),
    "FormatClosure.swift preHashedKeys": (.jdk, 3),
    "FormatClosure.swift classesNamed": (.scan, 1),
    "FormatClosure.swift comparedMethodName": (.scan, 1),
    "FrameworkRules.swift rootHandlerMethods": (.metadata, 2),
    "FrameworkRules.swift rootConfigurationMethods": (.metadata, 3),
    "FrameworkRules.swift keepReflectionGetMethod": (.readsCode, 9),
    "FrameworkRules.swift keepSpringBeanDefinitionFactory": (.readsCode, 5),
    "FrameworkRules.swift isConfigurationProperties": (.metadata, 1),
    "LambdaSite.swift parseLambdaMetafactory": (.scan, 8),
    "LambdaSite.swift linkLambda": (.scan, 4),
    "LambdaSite.swift nextNumber": (.scan, 2),
    "LambdaSite.swift methodTypeDescriptor": (.scan, 2),
    "LambdaSite.swift methodReferenceDiagnostic": (.unused, 1),
    "PatternClosure.swift findsMethods": (.class, 3),
    "Reachability.swift callMethodKey": (.key, 1),
    "Reachability.swift keepAnnotatedMethods": (.metadata, 1),
    "Reachability.swift keepCharsets": (.jdk, 3),
    "Reachability.swift followBundles": (.scan, 2),
    "Reachability.swift noteTexts": (.class, 1),
    "Reachability.swift classForName": (.scan, 3),
    "Reachability.swift factoryProviderClass": (.scan, 2),
    "Reachability.swift isInitializedByCall": (.scan, 1),
    "Reachability.swift noteStandardStreams": (.scan, 1),
    "Reachability.swift perform": (.readsCode, 4),
    "Reachability.swift scanLive": (.scan, 8),
    "Reachability.swift methodTarget": (.scan, 3),
    "Reachability.swift fieldTarget": (.scan, 3),
    "Reachability.swift classTarget": (.scan, 2),
    "Reachability.swift recordHandle": (.readsCode, 3),
    "ReachabilityDelta.swift reachabilityEffects": (.class, 1),
    "SecurityProviders.swift providedServices": (.scan, 5),
    "SecurityProviders.swift keyStores": (.scan, 3),
    "ThreadPoolUse.swift init": (.scan, 4),
]

/// The verifier, code generation's helpers, and reflection inference, without
/// which a result is not kept.
private let outsideSearches: Set<String> = [
    "Analysis.swift", "BasicBlocks.swift", "Dataflow.swift", "DeadBranches.swift", "Diagnostics.swift", "JvmType.swift", "ReflectionInference.swift", "StackCopy.swift",
]

@Test func everyReadOfCodeInASearchSaysHowItIsCovered() throws {
    let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/Analysis")
    let read = #"\.instructions\b|\.pool\b|\.bootstrapMethods\b|\bcode\?\.code\b|\bcode\.code\b"#
    let declaration = /^\s*(?:@\w+\s+)*(?:(?:public|private|internal|fileprivate|final|static|mutating|nonisolated|override)\s+)*(?:func\s+([A-Za-z_0-9]+)|(init)\b)/
    var found: [String: Int] = [:]
    for file in try FileManager.default.contentsOfDirectory(atPath: sources.path)
    where file.hasSuffix(".swift") && !outsideSearches.contains(file) {
        var function = "(top)"
        let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let match = line.prefixMatch(of: declaration) {
                function = String(match.1 ?? match.2 ?? "init")
            }
            let code = String(line).components(separatedBy: "//")[0]
            if code.range(of: read, options: .regularExpression) != nil {
                found["\(file) \(function)", default: 0] += 1
            }
        }
    }
    for name in Set(found.keys).union(reads.keys).sorted() {
        #expect(
            found[name] == reads[name]?.1,
            """
            \(name) reads code or a constant pool on \(found[name] ?? 0) lines, and this test knows of \
            \(reads[name]?.1 ?? 0). Check how `ReachabilityEffects` covers what is read before changing the table.
            """)
    }
}
