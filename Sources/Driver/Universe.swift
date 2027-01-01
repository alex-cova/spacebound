import Cache
import ClassFile
import Analysis
import Codegen
import Foundation
import BuildSupport

/// One loaded `--lib` dependency: metadata plus the resolved archive.
struct LoadedLib: Sendable {
    var meta: LibMeta
    var archive: String
    var classes: [String: ClassFile]
}

/// Everything compilation needs: app classes plus library metadata.
/// A class may come from one place only; library classes resolve, lay
/// out, and number identically to their own compilation via the metadata.
struct Universe: Sendable {
    var app: [String: ClassFile]
    var loadOrder: [String]
    /// Binary names implemented by archives (never compiled here).
    var libNames: Set<String>
    /// Archive paths in `--lib` order (dependents first for linking).
    var archives: [String]
    /// App plus synthetic library classes, for hierarchy and layout.
    var all: [String: ClassFile]
    var hierarchy: ClassHierarchy
    /// Ordered union of dependency slot tables for `vtableSlots(reserved:)`.
    var reserved: [(name: String, descriptor: String)]
    /// Each library's own slot table, checked against the merged numbering.
    var librarySlotTables: [(path: String, slots: [LibSlot])] = []
    /// Compact shared vtable numbering from dependency-pack libraries.
    var libraryVtableNumbers: [String: Int] = [:]
    /// Jar index + parse cache when inputs used lazy ingest.
    var lazyCatalog: LazyClassCatalog?
    /// Classes listed in lazy jar indexes (not yet parsed).
    var indexedClassCount: Int?
    /// OpenJDK classes admitted for this build (kept in the hierarchy map
    /// for assignability even when not on the entry reachability frontier).
    var jdkPinned: [String: ClassFile] = [:]
    /// Methods compiled into archives, by library path. A reachable method
    /// of a library class that no archive compiled is an actionable build
    /// error, not a link failure.
    var libProvided: [MethodRef: String] = [:]
    /// Declarations present in library metadata whose bodies are not in the
    /// archives. Caller resolution may use them, but vtable entries trap
    /// instead of referencing a missing symbol.
    var libUncompiled: Set<MethodRef> = []
    /// Runtime capabilities required by compiled library bodies.
    var libFeatures: LibRuntimeFeatures = LibRuntimeFeatures()
}

/// Class files of Java 1.1 (major 45) to 27 (major 71). Libraries often still
/// compile for Java 5 to 8 (Kotlin's reflection library is major 50), and a
/// few have parts of older ones, whose format has no instruction that the later verifier cannot check.
let acceptedMajorVersions = UInt16(45)...71

func requireBetaClassFile(_ parsed: ClassFile, source: String) throws {
    if parsed.minorVersion == 65535 {
        throw BuildError.io(
            "\(dotted(parsed.thisClass)): preview class files are outside the Beta subset (\(source))")
    }
    if !acceptedMajorVersions.contains(parsed.majorVersion) {
        throw BuildError.io(
            "\(dotted(parsed.thisClass)): class-file major \(parsed.majorVersion) is unsupported; Java 1.1 (45) to 27 (71) only (\(source))")
    }
}

func loadClasses(path: String) throws -> [ClassEntry] {
    do {
        return try ClassSource.load(path: path)
    } catch let error as ClassSourceError {
        throw BuildError.io(error.description)
    } catch let error as ClassFileError {
        throw BuildError.io(error.description)
    } catch {
        throw BuildError.io("cannot read \(path): \(error)")
    }
}

private final class LibMetaCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: (identity: String, meta: LibMeta)] = [:]

    func get(_ path: String, identity: String) -> LibMeta? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[path], entry.identity == identity else { return nil }
        return entry.meta
    }

    func put(_ meta: LibMeta, at path: String, identity: String) {
        lock.lock()
        entries[path] = (identity, meta)
        lock.unlock()
    }
}

private final class LibArchiveValidationCache: @unchecked Sendable {
    private let lock = NSLock()
    private var valid: [String: (identity: String, expected: String)] = [:]

    func isValid(_ path: String, identity: String, expected: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = valid[path] else { return false }
        return entry.identity == identity && entry.expected == expected
    }

    func markValid(_ path: String, identity: String, expected: String) {
        lock.lock()
        valid[path] = (identity, expected)
        lock.unlock()
    }
}

private let libMetaCache = LibMetaCache()
private let libArchiveValidationCache = LibArchiveValidationCache()

