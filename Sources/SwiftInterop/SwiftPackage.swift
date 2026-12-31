import Foundation
import BuildSupport

/// What `spacebound swift` adds to a build.
public struct SwiftLibrary: Sendable {
    /// The name of the package and of the module that Swift imports.
    public var name: String
    /// Classes and methods, as `--export` names them.
    public var exports: [String]
    /// The directory of the package.
    public var directory: String
    /// Target triples for the package slices (empty means the host slice).
    public var targets: [String]

    public init(name: String, exports: [String], directory: String, targets: [String] = []) {
        self.name = name
        self.exports = exports
        self.directory = directory
        self.targets = targets
    }
}

/// The oldest macOS that a library runs on, which is that of Spacebound's own
/// package. An app gets warnings from the linker for objects of a newer one.
private let oldestMacOS = "26.0"

/// The files of a Swift package around a compiled library.
///
/// On macOS the library is an XCFramework, which Xcode takes on its own too.
/// Swift packages on Linux have no such thing that Swift 6.0 knows, so there
/// the package names the directory of the archive to the linker.
public struct SwiftPackageLayout: Sendable {
    public var name: String
    public var directory: URL
    /// The slice this build writes.
    public var target: String
    /// Every slice the package declares.
    public var targets: [String]

    public init(_ library: SwiftLibrary, target: String) {
        name = library.name
        directory = URL(fileURLWithPath: library.directory, isDirectory: true)
        self.target = target
        var all: [String] = []
        for item in library.targets.isEmpty ? [target] : library.targets where !all.contains(item) {
            all.append(item)
        }
        if !all.contains(target) { all.append(target) }
        targets = all
    }

    public var isApple: Bool { target.contains("apple") }
    public var isIOS: Bool { target.contains("-apple-ios") }
    /// The C module.
    public var module: String { "C" + name }
    private func architecture(_ t: String) -> String {
        t.hasPrefix("aarch64") || t.hasPrefix("arm64") ? "arm64" : String(t.prefix { $0 != "-" })
    }
    private func isIOS(_ t: String) -> Bool { t.contains("-apple-ios") }
    private func isSimulator(_ t: String) -> Bool { t.contains("-simulator") }
    private func platformKey(_ t: String) -> String {
        if t.contains("apple") {
            if isIOS(t) { return isSimulator(t) ? "ios-simulator" : "ios" }
            return "macos"
        }
        return t
    }
    private var groups: [[String]] {
        var result: [[String]] = []
        for t in targets {
            let key = platformKey(t)
            if let index = result.firstIndex(where: { platformKey($0[0]) == key }) {
                result[index].append(t)
            } else {
                result.append([t])
            }
        }
        return result
    }
    private func group(for t: String) -> [String] {
        groups.first { $0.contains(t) } ?? [t]
    }
    private func identifier(for group: [String]) -> String {
        let t = group[0]
        if !t.contains("apple") { return "" }
        let archs = group.map(architecture)
        let unique = archs.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let base: String
        let suffix: String
        if isIOS(t) {
            base = "ios"
            suffix = isSimulator(t) ? "-simulator" : ""
        } else {
            base = "macos"
            suffix = ""
        }
        return "\(base)-\(unique.joined(separator: "_"))\(suffix)"
    }
    private func slice(for t: String) -> String { identifier(for: group(for: t)) }
    private var framework: String { module + ".xcframework" }
    private var artifactBundle: String { module + ".artifactbundle" }

    private func stagingArchive(for t: String) -> String {
        let id = identifier(for: group(for: t))
        let arch = architecture(t)
        return "\(framework)/.slices/\(id)-\(arch)/lib\(module).a"
    }
    private func finalArchive(for group: [String]) -> String {
        "\(framework)/\(identifier(for: group))/lib\(module).a"
    }
    public func archive(for t: String) -> String {
        if t.contains("apple") {
            return group(for: t).count > 1 ? stagingArchive(for: t) : finalArchive(for: group(for: t))
        }
        let suffix = targets.count == 1 ? "" : "-\(architecture(t))"
        return "\(artifactBundle)/lib\(module)\(suffix).a"
    }
    public var archive: String { archive(for: target) }
    /// In a directory with the name of the module, because Xcode copies the
    /// headers of all XCFrameworks of an app to one place.
    private func headers(forSlice id: String) -> String {
        "\(framework)/\(id)/Headers/\(module)"
    }
    private func headers(for t: String) -> String {
        t.contains("apple") ? headers(forSlice: slice(for: t)) : "\(artifactBundle)/include"
    }

