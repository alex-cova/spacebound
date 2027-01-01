import Analysis
import Cache
import ClassFile
import Foundation
import BuildSupport

/// An archive is named by which input it is and where in that, so that other
/// paths give the same answer.
private func archiveName(of location: ClassLocation, inputs: [String]) -> String {
    let path = location.displayName.prefix(upTo: location.displayName.lastIndex(of: "!")
        ?? location.displayName.startIndex)
    let input = inputs.firstIndex { path == $0 || path.hasPrefix($0 + "!") }
    return input.map { "\($0)" + path.dropFirst(inputs[$0].count) } ?? String(path)
}

private struct ManifestEntry {
    var fingerprint: String
    var token: String
    var shape: String?
}

private struct ShapeManifest {
    var entries: [String: ManifestEntry] = [:]

    static func load(_ url: URL) -> ShapeManifest? {
        guard let text = Sealed.text(of: url) else { return nil }
        var manifest = ShapeManifest()
        var lines = text.split(separator: "\n")[...]
        guard lines.first == "v2" else { return nil }
        lines = lines.dropFirst()
        for line in lines {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4 else { return nil }
            let shape = fields[3].isEmpty ? nil : fields[3]
            manifest.entries[fields[0]] = ManifestEntry(
                fingerprint: fields[1], token: fields[2], shape: shape)
        }
        return manifest
    }

    /// Returns by how much the file grew.
    func save(_ url: URL) -> Int {
        var lines = ["v2"]
        for name in entries.keys.sorted() {
            guard let entry = entries[name] else { continue }
            lines.append("\(name)\t\(entry.fingerprint)\t\(entry.token)\t\(entry.shape ?? "")")
        }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return try Sealed.write(lines.joined(separator: "\n") + "\n", to: url)
        } catch {
            // A missing manifest only makes the next build miss its summaries.
            return 0
        }
    }
}

/// Sets up and finishes the persistent reachability summary layer for one
/// build. Context and structural tokens live in the manifest; a body-only
/// edit keeps every token and therefore reuses the same summary file.
final class ReachabilityCache {
    let store: ReachabilitySummaryStore?
    /// Of everything but the classes of the inputs that decides a search.
    let contextKey: String
    /// What each class of the inputs is, by name: its bytes and which archive
    /// it is in. Nil if a class has neither.
    let identities: [String: String]?
    private var manifest: ShapeManifest?
    private let manifestURL: URL?
    private let catalog: LazyClassCatalog?
    private let manifestInputNames: Set<String>

