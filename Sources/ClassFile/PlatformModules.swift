import Foundation

/// Where the classes of a JDK are read from, as `--platform-source` names it.
public enum PlatformSource: String, Sendable, CaseIterable {
    /// The runtime image if the JDK has one that can be read, else its JMODs.
    case auto
    case jimage
    case jmod
}

/// A module of a JDK.
public struct ModuleDescriptor: Sendable, Equatable {
    public var name: String
    /// The packages that hold its classes, with `/`.
    public var packages: [String]
}

/// The modules of one JDK. Nothing that compiles classes knows which of the
/// two formats they come from.
///
/// Asking for something in a module that the JDK does not have answers "no";
/// a file that cannot be read throws.
public protocol PlatformModuleProvider: Sendable {
    /// Never `.auto`.
    var source: PlatformSource { get }
    var javaHome: String { get }
    /// The file that holds a module's classes.
    func location(ofModule module: String) -> String
    func modules() throws -> [ModuleDescriptor]
    func hasModule(_ module: String) -> Bool
    /// Binary names, such as `java/lang/Object`, sorted.
    func classNames(in module: String) throws -> [String]
    func containsClass(_ name: String, in module: String) throws -> Bool
    /// Nil if the module has no such class.
    func readClass(_ name: String, in module: String) throws -> Data?
    /// The files of a module's class path that are not classes, sorted.
    func resourcePaths(in module: String) throws -> [String]
    func readResource(_ path: String, in module: String) throws -> Data?
    /// A file of the JDK that is not on a class path, such as `lib/tzdb.dat`
    /// or `conf/security/java.security`.
    func readRuntimeFile(_ path: String, in module: String) throws -> Data?
}

extension PlatformModuleProvider {
    fileprivate func packages(of names: [String]) -> [String] {
        Set(names.compactMap { name in name.lastIndex(of: "/").map { String(name[..<$0]) } }).sorted()
    }

    public func modules(named names: [String]) throws -> [ModuleDescriptor] {
        try names.map { ModuleDescriptor(name: $0, packages: packages(of: try classNames(in: $0))) }
    }
}

/// Modules from `jmods/*.jmod`, which hold the files of a module besides its
/// classes too.
public final class JModProvider: PlatformModuleProvider, @unchecked Sendable {
    public let javaHome: String
    public var source: PlatformSource { .jmod }
    private let lock = NSLock()
    private var indexes: [String: JmodClassIndex] = [:]

    public init(javaHome: String) throws {
        self.javaHome = javaHome
        guard FileManager.default.fileExists(atPath: javaHome + "/" + JmodLoader.relativeJmod) else {
            throw JmodError.missingJmod(JmodLoader.relativeJmod)
        }
    }

    public func location(ofModule module: String) -> String { "\(javaHome)/jmods/\(module).jmod" }

    public func hasModule(_ module: String) -> Bool {
        FileManager.default.fileExists(atPath: location(ofModule: module))
    }

    private func with<T>(_ module: String, _ absent: T, _ body: (JmodClassIndex) throws -> T) throws -> T {
        try lock.withLock {
            if let index = indexes[module] { return try body(index) }
            guard hasModule(module) else { return absent }
            let index = try JmodClassIndex(javaHome: javaHome, module: module)
            indexes[module] = index
            return try body(index)
        }
    }

    public func modules() throws -> [ModuleDescriptor] {
        try modules(named: JmodLoader.jmodModules(javaHome: javaHome).map(\.name))
    }

    public func classNames(in module: String) throws -> [String] {
        try with(module, []) { $0.classNames }
    }

    public func containsClass(_ name: String, in module: String) throws -> Bool {
        try with(module, false) { $0.contains(name) }
    }

    public func readClass(_ name: String, in module: String) throws -> Data? {
        try with(module, nil) { try $0.read(name)?.data }
    }

    public func resourcePaths(in module: String) throws -> [String] {
        try with(module, []) { index in
            index.filePaths.filter { $0.hasPrefix("classes/") }.map { String($0.dropFirst("classes/".count)) }.sorted()
        }
    }

    public func readResource(_ path: String, in module: String) throws -> Data? {
        try readRuntimeFile("classes/" + path, in: module)
    }

    public func readRuntimeFile(_ path: String, in module: String) throws -> Data? {
        try with(module, nil) { try $0.readFile(path).map { Data($0) } }
    }
}

/// Modules from the runtime image, `lib/modules`. The image holds classes and
/// resources only; the other files are in the JDK's directory, where the JVM
/// reads them.
public final class JImageProvider: PlatformModuleProvider {
    public let javaHome: String
    public var source: PlatformSource { .jimage }
    private let image: JImage
    private let names: Set<String>

    public static func imagePath(javaHome: String) -> String { javaHome + "/lib/modules" }

    public init(javaHome: String) throws {
        self.javaHome = javaHome
        let path = Self.imagePath(javaHome: javaHome)
        guard FileManager.default.fileExists(atPath: path) else {
            throw PlatformError.unavailable("the JDK at \(javaHome) has no runtime image lib/modules")
        }
        image = try JImage(path: path)
        names = Set(image.moduleNames)
    }

    public func location(ofModule module: String) -> String { image.path }

    public func hasModule(_ module: String) -> Bool { names.contains(module) }

    public func modules() throws -> [ModuleDescriptor] { try modules(named: image.moduleNames) }

    public func classNames(in module: String) throws -> [String] {
        image.paths(in: module).filter { $0.hasSuffix(".class") }.map { String($0.dropLast(".class".count)) }
    }

    public func containsClass(_ name: String, in module: String) throws -> Bool {
        image.contains(name + ".class", in: module)
    }

    public func readClass(_ name: String, in module: String) throws -> Data? {
        try image.read(name + ".class", in: module)
    }

    public func resourcePaths(in module: String) throws -> [String] {
        image.paths(in: module).filter { !$0.hasSuffix(".class") }
    }

    public func readResource(_ path: String, in module: String) throws -> Data? {
        try image.read(path, in: module)
    }

    public func readRuntimeFile(_ path: String, in module: String) throws -> Data? {
        // The directory has the files of the modules of the image and no
        // others, so a file of an absent module is not there.
        let file = javaHome + "/" + path
        guard hasModule(module), FileManager.default.fileExists(atPath: file) else { return nil }
        do {
            return try Data(contentsOf: URL(fileURLWithPath: file))
        } catch {
            throw PlatformError.unreadable(path: file, why: error.localizedDescription)
        }
    }
}

/// The modules of the JDK at `javaHome`. `auto` takes the JMODs only when there
/// is no runtime image or its format is one that is not read. A damaged image
/// is an error: another source would hide it.
public func openPlatform(javaHome: String, source: PlatformSource) throws -> any PlatformModuleProvider {
    switch source {
    case .jimage: return try JImageProvider(javaHome: javaHome)
    case .jmod: return try JModProvider(javaHome: javaHome)
    case .auto:
        let hasJmods = FileManager.default.fileExists(atPath: javaHome + "/" + JmodLoader.relativeJmod)
        guard FileManager.default.fileExists(atPath: JImageProvider.imagePath(javaHome: javaHome)) else {
            if hasJmods { return try JModProvider(javaHome: javaHome) }
            throw PlatformError.unavailable(
                "the JDK at \(javaHome) has neither a runtime image (lib/modules) nor \(JmodLoader.relativeJmod)")
        }
        do {
            return try JImageProvider(javaHome: javaHome)
        } catch PlatformError.unsupported where hasJmods {
            return try JModProvider(javaHome: javaHome)
        }
    }
}