    /// The files besides the archive, by path in the package.
    public func files(_ api: ExportedAPI) -> [(path: String, text: String)] {
        var files = [
            ("Package.swift", manifest),
            ("Sources/\(name)/\(name).swift", swiftSource(api, name: name)),
        ]
        if isApple {
            for group in groups {
                let dir = headers(forSlice: identifier(for: group))
                if !files.contains(where: { $0.0 == "\(dir)/\(module).h" }) {
                    files.append(("\(dir)/\(module).h", cHeader(api, module: module)))
                    files.append(("\(dir)/module.modulemap", moduleMap))
                }
            }
            files.append(("\(framework)/Info.plist", frameworkInfo))
        } else {
            let dir = headers(for: target)
            files.append(("\(dir)/\(module).h", cHeader(api, module: module)))
            files.append(("\(dir)/module.modulemap", moduleMap))
            files.append(("\(artifactBundle)/info.json", artifactBundleInfo))
        }
        return files
    }

    /// Every file of a finished package, for `fileIdentity`.
    public var paths: [String] {
        let metadata = files(ExportedAPI()).map(\.path)
        if isApple {
            return metadata + groups.map(finalArchive(for:))
        }
        return metadata + targets.map(archive(for:))
    }

    /// The metadata files and this slice's archive, so a multi-slice build
    /// records and reuses each slice on its own.
    public var slicePaths: [String] {
        let otherArchives = Set(targets.filter { $0 != target }.map(archive(for:)))
        let metadata = files(ExportedAPI()).map(\.path).filter { !otherArchives.contains($0) }
        return metadata + [archive]
    }

    public static let mark = "Made by `spacebound swift`, which replaces this file."

    private var platformList: String {
        var entries: [String] = []
        if targets.contains(where: { $0.contains("-apple-ios") }) {
            entries.append(".iOS(\"16.0\")")
        }
        if targets.contains(where: { $0.contains("-apple-macos") || $0.contains("-apple-darwin") }) || !isApple {
            entries.append(".macOS(\"\(oldestMacOS)\")")
        }
        return entries.isEmpty ? "" : "\n        platforms: [\(entries.joined(separator: ", "))],"
    }

    private var manifest: String {
        let path = isApple ? framework : artifactBundle
        return """
            // swift-tools-version: 6.0
            // \(Self.mark)
            import PackageDescription

            let package = Package(
                name: "\(name)",\(platformList)
                products: [.library(name: "\(name)", targets: ["\(name)"])],
                targets: [
                    .binaryTarget(name: "\(module)", path: "\(path)"),
                    .target(name: "\(name)", dependencies: ["\(module)"])
                ])

            """
    }

    private var moduleMap: String {
        """
        module \(module) {
            header "\(module).h"
        \(isApple ? "    link \"compression\"" : "    link \"m\"")
            export *
        }

        """
    }

    /// SwiftPM's non-Apple static-library binary artifact (SE-0482, Swift 6.2).
    private var artifactBundleInfo: String {
        let variants = targets.map { t -> String in
            let triples = artifactBundleTriples(target: t)
            let list = triples.map { "\"\($0)\"" }.joined(separator: ", ")
            return """
                    {
                      "path": "\(URL(fileURLWithPath: archive(for: t)).lastPathComponent)",
                      "supportedTriples": [\(list)],
                      "staticLibraryMetadata": {
                        "headerPaths": ["include"],
                        "moduleMapPath": "include/module.modulemap"
                      }
                    }
                """
        }.joined(separator: ",\n")
        return """
            {
              "schemaVersion": "1.0",
              "artifacts": {
                "\(module)": {
                  "type": "staticLibrary",
                  "version": "1.0.0",
                  "variants": [
            \(variants)
                  ]
                }
              }
            }

            """
    }

