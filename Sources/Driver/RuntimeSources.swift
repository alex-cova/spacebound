import Cache
import Foundation
import Hashing

/// The translation units of the C runtime, as `runtime/manifest.json` lists
/// them, with a digest of everything that goes into the object of each.
///
/// The list is explicit: a `.c` file is part of the runtime only when the
/// manifest names it. What a unit includes is found in its sources. Files that
/// the assembler reads (`.incbin`) are not includes, so the manifest names them
/// as assets.
struct RuntimeSources: Sendable {
    struct Unit: Sendable, Equatable {
        /// Path below the runtime directory.
        var source: String
        /// Name of the object file, unique among the units.
        var objectName: String
        /// Names and contents of the source, what it includes and its assets.
        var digest: String
    }

    var units: [Unit]
    /// The ABI header and what it includes, which the launcher includes.
    var headerDigest: String

    static let manifestName = "manifest.json"
    static let abiHeader = "spacebound_runtime.h"

    private struct Manifest: Decodable {
        struct Unit: Decodable {
            var source: String
            var assets: [String]?
            var platforms: [String]?
        }
        var units: [Unit]
    }

    /// The units that a program for `targetTriple` links, in manifest order.
    static func load(directory: URL, targetTriple: String) throws -> RuntimeSources {
        let manifestURL = directory.appendingPathComponent(manifestName)
        let manifest: Manifest
        do {
            manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
        } catch {
            throw BuildError.io("cannot read the runtime manifest \(manifestURL.path): \(error)")
        }
        let platform = targetTriple.contains("apple") ? "apple" : "linux"
        var reader = Reader(directory: directory)
        var units: [Unit] = []
        var sources: Set<String> = []
        var objectNames: Set<String> = []
        for entry in manifest.units {
            try validate(entry.source)
            guard entry.source.hasSuffix(".c") else {
                throw BuildError.io("runtime manifest: \(entry.source) is not a .c file")
            }
            guard sources.insert(entry.source).inserted else {
                throw BuildError.io("runtime manifest: \(entry.source) is listed twice")
            }
            for name in entry.platforms ?? [] where name != "apple" && name != "linux" {
                throw BuildError.io("runtime manifest: unknown platform \(name) for \(entry.source)")
            }
            if let platforms = entry.platforms, !platforms.contains(platform) { continue }
            let stem = entry.source.dropLast(2).replacingOccurrences(of: "/", with: "_")
            let objectName = "runtime_\(stem).o"
            guard objectNames.insert(objectName).inserted else {
                throw BuildError.io("runtime manifest: \(entry.source) has the object name of another unit")
            }
            var parts = try reader.closure(of: entry.source)
            for asset in (entry.assets ?? []).sorted() {
                try validate(asset)
                parts += [asset, try reader.digest(of: asset)]
            }
            units.append(Unit(source: entry.source, objectName: objectName, digest: cacheKey(parts: parts)))
        }
        guard !units.isEmpty else {
            throw BuildError.io("runtime manifest: no unit for \(targetTriple)")
        }
        let header = cacheKey(parts: try reader.closure(of: abiHeader))
        return RuntimeSources(units: units, headerDigest: header)
    }

    private static func validate(_ path: String) throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            throw BuildError.io("runtime manifest: \(path) is not a path below the runtime directory")
        }
    }

    /// Reads each file of the runtime once.
    private struct Reader {
        let directory: URL
        private var files: [String: (digest: String, includes: [String])] = [:]

        init(directory: URL) { self.directory = directory }

        func data(of path: String) throws -> Data {
            let url = directory.appendingPathComponent(path)
            do {
                return try Data(contentsOf: url)
            } catch {
                throw BuildError.io("cannot read runtime file \(url.path): \(error)")
            }
        }

        func digest(of path: String) throws -> String {
            var hash = SHA256.Digest()
            try data(of: path).withUnsafeBytes { hash.update($0) }
            return hash.finalize()
        }

        /// Names and digests of a file and of all that it includes, sorted by
        /// name. An include in a conditional counts too.
        mutating func closure(of root: String) throws -> [String] {
            var found: Set<String> = []
            var queue = [root]
            while let path = queue.popLast() {
                guard found.insert(path).inserted else { continue }
                if files[path] == nil {
                    let data = try data(of: path)
                    var hash = SHA256.Digest()
                    data.withUnsafeBytes { hash.update($0) }
                    files[path] = (hash.finalize(), try includes(in: data, of: path))
                }
                queue += files[path]!.includes
            }
            return found.sorted().flatMap { [$0, files[$0]!.digest] }
        }

        /// The quoted includes of a file, as paths below the runtime directory.
        private func includes(in data: Data, of path: String) throws -> [String] {
            var result: [String] = []
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                var rest = line.drop(while: \.isWhitespace)
                guard rest.first == "#" else { continue }
                rest = rest.dropFirst().drop(while: \.isWhitespace)
                guard rest.hasPrefix("include") else { continue }
                rest = rest.dropFirst("include".count).drop(while: \.isWhitespace)
                if rest.first == "<" { continue }
                guard rest.first == "\"", let end = rest.dropFirst().firstIndex(of: "\"") else {
                    throw BuildError.io("runtime file \(path): cannot tell what `\(line)` includes")
                }
                result.append(try resolve(String(rest[rest.index(after: rest.startIndex)..<end]), from: path))
            }
            return result
        }

        /// As Clang looks: next to the file, then in the runtime directory.
        private func resolve(_ name: String, from path: String) throws -> String {
            let parent = path.split(separator: "/").dropLast().map(String.init)
            for base in [parent, []] {
                var parts = base
                var inside = true
                for part in name.split(separator: "/") {
                    if part == ".." {
                        if parts.isEmpty { inside = false } else { parts.removeLast() }
                    } else if part != "." {
                        parts.append(String(part))
                    }
                }
                let candidate = parts.joined(separator: "/")
                if inside, FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
                    return candidate
                }
            }
            throw BuildError.io("runtime file \(path) includes \(name), which is not in the runtime directory")
        }
    }
}
