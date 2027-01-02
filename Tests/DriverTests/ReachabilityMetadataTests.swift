import Analysis
import Foundation
import Testing

@testable import Driver

@Suite struct ReachabilityMetadataTests {
    private func parse(_ file: MetadataFile, _ json: String) throws -> ParsedMetadata {
        parseMetadata(try JSONSerialization.jsonObject(with: Data(json.utf8)), as: file)
    }

    @Test func readsTypesWithTheirMembersAndConditions() throws {
        let parsed = try parse(.reflectConfig, """
            [{"name": "a.B", "condition": {"typeReachable": "a.C"}, "allDeclaredFields": true,
              "methods": [{"name": "<init>", "parameterTypes": ["int[]", "java.lang.String"]}],
              "queriedMethods": [{"name": "close", "parameterTypes": []}], "fields": [{"name": "size"}]}]
            """)
        var expected = ReachabilityHint(type: "a/B", condition: "a/C")
        expected.allFields = true
        expected.methods = [.init(name: "<init>", parameters: "([ILjava/lang/String;)")]
        expected.queryMethods = true
        expected.fields = ["size"]
        #expect(parsed.hints == [expected])
        #expect(parsed.ignored.isEmpty)
    }

    @Test func summarizesWhatIsAskedForAndWhatIsNotDone() throws {
        let parsed = try parse(.reachabilityMetadata, """
            {"reflection": [
               {"type": "a.B", "methods": [{"name": "run", "parameterTypes": []}], "fields": [{"name": "size"}]},
               {"type": "a.B", "allDeclaredFields": true}, {"type": {"proxy": ["b.First"]}}],
             "resources": [{"glob": "messages/*.properties"}],
             "jni": [{"type": "a.C"}]}
            """)
        let summary = MetadataSummary(hints: parsed.hints, unsupported: parsed.ignored)
        #expect(summary.requirements == [
            "reflection_types": 1, "reflection_methods": 1, "reflection_fields": 1,
            "resource_patterns": 1, "proxies": 1,
        ])
        #expect(summary.unsupported == ["JNI entries": 1])
        #expect(summary.line.contains("not supported: 1 JNI entries"))
        #expect(MetadataSummary(hints: [], unsupported: [:]).line.contains("nothing unsupported"))
    }

    @Test func readsTheModernFile() throws {
        let parsed = try parse(.reachabilityMetadata, """
            {"reflection": [
               {"type": {"proxy": ["b.Second", "a.First"]}, "condition": {"typeReached": "a.C"}},
               {"type": "a.Made", "unsafeAllocated": true, "allDeclaredClasses": true},
               {"type": "a.Sent", "serializable": true},
               {"type": "a.Element[][]"}, {"type": "[[La.Other;"}, {"type": "int[]"}],
             "resources": [{"glob": "messages/*.properties"}, {"bundle": "a.Texts"}]}
            """)
        var proxy = ReachabilityHint(type: "", condition: "a/C")
        proxy.proxyInterfaces = ["b/Second", "a/First"]
        var made = ReachabilityHint(type: "a/Made")
        made.allocates = true
        made.relatedClasses = true
        var sent = ReachabilityHint(type: "a/Sent")
        sent.allocates = true
        var texts = ReachabilityHint(type: "a/Texts")
        texts.publicConstructors = true
        #expect(Array(parsed.hints.prefix(5)) == [
            proxy, made, sent, ReachabilityHint(type: "a/Element"), ReachabilityHint(type: "a/Other"),
        ])
        #expect(parsed.hints.contains(texts))
        #expect(parsed.hints.contains { $0.requestsResources && $0.resourcePatterns == ["messages/*.properties"] })
        #expect(parsed.ignored.isEmpty)
    }

    @Test func readsTheOlderFiles() throws {
        let proxies = try parse(.proxyConfig, #"[{"interfaces": ["a.B"]}, ["a.C", "a.D"]]"#)
        #expect(proxies.hints.map(\.proxyInterfaces) == [["a/B"], ["a/C", "a/D"]])

        let resources = try parse(.resourceConfig, """
            {"resources": {"includes": [{"pattern": "x"}], "excludes": [{"pattern": "y"}]},
             "bundles": [{"name": "java.base:a.Texts"}]}
            """)
        #expect(resources.hints.contains { $0.resourcePatterns == ["x"] })
        #expect(resources.hints.contains { $0.type == "a/Texts" && $0.publicConstructors })
        #expect(resources.ignored.isEmpty)

        for json in [#"[{"name": "a.B"}]"#, #"{"types": [{"name": "a.B"}]}"#] {
            let serialization = try parse(.serializationConfig, json)
            #expect(serialization.hints.map(\.type) == ["a/B"])
            #expect(serialization.hints.first?.allocates == true)
        }
    }

    @Test func convertsLegacyResourceRegexAndAddsBundlePatterns() throws {
        let parsed = try parse(.resourceConfig, """
            {"resources": {"includes": [
                {"pattern": "\\\\QMETA-INF/mailcap\\\\E"},
                {"pattern": "^org/apache/tomcat/.*\\\\.properties$"},
                {"pattern": "log4j2\\\\.(component|simplelog)\\\\.properties"}
             ]},
             "bundles": [{"name": "jakarta.servlet.http.LocalStrings"}]}
            """)
        let patterns = parsed.hints.flatMap(\.resourcePatterns)
        #expect(patterns.contains("META-INF/mailcap"))
        #expect(patterns.contains("org/apache/tomcat/**.properties"))
        #expect(patterns.contains("log4j2.component.properties"))
        #expect(patterns.contains("log4j2.simplelog.properties"))
        #expect(patterns.contains("jakarta/servlet/http/LocalStrings*.properties"))
        #expect(patterns.contains("jakarta/servlet/http/LocalStrings*.class"))
    }

    @Test func reportsWhatItDoesNotDo() throws {
        let parsed = try parse(.reachabilityMetadata, """
            {"reflection": [{"type": "a.B", "jniAccessible": true, "surprise": 1}, {"type": {"lambda": {}}}],
             "jni": [{"type": "a.C"}], "foreign": {}}
            """)
        #expect(parsed.ignored == ["JNI access": 1, "key 'surprise'": 1, "lambda types": 1, "JNI entries": 1, "key 'foreign'": 1])
        #expect(parsed.hints.map(\.type) == ["a/B"])
        #expect(try parse(.jniConfig, #"[{"name": "a.B"}, {"name": "a.C"}]"#).ignored == ["JNI entries": 2])
        #expect(try parse(.jniConfig, "[]").ignored.isEmpty)
    }

    @Test func namesTheInputInSourcesAndReadsGivenDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sb-metadata-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("classes")
        let within = input.appendingPathComponent("META-INF/native-image/g/a")
        let given = root.appendingPathComponent("given")
        try FileManager.default.createDirectory(at: within, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: given, withIntermediateDirectories: true)
        try Data(#"[{"name": "a.B"}]"#.utf8).write(to: within.appendingPathComponent("reflect-config.json"))
        try Data(#"[{"name": "a.C"}]"#.utf8).write(to: given.appendingPathComponent("jni-config.json"))
        var warnings: [String] = []
        let hints = try reachabilityHints(
            [input.path], catalog: nil, configuration: [given.path], warn: { warnings.append($0) })
        #expect(hints.map(\.source) == ["classes!META-INF/native-image/g/a/reflect-config.json"])
        #expect(warnings == ["spacebound: warning: given!jni-config.json: not supported, and ignored: JNI entries (1)"])
        #expect(throws: (any Error).self) {
            try reachabilityHints([], catalog: nil, configuration: [input.appendingPathComponent("none").path])
        }
    }
}
