import Foundation
import Testing

@testable import ClassFile

@Suite("Library metadata extensions")
struct LibMetaTests {
    @Test("Pack metadata round-trips shared numbers, declarations and features")
    func packMetaRoundTrip() throws {
        let features = LibRuntimeFeatures(
            readsGenerics: true, convertsCharsets: true, findsResources: true, makesProxies: true)
        let meta = LibMeta(
            format: 1,
            archive: "pack.a",
            classes: [
                LibClassMeta(
                    name: "shared/Helper",
                    superClass: "java/lang/Object",
                    interfaces: ["shared/Api"],
                    accessFlags: 0x0021,
                    fields: [LibMember(name: "x", descriptor: "I", accessFlags: 0x0001)],
                    methods: [LibMember(name: "value", descriptor: "()I", accessFlags: 0x0009)],
                    uncompiledMethods: [
                        LibMember(name: "unused", descriptor: "()V", accessFlags: 0x0001)
                    ])
            ],
            vtableSlots: [LibSlot(name: "value", descriptor: "()I")],
            target: "arm64-apple-darwin",
            runtimeABI: 20,
            openjdk: OpenJDKIdentity(
                implementor: "OpenJDK", implementorVersion: "21", javaRuntimeVersion: "21",
                javaVersion: "21", osArch: "aarch64", osName: "Darwin", source: "test",
                javaHome: "/jdk", jmod: "java.base.jmod",
                classes: [
                    OpenJDKClassProvenance(
                        name: "java/sql/Connection", entry: "classes/java/sql/Connection.class",
                        sha256: "abc", size: 10, module: "java.sql")
                ]),
            roots: ["shared/Helper.value()I"],
            archiveSha256: "def",
            vtableNumbers: [
                LibVtableNumber(name: "value", descriptor: "()I", index: 5)
            ],
            features: features)
        let data = try JSONEncoder().encode(meta)
        let decoded = try JSONDecoder().decode(LibMeta.self, from: data)
        #expect(decoded.format == 1)
        #expect(decoded.classes[0].methods.map(\.name) == ["value"])
        #expect(decoded.classes[0].uncompiledMethods?.map(\.name) == ["unused"])
        #expect(decoded.vtableNumbers?.first?.index == 5)
        #expect(decoded.features == features)
        #expect(decoded.openjdk?.classes.first?.module == "java.sql")
        // The synthetic hierarchy includes the uncompiled declaration so a
        // caller can resolve it, while it remains absent from `methods`.
        let file = syntheticClassFile(from: decoded.classes[0])
        #expect(file.methods.map(\.name).contains("unused"))
        #expect(file.methods.first { $0.name == "unused" }?.code == nil)
    }

    @Test("Older metadata without the new fields still decodes")
    func backwardCompatible() throws {
        let json = """
        {"format":1,"archive":"old.a","classes":[],"vtableSlots":[]}
        """
        let meta = try JSONDecoder().decode(LibMeta.self, from: Data(json.utf8))
        #expect(meta.vtableNumbers == nil)
        #expect(meta.features == nil)
        #expect(meta.format == 1)
    }
}