/// Decode `.sbmeta` metadata and locate its sibling archive. With `target`,
/// the library must have been compiled for that triple and this runtime ABI,
/// and the archive must be the one the metadata was written with. Callers
/// that only need metadata avoid building synthetic class files, and repeated
/// loads of an unchanged file reuse the decoded metadata and archive check.
func loadLibInfo(path: String, target: String?) throws -> (meta: LibMeta, archive: String) {
    let url = URL(fileURLWithPath: path)
    let canonical = url.standardizedFileURL.path
    let identity = fileIdentity(canonical) ?? ""
    let meta: LibMeta
    if let cached = libMetaCache.get(canonical, identity: identity) {
        meta = cached
    } else {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw BuildError.io("cannot read library metadata \(path): \(error)")
        }
        let decoded: LibMeta
        do {
            decoded = try JSONDecoder().decode(LibMeta.self, from: data)
        } catch {
            throw BuildError.io("cannot parse \(path) as .sbmeta: \(error)")
        }
        guard decoded.format == 1 else {
            throw BuildError.io("\(path): unsupported .sbmeta format \(decoded.format) (need 1)")
        }
        libMetaCache.put(decoded, at: canonical, identity: identity)
        meta = decoded
    }
    if let target {
        guard meta.target == target else {
            throw BuildError.io(
                "\(path): compiled for \(meta.target ?? "an unrecorded target"), "
                    + "this build targets \(target); rebuild the library")
        }
        guard meta.runtimeABI == Toolchain.runtimeABIVersion else {
            throw BuildError.io(
                "\(path): runtime ABI \(meta.runtimeABI.map(String.init) ?? "unrecorded"), "
                    + "this build uses \(Toolchain.runtimeABIVersion); rebuild the library")
        }
    }
    let archiveURL = url.deletingLastPathComponent().appendingPathComponent(meta.archive)
    guard FileManager.default.fileExists(atPath: archiveURL.path) else {
        throw BuildError.io("\(path): archive missing (expected at \(archiveURL.path))")
    }
    if target != nil {
        guard let expected = meta.archiveSha256 else {
            throw BuildError.io("\(path): no archive digest recorded; rebuild the library")
        }
        let archiveIdentity = fileIdentity(archiveURL.path) ?? ""
        if !libArchiveValidationCache.isValid(archiveURL.path, identity: archiveIdentity, expected: expected) {
            let bytes: Data
            do {
                bytes = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
            } catch {
                throw BuildError.io("cannot read library archive \(archiveURL.path): \(error)")
            }
            let actual = bytes.withUnsafeBytes { SHA256.hex($0) }
            guard actual == expected else {
                throw BuildError.io(
                    "\(archiveURL.path) is not the archive \(path) was written with "
                        + "(sha256 \(actual), expected \(expected)); rebuild the library")
            }
            libArchiveValidationCache.markValid(archiveURL.path, identity: archiveIdentity, expected: expected)
        }
    }
    return (meta, archiveURL.path)
}

/// Load one `.sbmeta` and its archive. With `target`, the library must have
/// been compiled for that triple and this runtime ABI, and the archive must
/// be the one the metadata was written with.
func loadLib(path: String, target: String?) throws -> LoadedLib {
    let info = try loadLibInfo(path: path, target: target)
    var classes: [String: ClassFile] = [:]
    for c in info.meta.classes {
        classes[c.name] = syntheticClassFile(from: c)
    }
    return LoadedLib(meta: info.meta, archive: info.archive, classes: classes)
}

private func inputUsesLazyJarIngest(_ inputs: [String]) -> Bool {
    inputs.contains { $0.hasSuffix(".jar") || $0.hasSuffix(".zip") }
}

