import Analysis
import Cache
import ClassFile
import Foundation

/// Conservative persistent cache of successful verifier frames. The verifier
/// reads bytecode and the owner constant pool, and asks the hierarchy only
/// about assignability/joins. Hash all loaded type shapes, not method bodies
/// of unrelated classes. A newly loaded type, changed parent/interface, or
/// compiler change invalidates the context; an internal body edit only
/// invalidates the changed class. Code generation still uses the current
/// global reachability and dispatch information.
struct VerificationCache: Sendable {
    private let directory: URL
    private let context: String
    let compilerDigest: String

    struct Record: Codable, Sendable {
        let key: String
        var analyses: [String: MethodAnalysis]
    }

    init?(directory: String?, hierarchy: ClassHierarchy) {
        guard let directory, let executable = Bundle.main.executablePath,
            let data = try? Data(contentsOf: URL(fileURLWithPath: executable), options: .mappedIfSafe)
        else { return nil }
        var executableDigest = SHA256.Digest()
        data.withUnsafeBytes { executableDigest.update($0) }
        self.directory = URL(fileURLWithPath: directory).appendingPathComponent("verification", isDirectory: true)
        compilerDigest = executableDigest.finalize()
        context = cacheKey(parts: [
            "verification-v1", compilerDigest, String(Toolchain.runtimeABIVersion),
            Self.hierarchyKey(hierarchy)
        ])
    }

    static func hierarchyKey(_ hierarchy: ClassHierarchy) -> String {
        var parts = [String(hierarchy.classes.count)]
        for (name, cls) in hierarchy.classes.sorted(by: { $0.key < $1.key }) {
            parts += [name, String(cls.accessFlags), cls.superClass.map { "1" + $0 } ?? "0",
                      String(cls.interfaces.count)] + cls.interfaces
        }
        return cacheKey(parts: parts)
    }

    func key(for file: ClassFile) -> String? {
        guard let source = file.sourceDigest else { return nil }
        return cacheKey(parts: [context, file.thisClass, source])
    }

    static func methodKey(_ ref: MethodRef) -> String {
        cacheKey(parts: [ref.name, ref.descriptor])
    }

    private func path(_ key: String) -> URL {
        directory.appendingPathComponent(String(key.prefix(2)), isDirectory: true)
            .appendingPathComponent(String(key.dropFirst(2)) + ".plist")
    }

    func load(_ key: String) -> Record {
        let url = path(key)
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count <= 64 << 20, let record = try? PropertyListDecoder().decode(Record.self, from: data),
              record.key == key
        else { return Record(key: key, analyses: [:]) }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return record
    }

    func store(_ record: Record) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(record), data.count <= 64 << 20 else { return }
        let url = path(record.key)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            // A cache I/O failure is always a performance miss, not a
            // compiler failure. Concurrent writers can safely lose entries.
        }
    }
}