    private var frameworkInfo: String {
        let entries = groups.map { group -> String in
            let t = group[0]
            let id = identifier(for: group)
            let archs = group.map(architecture).reduce(into: [String]()) {
                if !$0.contains($1) { $0.append($1) }
            }.map { "                            <string>\($0)</string>" }.joined(separator: "\n")
            let platform = isIOS(t) ? "ios" : "macos"
            let variant = isIOS(t) && isSimulator(t)
                ? "\n                    <key>SupportedPlatformVariant</key>\n                    <string>simulator</string>"
                : ""
            return """
                    <dict>
                        <key>BinaryPath</key>
                        <string>lib\(module).a</string>
                        <key>HeadersPath</key>
                        <string>Headers</string>
                        <key>LibraryIdentifier</key>
                        <string>\(id)</string>
                        <key>LibraryPath</key>
                        <string>lib\(module).a</string>
                        <key>SupportedArchitectures</key>
                        <array>
                \(archs)
                        </array>
                        <key>SupportedPlatform</key>
                        <string>\(platform)</string>\(variant)
                    </dict>
                """
        }.joined(separator: "\n")
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>AvailableLibraries</key>
                <array>
                \(entries)
                </array>
                <key>CFBundlePackageType</key>
                <string>XFWK</string>
                <key>XCFrameworkFormatVersion</key>
                <string>1.0</string>
            </dict>
            </plist>

            """
    }

    /// Combines multi-architecture Apple slices with lipo. Called after all
    /// slices of a universal run have been built.
    public func combineAppleSlices() throws {
        guard isApple else { return }
        let lipo = findOnPath("lipo") ?? "/usr/bin/lipo"
        for group in groups where group.count > 1 {
            let inputs = group.map { stagingArchive(for: $0) }
            let urls = inputs.map { directory.appendingPathComponent($0) }
            guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { continue }
            let final = directory.appendingPathComponent(finalArchive(for: group))
            let temp = final.deletingLastPathComponent().appendingPathComponent(
                ".lib\(module).\(UUID().uuidString).a")
            do {
                try FileManager.default.createDirectory(
                    at: final.deletingLastPathComponent(), withIntermediateDirectories: true)
                _ = try captureOutput(
                    lipo, ["-create"] + urls.map(\.path) + ["-output", temp.path])
                _ = rename(temp.path, final.path)
            } catch {
                try? FileManager.default.removeItem(at: temp)
                throw BuildError.io("cannot combine Apple slices with lipo: \(error)")
            }
        }
    }

    /// A directory that holds something else is not replaced.
    public func checkDirectory() throws {
        let manager = FileManager.default
        guard let present = try? manager.contentsOfDirectory(atPath: directory.path), !present.isEmpty else { return }
        let manifest = try? String(contentsOf: directory.appendingPathComponent("Package.swift"), encoding: .utf8)
        guard manifest?.contains(Self.mark) == true else {
            throw BuildError.io("\(directory.path) exists and is not a package of `spacebound swift`: give another -o")
        }
    }

    public func write(_ api: ExportedAPI) throws {
        for (path, text) in files(api) {
            let url = directory.appendingPathComponent(path)
            // Xcode and SwiftPM build again what has a new date.
            if (try? String(contentsOf: url, encoding: .utf8)) == text { continue }
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                throw BuildError.io("cannot write \(url.path): \(error)")
            }
        }
    }
}

/// Triples SwiftPM can ask for that this archive answers. Clang reports
/// `pc` on some Linux distributions while SwiftPM asks for `unknown`.
private func artifactBundleTriples(target: String) -> [String] {
    var triples = [target]
    if target == "x86_64-pc-linux-gnu" { triples.append("x86_64-unknown-linux-gnu") }
    if target == "x86_64-unknown-linux-gnu" { triples.append("x86_64-pc-linux-gnu") }
    if target == "aarch64-linux-gnu" { triples.append("aarch64-unknown-linux-gnu") }
    if target == "aarch64-unknown-linux-gnu" { triples.append("aarch64-linux-gnu") }
    return triples
}

/// Swift apps name the oldest macOS they run on, and Clang takes the one of
/// this computer unless the target says it.
public func swiftLibraryTarget(_ target: String) -> String {
    guard target.contains("apple") else { return target }
    return target.prefix { $0 != "-" } + "-apple-macosx" + oldestMacOS
}

// MARK: - Linking

/// Makes an archive with one object, in which only the exported functions have
/// global names. The linker of an app takes just the members of an archive
/// that something refers to, and nothing refers to the constructors that
/// register the classes. Two libraries in one app each have a runtime.
public func linkLibrary(
    _ objects: [String], archives: [String] = [], exports: [String], clang: String, target: String,
    directory: URL, output: String
) throws {
    let object = directory.appendingPathComponent("library.o").path
    let list = directory.appendingPathComponent("exports.txt")
    let isApple = target.contains("apple")
    do {
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: output).deletingLastPathComponent(), withIntermediateDirectories: true)
        try exports.map { (isApple ? "_" : "") + $0 + "\n" }.joined().write(to: list, atomically: true, encoding: .utf8)
    } catch {
        throw BuildError.io("cannot write \(output): \(error)")
    }
    var combine = ["--target=\(target)", "-nostdlib", "-r"] + targetSDKFlags(target) + objects
    if !archives.isEmpty {
        if isApple {
            combine += ["-Wl,-all_load"] + archives
        } else {
            combine += ["-Wl,--whole-archive"] + archives + ["-Wl,--no-whole-archive"]
        }
    }
    combine += ["-o", object]
    if isApple {
        try runClang(clang, args: combine + ["-Wl,-exported_symbols_list,\(list.path)"])
    } else {
        // The linker of GNU has no list of exports for a combined object, so
        // objcopy makes the other symbols local. Each library of an app has
        // a runtime, whose names would meet.
        try runClang(clang, args: combine)
        try keepGlobalSymbols(object, listedIn: list.path)
    }
    try runAr(archive: output, objects: [object])
}