func prepareUniverse(
    inputs: [String], libs: [String], verbose: Bool, target: String? = nil,
    generatedInput: String? = nil, shadowLibs: Set<String> = []
) throws -> Universe {
    // Load library metadata first: a dependency pack may stand in for the
    // classes of an input jar that is still passed for its resources. Plain
    // `--lib` keeps rejecting a class present in both places.
    var loadedLibs: [(path: String, lib: LoadedLib)] = []
    for lib in libs {
        loadedLibs.append((lib, try loadLib(path: lib, target: target)))
    }
    var shadowedNames = Set<String>()
    if !shadowLibs.isEmpty {
        for entry in loadedLibs where shadowLibs.contains(entry.path) {
            shadowedNames.formUnion(entry.lib.classes.keys)
        }
    }
    // A class made during the build can stand in for one of a library.
    var made = Set<String>()
    if let generatedInput {
        for file in try ClassSource.load(path: generatedInput) {
            made.insert(try ClassFile.parse(file.data, source: file.name).thisClass)
        }
    }
    var app: [String: ClassFile] = [:]
    var loadOrder: [String] = []
    var lazyCatalog: LazyClassCatalog?
    var indexedClassCount: Int?
    // Remember where each bytecode class came from so duplicate diagnostics
    // can name both inputs.
    var classOrigins: [String: String] = [:]
    var seenInputs = Set<String>()
    for input in inputs where input != generatedInput {
        let canonical: String
        if let resolved = realpath(input, nil) {
            canonical = String(cString: resolved)
            free(resolved)
        } else {
            canonical = URL(fileURLWithPath: input).standardizedFileURL.path
        }
        guard seenInputs.insert(canonical).inserted else {
            throw BuildError.io("input \(input) is listed more than once")
        }
    }
    let useLazy = inputUsesLazyJarIngest(inputs)

    if useLazy {
        var locations: [String: ClassLocation] = [:]
        for input in inputs {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: input, isDirectory: &isDir) else {
                throw BuildError.io(ClassSourceError.notFound(input).description)
            }
            if input.hasSuffix(".jar") || input.hasSuffix(".zip") {
                let index = try ClassSource.buildIndex(path: input)
                for (name, loc) in index.locations where !made.contains(name) && !shadowedNames.contains(name) {
                    if let first = classOrigins[name] {
                        throw BuildError.io(
                            "duplicate class \(dotted(name)): \(first) and \(loc.displayName)")
                    }
                    classOrigins[name] = loc.displayName
                    locations[name] = loc
                }
                continue
            }
            for entry in try loadClasses(path: input) {
                let parsed: ClassFile
                do {
                    parsed = withoutDeadBranches(try ClassFile.parse(entry.data, source: entry.name))
                } catch let error as ClassFileError {
                    throw BuildError.io(error.description)
                }
                try requireBetaClassFile(parsed, source: entry.name)
                if input != generatedInput, made.contains(parsed.thisClass) { continue }
                if shadowedNames.contains(parsed.thisClass) { continue }
                if let first = classOrigins[parsed.thisClass] {
                    throw BuildError.io(
                        "duplicate class \(dotted(parsed.thisClass)): \(first) and \(entry.name)")
                }
                classOrigins[parsed.thisClass] = entry.name
                app[parsed.thisClass] = parsed
                loadOrder.append(parsed.thisClass)
            }
        }
        indexedClassCount = locations.count
        lazyCatalog = LazyClassCatalog(index: ClassIndex(locations: locations), preloaded: app)
        if verbose, let indexedClassCount {
            writeStandardError(
                "spacebound: indexed \(indexedClassCount) classes (lazy jar ingest)\n")
        }
    } else {
        for input in inputs {
            for entry in try loadClasses(path: input) {
                let parsed: ClassFile
                do {
                    parsed = withoutDeadBranches(try ClassFile.parse(entry.data, source: entry.name))
                } catch let error as ClassFileError {
                    throw BuildError.io(error.description)
                }
                try requireBetaClassFile(parsed, source: entry.name)
                if input != generatedInput, made.contains(parsed.thisClass) { continue }
                if shadowedNames.contains(parsed.thisClass) { continue }
                if let first = classOrigins[parsed.thisClass] {
                    throw BuildError.io(
                        "duplicate class \(dotted(parsed.thisClass)): \(first) and \(entry.name)")
                }
                classOrigins[parsed.thisClass] = entry.name
                app[parsed.thisClass] = parsed
                loadOrder.append(parsed.thisClass)
            }
        }
    }
    var libNames = Set<String>()
    var archives: [String] = []
    var reserved: [(name: String, descriptor: String)] = []
    var seenSlots = Set<String>()
    var all = app
    var librarySlotTables: [(path: String, slots: [LibSlot])] = []
    var libraryVtableNumbers: [String: Int] = [:]
    var definingLib: [String: String] = [:]
    var libProvided: [MethodRef: String] = [:]
    var libUncompiled: Set<MethodRef> = []
    var libFeatures = LibRuntimeFeatures()
    for (lib, loaded) in loadedLibs {
        archives.append(loaded.archive)
        librarySlotTables.append((lib, loaded.meta.vtableSlots))
        if let features = loaded.meta.features { libFeatures.merge(features) }
        for number in loaded.meta.vtableNumbers ?? [] {
            let key = "\(number.name)\n\(number.descriptor)"
            if let previous = libraryVtableNumbers[key], previous != number.index {
                throw BuildError.io(
                    "\(lib): vtable slot \(dotted(number.name))\(number.descriptor) is "
                        + "\(number.index) but an earlier library records \(previous); rebuild with --lib on each library listed before it")
            }
            libraryVtableNumbers[key] = number.index
        }
        for slot in loaded.meta.vtableSlots {
            if seenSlots.insert("\(slot.name)\n\(slot.descriptor)").inserted {
                reserved.append((slot.name, slot.descriptor))
            }
        }
        // Two definitions would link as duplicate symbols or, worse, pick
        // one silently.
        for (name, classFile) in loaded.classes.sorted(by: { $0.key < $1.key }) {
            if let other = definingLib[name] {
                throw BuildError.io("\(dotted(name)) is defined by both \(other) and \(lib)")
            }
            if app[name] != nil || lazyCatalog?.contains(binary: name) == true {
                throw BuildError.io(
                    "\(dotted(name)) is in the inputs and in \(lib); remove it from one of them")
            }
            definingLib[name] = lib
            libNames.insert(name)
            all[name] = classFile
        }
        for metaClass in loaded.meta.classes {
            for member in metaClass.methods {
                libProvided[
                    MethodRef(
                        className: metaClass.name, name: member.name,
                        descriptor: member.descriptor)] = lib
            }
            for member in metaClass.uncompiledMethods ?? [] {
                libUncompiled.insert(MethodRef(
                    className: metaClass.name, name: member.name,
                    descriptor: member.descriptor))
            }
        }
    }
    var universe = Universe(
        app: app, loadOrder: loadOrder, libNames: libNames, archives: archives,
        all: all, hierarchy: ClassHierarchy(classes: all), reserved: reserved,
        lazyCatalog: lazyCatalog, indexedClassCount: indexedClassCount,
        libProvided: libProvided, libUncompiled: libUncompiled, libFeatures: libFeatures)
    universe.librarySlotTables = librarySlotTables
    universe.libraryVtableNumbers = libraryVtableNumbers
    return universe
}

