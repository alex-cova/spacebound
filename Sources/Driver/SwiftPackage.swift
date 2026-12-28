import Foundation

/// What `spacebound swift` adds to a build.
public struct SwiftLibrary: Sendable {
    /// The name of the package and of the module that Swift imports.
    public var name: String
    /// Classes and methods, as `--export` names them.
    public var exports: [String]
    /// The directory of the package.
    public var directory: String

    public init(name: String, exports: [String], directory: String) {
        self.name = name
        self.exports = exports
        self.directory = directory
    }
}

/// The oldest macOS that a library runs on, which is that of Spacebound's own
/// package. An app gets warnings from the linker for objects of a newer one.
private let oldestMacOS = "14.0"

/// The files of a Swift package around a compiled library.
///
/// On macOS the library is an XCFramework, which Xcode takes on its own too.
/// Swift packages on Linux have no such thing that Swift 6.0 knows, so there
/// the package names the directory of the archive to the linker.
struct SwiftPackageLayout: Sendable {
    var name: String
    var directory: URL
    var target: String

    init(_ library: SwiftLibrary, target: String) {
        name = library.name
        directory = URL(fileURLWithPath: library.directory, isDirectory: true)
        self.target = target
    }

    var isApple: Bool { target.contains("apple") }
    /// The C module.
    var module: String { "C" + name }
    private var architecture: String { target.hasPrefix("aarch64") ? "arm64" : String(target.prefix { $0 != "-" }) }
    private var slice: String { "macos-" + architecture }
    private var framework: String { module + ".xcframework" }

    var archive: String { isApple ? "\(framework)/\(slice)/lib\(module).a" : "\(module)/lib\(module).a" }
    /// In a directory with the name of the module, because Xcode copies the
    /// headers of all XCFrameworks of an app to one place.
    private var headers: String { isApple ? "\(framework)/\(slice)/Headers/\(module)" : module }

    /// The files besides the archive, by path in the package.
    func files(_ api: ExportedAPI) -> [(path: String, text: String)] {
        var files = [
            ("Package.swift", manifest),
            ("Sources/\(name)/\(name).swift", swiftSource(api, name: name)),
            ("\(headers)/\(module).h", cHeader(api, module: module)),
            ("\(headers)/module.modulemap", moduleMap),
        ]
        if isApple { files.append(("\(framework)/Info.plist", frameworkInfo)) }
        return files
    }

    /// Every file of a finished package, for `fileIdentity`.
    var paths: [String] { files(ExportedAPI()).map(\.path) + [archive] }

    static let mark = "Made by `spacebound swift`, which replaces this file."

    private var manifest: String {
        let libraryTarget = isApple
            ? ".binaryTarget(name: \"\(module)\", path: \"\(framework)\")"
            : ".systemLibrary(name: \"\(module)\", path: \"\(module)\")"
        let linking = isApple
            ? "" : ", linkerSettings: [.unsafeFlags([\"-L\\(Context.packageDirectory)/\(module)\"])]"
        return """
            // swift-tools-version: 5.9
            // \(Self.mark)
            import PackageDescription

            let package = Package(
                name: "\(name)",
                platforms: [.macOS("\(oldestMacOS)")],
                products: [.library(name: "\(name)", targets: ["\(name)"])],
                targets: [
                    \(libraryTarget),
                    .target(name: "\(name)", dependencies: ["\(module)"]\(linking)),
                ])

            """
    }

    private var moduleMap: String {
        """
        module \(module) {
            header "\(module).h"
        \(isApple ? "    link \"compression\"" : "    link \"\(module)\"\n    link \"m\"")
            export *
        }

        """
    }

    private var frameworkInfo: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>AvailableLibraries</key>
            <array>
                <dict>
                    <key>BinaryPath</key>
                    <string>lib\(module).a</string>
                    <key>HeadersPath</key>
                    <string>Headers</string>
                    <key>LibraryIdentifier</key>
                    <string>\(slice)</string>
                    <key>LibraryPath</key>
                    <string>lib\(module).a</string>
                    <key>SupportedArchitectures</key>
                    <array>
                        <string>\(architecture)</string>
                    </array>
                    <key>SupportedPlatform</key>
                    <string>macos</string>
                </dict>
            </array>
            <key>CFBundlePackageType</key>
            <string>XFWK</string>
            <key>XCFrameworkFormatVersion</key>
            <string>1.0</string>
        </dict>
        </plist>

        """
    }

    /// A directory that holds something else is not replaced.
    func checkDirectory() throws {
        let manager = FileManager.default
        guard let present = try? manager.contentsOfDirectory(atPath: directory.path), !present.isEmpty else { return }
        let manifest = try? String(contentsOf: directory.appendingPathComponent("Package.swift"), encoding: .utf8)
        guard manifest?.contains(Self.mark) == true else {
            throw BuildError.io("\(directory.path) exists and is not a package of `spacebound swift`: give another -o")
        }
    }

    func write(_ api: ExportedAPI) throws {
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

/// Swift apps name the oldest macOS they run on, and Clang takes the one of
/// this computer unless the target says it.
func swiftLibraryTarget(_ target: String) -> String {
    guard target.contains("apple") else { return target }
    return target.prefix { $0 != "-" } + "-apple-macosx" + oldestMacOS
}

// MARK: - Linking

/// Makes an archive with one object, in which only the exported functions have
/// global names. The linker of an app takes just the members of an archive
/// that something refers to, and nothing refers to the constructors that
/// register the classes. Two libraries in one app each have a runtime.
func linkLibrary(
    _ objects: [String], exports: [String], clang: String, target: String, directory: URL, output: String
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
    let combine = ["--target=\(target)", "-nostdlib", "-r"] + objects + ["-o", object]
    if isApple {
        try runClang(clang, args: combine + ["-Wl,-exported_symbols_list,\(list.path)"])
    } else {
        try runClang(clang, args: combine)
        guard let objcopy = findOnPath("objcopy") ?? findOnPath("llvm-objcopy") else {
            throw BuildError.io("no `objcopy` found on PATH, which a library for Swift needs on Linux")
        }
        do {
            _ = try captureOutput(objcopy, ["--keep-global-symbols=\(list.path)", "--strip-unneeded", object])
        } catch {
            throw BuildError.io("cannot hide the symbols of the library: \(error)")
        }
    }
    try runAr(archive: output, objects: [object])
}