    init?(
        cacheDir: String?, request: BuildRequest, toolchain: ToolchainReport,
        workingClasses: [String: ClassFile],
        lazyCatalog: LazyClassCatalog?, jdkRelease: JDKRelease?,
        hasHostResolverProvider: Bool
    ) {
        guard let cacheDir, request.generatedInput == nil,
            !request.springClasses
        else { return nil }
        let root = URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("reachability", isDirectory: true)
        var contextParts: [String] = [
            "reachability-cache-v5", Toolchain.version, String(Toolchain.runtimeABIVersion),
            compilerDigest(request.digests) ?? "",
            toolchain.targetTriple, request.reflection.rawValue,
            String(request.reflectionStrict), String(request.inferApplicationReflection),
            String(request.defaultJDKAdmits), String(describing: request.missingClasses),
            String(hasHostResolverProvider),
            request.jdkHome ?? "", jdkRelease?.javaRuntimeVersion ?? "",
            jdkRelease?.javaVersion ?? "", jdkRelease?.implementor ?? "",
            jdkRelease?.osArch ?? "", jdkRelease?.osName ?? "",
            "libs:\(request.libs.count)",
        ]
        contextParts.append("admits:\(request.admits.count)")
        contextParts += request.admits.map { String(describing: $0) }
        if let home = request.jdkHome {
            contextParts += platformKeyParts(javaHome: home, source: request.platformSource, digests: request.digests)
        }
        // Library classes resolve differently when a pack or library changes,
        // even if the app inputs keep the same bytes.
        for lib in request.libs {
            contextParts.append(contentDigest(of: lib, digests: request.digests) ?? "")
        }
        // The key of each class's members. A summary has those of the classes
        // that its scan looked up, so they are not part of the file's key.
        var tokens: [String: String] = [:]

        if let catalog = lazyCatalog {
            let fingerprints = catalog.indexedFingerprints()
            let locations = catalog.indexedLocations()
            let manifestKey = cacheKey(parts: ["reachability-manifest-v1"] + request.inputs)
            let url = root.appendingPathComponent("manifests", isDirectory: true)
                .appendingPathComponent(manifestKey + ".txt")
            var old = ShapeManifest.load(url) ?? ShapeManifest()
            var updated = ShapeManifest()
            func rootShape(_ name: String) -> String? {
                guard let location = locations[name], !location.entryPath.contains("!") else { return nil }
                guard let file = try? catalog.load(binary: name) else { return nil }
                return reachabilityMemberShape(of: file)
            }
            for name in fingerprints.keys.sorted() {
                let fingerprint = fingerprints[name] ?? ""
                if let previous = old.entries[name], previous.fingerprint == fingerprint {
                    var entry = previous
                    if entry.shape == nil, let shape = rootShape(name) {
                        entry.shape = shape
                    }
                    updated.entries[name] = entry
                    tokens[name] = previous.token
                } else if let previous = old.entries[name] {
                    // The archive entry changed. Only a body edit is a reuse;
                    // parse this class to compare its member shape.
                    var shape: String?
                    do {
                        if let file = try catalog.load(binary: name) {
                            shape = reachabilityMemberShape(of: file)
                        }
                    } catch {}
                    if let shape, let oldShape = previous.shape, oldShape == shape {
                        updated.entries[name] = ManifestEntry(
                            fingerprint: fingerprint, token: previous.token, shape: shape)
                        tokens[name] = previous.token
                    } else {
                        let token = shape.map { "s:" + $0 } ?? ("fp:" + fingerprint)
                        updated.entries[name] = ManifestEntry(
                            fingerprint: fingerprint, token: token, shape: shape)
                        tokens[name] = token
                    }
                } else {
                    // Root application classes are few: remember their member
                    // shapes now so a later rebuild that touches them can tell
                    // a body edit from a structural change even before they
                    // become reachable. Nested library jars are left lazy.
                    let shape = rootShape(name)
                    let token = shape.map { "s:" + $0 } ?? ("fp:" + fingerprint)
                    updated.entries[name] = ManifestEntry(
                        fingerprint: fingerprint, token: token, shape: shape)
                    tokens[name] = token
                }
            }
            old = updated
            self.manifest = old
            self.manifestURL = url
            self.catalog = catalog
            self.manifestInputNames = Set(fingerprints.keys)
            // Eagerly parsed non-jar inputs (for example a class directory
            // next to a jar) have no ZIP fingerprint; hash their shapes.
            for (name, file) in workingClasses where fingerprints[name] == nil
                && !isPlatformClassName(name)
            {
                if old.entries[name] == nil && !name.hasPrefix("java/") && !name.hasPrefix("jdk/") {
                    tokens[name] = reachabilityMemberShape(of: file)
                }
            }
        } else {
            for name in workingClasses.keys.sorted() where !isPlatformClassName(name) {
                if let file = workingClasses[name] {
                    tokens[name] = reachabilityMemberShape(of: file)
                }
            }
            self.manifest = nil
            self.manifestURL = nil
            self.catalog = nil
            self.manifestInputNames = []
        }
        let contextKey = cacheKey(parts: contextParts)
        self.contextKey = contextKey
        let summaryURL = root.appendingPathComponent("summaries", isDirectory: true)
            .appendingPathComponent(contextKey + ".bin")
        let store = ReachabilitySummaryStore(fileURL: summaryURL)
        store.jobs = request.jobs ?? ProcessInfo.processInfo.activeProcessorCount
        let locations = lazyCatalog?.indexedLocations() ?? [:]
        let inputs = request.inputs
        store.classToken = { [tokens] name in
            // A generated class follows from the one that it is made for.
            var base = name[...]
            for prefix in [CallClass.prefix, MemberClass.prefix] where base.hasPrefix(prefix) {
                base = base.dropFirst(prefix.count)
            }
            let binary = String(base)
            // The JDK is part of the file's key.
            let token = tokens[binary] ?? (isPlatformClassName(binary) ? "jdk" : "-")
            // Calls within one archive are followed further than others.
            // An archive is named by which input it is and where in that, so
            // that other paths give the same answer.
            let archive = locations[binary].map { archiveName(of: $0, inputs: inputs) } ?? ""
            return token + " " + archive
        }
        self.store = store
        var identities = locations.mapValues { "\($0.fingerprint) \(archiveName(of: $0, inputs: inputs))" }
        var complete = true
        for (name, file) in workingClasses where identities[name] == nil && !isPlatformClassName(name) {
            if let digest = file.sourceDigest { identities[name] = digest } else { complete = false }
        }
        self.identities = complete ? identities : nil
    }

    /// Persist newly scanned summaries and remember the shapes of classes
    /// loaded during this build (without changing their context tokens).
    func finish(loadedClasses: [String: ClassFile], usage: ObjectCache?) {
        if var manifest {
            var changed = false
            for name in manifest.entries.keys {
                guard let file = loadedClasses[name], manifest.entries[name]?.shape == nil else { continue }
                manifest.entries[name]?.shape = reachabilityMemberShape(of: file)
                changed = true
            }
            if changed || manifestURL != nil {
                let grown = manifest.save(manifestURL!)
                usage?.adjustUsage(by: Int64(grown))
            }
            self.manifest = manifest
        }
        store?.save()
    }

    var summaryStore: ReachabilitySummaryStore? { store }
}