/// Every library dispatches through the slot numbers it was compiled with,
/// so each library's table must sit unchanged at the front of `slots`.
/// Libraries compiled independently of each other number their own slots
/// from zero and cannot share one image.
func checkLibrarySlotLayout(
    _ tables: [(path: String, slots: [LibSlot])], slots: [(name: String, descriptor: String)]
) throws {
    for table in tables {
        for (index, slot) in table.slots.enumerated() {
            guard index < slots.count, slots[index].name == slot.name,
                slots[index].descriptor == slot.descriptor
            else {
                let here = index < slots.count ? "\(slots[index].name)\(slots[index].descriptor)" : "unassigned"
                throw BuildError.io(
                    "\(table.path): vtable slot \(index) is \(slot.name)\(slot.descriptor) in the library "
                        + "but \(here) in this build: it was compiled against other libraries than the "
                        + "ones it is linked with here; rebuild it with --lib on each library listed before it")
            }
        }
    }
}

/// Refresh universe maps after reachability extended `classes` in place.
/// Unrooted `spacebound lib` over a jar would parse the whole archive; require `--root`.
func requireRootedJarLib(universe: Universe, rooted: Bool) throws {
    guard !rooted, universe.lazyCatalog != nil else { return }
    let indexed = universe.indexedClassCount ?? universe.lazyCatalog?.indexedCount ?? 0
    throw BuildError.io(
        "spacebound: unrooted library build cannot use a JAR or ZIP input (\(indexed) indexed classes); "
            + "pass --root owner.name(descriptor) or use a class directory")
}

func syncUniverseAfterReachability(universe: inout Universe, classes: [String: ClassFile]) {
    let libs = universe.libNames
    var merged = classes
    for (name, classFile) in universe.jdkPinned where merged[name] == nil {
        merged[name] = classFile
    }
    universe.all = merged
    universe.app = Dictionary(
        uniqueKeysWithValues: merged.filter { !libs.contains($0.key) })
    if let catalog = universe.lazyCatalog {
        let fromCatalog = catalog.orderedNames.filter { universe.app[$0] != nil }
        var seen = Set<String>()
        var order: [String] = []
        for name in universe.loadOrder where universe.app[name] != nil {
            if seen.insert(name).inserted { order.append(name) }
        }
        for name in fromCatalog where seen.insert(name).inserted {
            order.append(name)
        }
        universe.loadOrder = order
    }
    universe.hierarchy = ClassHierarchy(classes: merged)
}
