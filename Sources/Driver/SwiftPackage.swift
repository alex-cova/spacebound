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
    func files(methods: [ExportedMethod]) -> [(path: String, text: String)] {
        var files = [
            ("Package.swift", manifest),
            ("Sources/\(name)/\(name).swift", swiftSource(methods, name: name)),
            ("\(headers)/\(module).h", header(methods, module: module)),
            ("\(headers)/module.modulemap", moduleMap),
        ]
        if isApple { files.append(("\(framework)/Info.plist", frameworkInfo)) }
        return files
    }

    /// Every file of a finished package, for `fileIdentity`.
    var paths: [String] { files(methods: []).map(\.path) + [archive] }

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

    func write(_ methods: [ExportedMethod]) throws {
        for (path, text) in files(methods: methods) {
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

// MARK: - C

/// The declaration of the function for a method, without the semicolon.
private func declaration(_ method: ExportedMethod, module: String) -> String {
    var parameters: [String] = []
    for (index, parameter) in method.parameters.enumerated() {
        parameters.append("\(parameter.type.c)\(parameter.type.isObject ? "" : " ")arg\(index)")
        if parameter.type.isObject { parameters.append("int64_t arg\(index)_length") }
    }
    parameters.append("\(module)_error *error")
    let result = method.returns.map { $0.isObject ? "\(module)_buffer" : $0.c } ?? "void"
    return "\(result) \(method.cName)(\(parameters.joined(separator: ", ")))"
}

private func header(_ methods: [ExportedMethod], module: String) -> String {
    let functions = methods.map { "// \($0.signature)\n\(declaration($0, module: module));\n" }
    return """
        // \(SwiftPackageLayout.mark)
        //
        // One function for each exported Java method. Any thread can call them. A text
        // is valid UTF-8 without a zero at its end. A length of -1 stands for null.
        #ifndef \(module)_h
        #define \(module)_h

        #include <stdbool.h>
        #include <stdint.h>

        #ifdef __cplusplus
        extern "C" {
        #endif

        // A copy for the caller, who frees `data` with free(). It is NULL for null.
        typedef struct {
            uint8_t *data;
            int64_t length;
        } \(module)_buffer;

        // What the method threw. If it threw nothing, `classes.data` is NULL. `classes`
        // has the name of the exception's class and those of its superclasses, one per
        // line. The caller frees all three. A function takes NULL in place of an error.
        typedef struct {
            \(module)_buffer classes;
            \(module)_buffer message;
            \(module)_buffer trace;
        } \(module)_error;

        \(functions.joined(separator: "\n"))
        #ifdef __cplusplus
        }
        #endif

        #endif

        """
}

/// The functions of the header. `setup` are the lines that set the runtime
/// up, and `guards` the initializers of the classes that have one.
func exportedFunctions(
    _ methods: [ExportedMethod], module: String, setup: [String], guardOf: (ExportedMethod) -> String?,
    symbolOf: (ExportedMethod) -> String
) -> [String] {
    // The declarations come with the header's types, so that a mistake here is
    // an error of the C compiler.
    var lines = ["#include <string.h>"] + header(methods, module: module).components(separatedBy: "\n")
    lines += [
        "_Static_assert(sizeof(\(module)_error) == sizeof(spacebound_library_error_t), \"layout\");",
        "static void start(void) {",
        "    spacebound_library_start();",
    ]
    lines += setup + ["    spacebound_library_started();", "}"]
    for name in Set(methods.compactMap(guardOf)).sorted() { lines.append("extern void \(name)(void);") }
    for method in methods {
        let types = method.parameters.map(\.type)
        let symbol = symbolOf(method)
        lines.append(
            "extern \(method.returns?.compiled ?? "void") \(symbol)(\(types.isEmpty ? "void" : types.map(\.compiled).joined(separator: ", ")));")
        lines.append(declaration(method, module: module) + " {")
        if let returns = method.returns {
            lines.append(returns.isObject ? "    \(module)_buffer result = {0, 0};" : "    \(returns.c) result = 0;")
        }
        lines.append("    spacebound_library_enter(start, __builtin_frame_address(0));")
        var arguments: [String] = []
        for (index, type) in types.enumerated() {
            let name = "arg\(index)"
            switch type {
            case .string:
                lines.append("    void *object\(index) = spacebound_library_string(\(name), \(name)_length);")
                arguments.append("object\(index)")
            case .bytes:
                lines.append("    void *object\(index) = spacebound_library_byte_array(\(name), \(name)_length);")
                arguments.append("object\(index)")
            case .float, .double:
                lines.append("    \(type.compiled) bits\(index);")
                lines.append("    memcpy(&bits\(index), &\(name), sizeof(\(name)));")
                arguments.append("bits\(index)")
            default: arguments.append(name)
            }
        }
        if let name = guardOf(method) { lines.append("    if (!spacebound_pending) \(name)();") }
        lines.append("    if (!spacebound_pending) {")
        let call = "\(symbol)(\(arguments.joined(separator: ", ")));"
        switch method.returns {
        case nil: lines.append("        \(call)")
        case .string, .bytes:
            let copy = method.returns == .string ? "text" : "bytes"
            lines.append("        void *made = \(call)")
            lines.append("        if (!spacebound_pending) result.data = spacebound_library_\(copy)(made, &result.length);")
        case let returns?:
            lines.append("        \(returns.compiled) made = \(call)")
            switch returns {
            case .float, .double: lines.append("        if (!spacebound_pending) memcpy(&result, &made, sizeof(result));")
            // Of the int that compiled code has for a boolean, the JVM keeps this bit.
            case .boolean: lines.append("        if (!spacebound_pending) result = made & 1;")
            default: lines.append("        if (!spacebound_pending) result = (\(returns.c))made;")
            }
        }
        lines.append("    }")
        lines.append("    spacebound_library_leave((spacebound_library_error_t *)error);")
        if method.returns != nil { lines.append("    return result;") }
        lines.append("}")
    }
    return lines
}

// MARK: - Swift

private let swiftKeywords: Set<String> = [
    "Any", "Self", "Type", "Protocol", "as", "associatedtype", "break", "case", "catch", "class", "continue", "default",
    "defer", "deinit", "do", "else", "enum", "extension", "fallthrough", "false", "fileprivate", "for", "func", "guard",
    "if", "import", "in", "init", "inout", "internal", "is", "let", "nil", "operator", "precedencegroup", "private",
    "protocol", "public", "repeat", "rethrows", "return", "self", "static", "struct", "subscript", "super", "switch",
    "throw", "throws", "true", "try", "typealias", "var", "where", "while",
]

private func swiftName(_ name: String) -> String { swiftKeywords.contains(name) ? "`\(name)`" : name }

private func swiftSource(_ methods: [ExportedMethod], name: String) -> String {
    let module = "C" + name
    var types: [String] = []
    for method in methods where !types.contains(method.swiftType) { types.append(method.swiftType) }
    var lines = [
        "// \(SwiftPackageLayout.mark)",
        "import \(module)",
        "import Foundation",
    ]
    for type in types {
        let members = methods.filter { $0.swiftType == type }
        lines += ["", "/// The Java class \(dotted(members[0].ref.className)).", "public enum \(swiftName(type)) {"]
        for (index, method) in members.enumerated() {
            if index > 0 { lines.append("") }
            lines += swiftFunction(method, module: module).map { $0.isEmpty ? $0 : "    " + $0 }
        }
        lines.append("}")
    }
    return lines.joined(separator: "\n") + "\n\n" + swiftSupport(module: module)
}

private func swiftFunction(_ method: ExportedMethod, module: String) -> [String] {
    let parameters = method.parameters.map { "_ \(swiftName($0.name)): \($0.type.swift)\($0.type.isObject ? "?" : "")" }
    let result = method.returns.map { " -> \($0.swift)\($0.isObject ? "!" : "")" } ?? ""
    var lines = ["/// `\(method.signature)`"]
    if method.returns != nil { lines.append("@discardableResult") }
    lines.append(
        "public static func \(swiftName(swiftIdentifier(method.ref.name)))(\(parameters.joined(separator: ", "))) throws\(result) {")
    lines.append("    var __error = \(module)_error()")
    // Objects are only valid within a closure, so the call is inside of all.
    var arguments: [String] = []
    var closures: [String] = []
    for (index, parameter) in method.parameters.enumerated() {
        guard parameter.type.isObject else {
            arguments.append(swiftName(parameter.name))
            continue
        }
        let helper = parameter.type == .string ? "__withText" : "__withBytes"
        closures.append("\(helper)(\(swiftName(parameter.name))) { __data\(index), __length\(index) in")
        arguments += ["__data\(index)", "__length\(index)"]
    }
    var indent = "    "
    let target = method.returns == nil ? "" : "let __result = "
    for (index, closure) in closures.enumerated() {
        lines.append(indent + (index == 0 ? target : "") + closure)
        indent += "    "
    }
    lines.append(
        indent + (closures.isEmpty ? target : "") + "\(method.cName)(\((arguments + ["&__error"]).joined(separator: ", ")))")
    for _ in closures {
        indent.removeLast(4)
        lines.append(indent + "}")
    }
    lines.append("    try __check(__error)")
    switch method.returns {
    case nil: break
    case .string: lines.append("    return __text(__result)")
    case .bytes: lines.append("    return __bytes(__result)")
    default: lines.append("    return __result")
    }
    lines.append("}")
    return lines
}

private func swiftSupport(module: String) -> String {
    """
    /// What a Java method threw.
    public struct JavaException: Error, LocalizedError, CustomStringConvertible, Sendable {
        /// The name of its class, such as `java.io.FileNotFoundException`, and
        /// then those of its superclasses.
        public let classNames: [String]
        /// What `getMessage()` returns.
        public let message: String?
        /// What `printStackTrace()` prints.
        public let stackTrace: String

        public var className: String { classNames[0] }

        /// Whether a Java `catch` of this class would catch it.
        public func isInstance(of className: String) -> Bool { classNames.contains(className) }

        public var description: String { message.map { "\\(className): \\($0)" } ?? className }
        public var errorDescription: String? { description }
    }

    private func __check(_ error: \(module)_error) throws {
        guard let classes = __text(error.classes) else { return }
        throw JavaException(
            classNames: classes.split(separator: "\\n").map(String.init), message: __text(error.message),
            stackTrace: __text(error.trace) ?? "")
    }

    private func __text(_ buffer: \(module)_buffer) -> String? {
        guard let data = buffer.data else { return nil }
        defer { free(data) }
        return String(decoding: UnsafeBufferPointer(start: data, count: Int(buffer.length)), as: UTF8.self)
    }

    private func __bytes(_ buffer: \(module)_buffer) -> Data? {
        buffer.data.map { Data(bytesNoCopy: $0, count: Int(buffer.length), deallocator: .free) }
    }

    private func __withText<Result>(_ text: String?, _ body: (UnsafePointer<UInt8>?, Int64) -> Result) -> Result {
        guard var text else { return body(nil, -1) }
        return text.withUTF8 { body($0.baseAddress, Int64($0.count)) }
    }

    private func __withBytes<Result>(_ bytes: Data?, _ body: (UnsafePointer<UInt8>?, Int64) -> Result) -> Result {
        guard let bytes else { return body(nil, -1) }
        return bytes.withUnsafeBytes { body($0.bindMemory(to: UInt8.self).baseAddress, Int64($0.count)) }
    }

    """
}
