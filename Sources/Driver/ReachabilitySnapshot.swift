import Analysis
import Cache
import ClassFile
import Foundation

/// Why a search ran although an earlier build kept results.
enum ReachabilityFallback: String, CaseIterable {
    case noEarlierResult = "no earlier result"
    case classesAddedOrRemoved = "classes were added or removed"
    case dependencyChanged = "a class outside the application changed"
    case shapeChanged = "the members, hierarchy or metadata of a class changed"
    case searchChanged = "the roots, hints or options of the search changed"
    case effectsChanged = "what a reached method does to the search changed"
    case unperformed = "an added effect is not performed elsewhere"
    case unsupportedMethod = "a changed method cannot be compared"
    case unreadable = "the earlier result could not be read"
}

/// What the results of earlier searches cost and saved, for `--stats-json`.
struct ReachabilityDeltaMetrics {
    var callsReused = 0
    var methodsReused = 0
    var methodsReanalyzed = 0
    var edgesCompared = 0
    var changedClasses = 0
    var effectsChanged = 0
    /// Actions that an edit added, and the summaries read to find them done.
    var addedActions = 0
    var summariesDecoded = 0
    var newlyReachableClasses = 0
    var newlyReachable = 0
    var newlyUnreachable = 0
    /// What the search waited for, and what ran beside the rest of the build.
    var seconds = 0.0
    var saveSeconds = 0.0
    var bytesRead = 0
    var bytesWritten = 0
    var fallbacks: [ReachabilityFallback: Int] = [:]
    /// The first reason, with what it was about.
    var detail = ""
}

/// The results of the searches of the last build of a program. A search takes
/// its earlier result when it is given what it was given then, and every class
/// of the inputs is what it was, except that methods of the application have
/// other code that does the same to reachability. Any other change runs the
/// search as a whole.
final class ReachabilitySnapshot: @unchecked Sendable {
    private let file: URL
    /// Whose size limit the file counts towards.
    private let usage: ObjectCache?
    private let contextKey: String
    private let identities: [String: String]
    private let application: Set<String>
    /// Nil once written, to let go of the class catalog.
    private var classBytes: ((String) -> Data?)?
    private let earlier: ReachabilitySnapshotContents?
    private var calls: [ReachabilitySnapshotContents.Call] = []
    /// The results of `calls` that have no bytes yet, by their place in it.
    private var unencoded: [Int: ReachabilityResult] = [:]
    private let saving = DispatchGroup()
    /// The classes that differ, with what they were and are, or why none of
    /// the earlier results can be taken. Nil before it is asked.
    private var comparison: Result<[String: (old: ClassFile, new: ClassFile)], Reason>?
    private(set) var metrics = ReachabilityDeltaMetrics()

    private struct Reason: Error {
        let fallback: ReachabilityFallback
        let detail: String
        init(_ fallback: ReachabilityFallback, _ detail: String = "") {
            self.fallback = fallback
            self.detail = detail
        }
    }

    /// Parses classes that `loadClass` is going to be asked for.
    var prepare: (([String]) -> Void)?

    /// `identities` says what each class of the inputs is, and `application`
    /// names those whose method bodies may differ, with `classBytes`.
    init(
        cacheDir: String, contextKey: String, program: [String], identities: [String: String],
        application: Set<String>, usage: ObjectCache?, classBytes: @escaping (String) -> Data?
    ) {
        let started = Date()
        self.contextKey = contextKey
        self.identities = identities
        self.application = application
        self.usage = usage
        self.classBytes = classBytes
        file = URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("reachability", isDirectory: true)
            .appendingPathComponent("snapshots", isDirectory: true)
            .appendingPathComponent(cacheKey(parts: ["reachability-snapshot-v1", contextKey] + program) + ".bin")
        let bytes = Sealed.bytes(of: file)
        metrics.bytesRead = bytes?.count ?? 0
        earlier = bytes.flatMap { ReachabilitySnapshotContents(bytes: $0) }
        metrics.seconds += Date().timeIntervalSince(started)
    }

    /// The result of the next search, if the earlier one holds. `classes` then
    /// gets what that search loaded.
    func reuse(
        key: String, classes: inout [String: ClassFile], loadClass: ClassLoadHook?, loadShell: ClassLoadHook?,
        store: ReachabilitySummaryStore,
        session: ([String: ClassFile], Set<DeadInvoke>) -> ReachabilitySession
    ) -> ReachabilityResult? {
        let started = Date()
        defer { metrics.seconds += Date().timeIntervalSince(started) }
        do {
            let (result, loaded, moved) = try earlierResult(
                key: key, classes: classes, loadClass: loadClass, loadShell: loadShell, store: store,
                session: session)
            classes = loaded
            if moved { unencoded[calls.count] = result }
            calls.append(earlier!.calls[calls.count])
            metrics.callsReused += 1
            metrics.methodsReused += result.methods.count
            return result
        } catch let reason as Reason {
            metrics.fallbacks[reason.fallback, default: 0] += 1
            if metrics.detail.isEmpty { metrics.detail = reason.detail }
            return nil
        } catch {
            metrics.fallbacks[.unreadable, default: 0] += 1
            return nil
        }
    }

    private func earlierResult(
        key: String, classes: [String: ClassFile], loadClass: ClassLoadHook?, loadShell: ClassLoadHook?,
        store: ReachabilitySummaryStore,
        session: ([String: ClassFile], Set<DeadInvoke>) -> ReachabilitySession
    ) throws -> (ReachabilityResult, [String: ClassFile], moved: Bool) {
        var moved = false
        guard let earlier, calls.count < earlier.calls.count else { throw Reason(.noEarlierResult) }
        // The same search loads these, and one that has to run again after an
        // edit loads nearly the same ones, also if the edit changed its roots.
        prepare?(earlier.calls[calls.count].loaded.filter { classes[$0] == nil })
        if comparison == nil { comparison = compare(with: earlier) }
        let changed = try comparison!.get()
        let call = earlier.calls[calls.count]
        guard call.key == key else { throw Reason(.searchChanged) }
        guard var result = decodeReachabilityResult(call.result) else { throw Reason(.unreadable) }
        var loaded = classes
        for name in call.loaded where loaded[name] == nil {
            guard let file = try loadClass?(name) ?? loadShell?(name) else { throw Reason(.unreadable, name) }
            loaded[name] = file
        }
        var old = loaded
        var new = loaded
        for (name, versions) in changed where loaded[name] != nil {
            old[name] = versions.old
            new[name] = versions.new
        }
        let searched = Set(call.searched)
        let read = Set(call.read)
        var additions = AddedReachability()
        var performed: [ReachabilityAction] = []
        for name in changed.keys.sorted() where loaded[name] != nil {
            let methods = result.methods.filter { $0.className == name }
                .sorted { ($0.name, $0.descriptor) < ($1.name, $1.descriptor) }
            func effects(_ file: ClassFile, _ all: [String: ClassFile]) -> ReachabilityEffects {
                reachabilityEffects(
                    of: methods, in: file, classes: all, usesThreadPool: call.usesThreadPool
                ) { session(all, result.deadInvokes) }
            }
            let before = effects(changed[name]!.old, old)
            let after = effects(changed[name]!.new, new)
            metrics.methodsReanalyzed += methods.count
            metrics.edgesCompared += after.count
            if let why = before.unsupported ?? after.unsupported { throw Reason(.unsupportedMethod, "\(name): \(why)") }
            performed += before.performed
            guard additions.add(from: before, to: after, read: read) else {
                metrics.effectsChanged += 1
                throw Reason(.effectsChanged, name)
            }
            guard searched.isDisjoint(with: after.textCalls) else {
                throw Reason(.unsupportedMethod, "\(name): a method looks for a name that is passed through it")
            }
            // The places of `invokedynamic` move with the code around them.
            let sites = result.dynamicSites.filter { $0.className == name }
            guard sites == before.dynamicSites else {
                throw Reason(.unsupportedMethod, "\(name): it has call sites from elsewhere")
            }
            if sites != after.dynamicSites { moved = true }
            result.dynamicSites.subtract(sites)
            result.dynamicSites.formUnion(after.dynamicSites)
        }
        // What the edit added has to be done already: by the old code of a
        // changed class, or else by a method that the search reached.
        metrics.addedActions += additions.count
        additions.performed(performed)
        if !additions.isProven {
            let others = result.methods.filter { changed[$0.className] == nil }
                .sorted { ($0.className, $0.name, $0.descriptor) < ($1.className, $1.name, $1.descriptor) }
            additions.look(
                among: others, usesThreadPool: call.usesThreadPool, session: session(new, result.deadInvokes),
                store: store)
            metrics.summariesDecoded += additions.summariesDecoded
        }
        guard additions.isProven else { throw Reason(.unperformed, changed.keys.sorted().joined(separator: ", ")) }
        return (result, loaded, moved)
    }

    /// The classes of the application that differ, if no other class does and
    /// all that differs in them is the code of methods.
    private func compare(
        with earlier: ReachabilitySnapshotContents
    ) -> Result<[String: (old: ClassFile, new: ClassFile)], Reason> {
        guard Set(earlier.identities.keys) == Set(identities.keys) else {
            let different = Set(earlier.identities.keys).symmetricDifference(identities.keys)
            return .failure(Reason(.classesAddedOrRemoved, different.min() ?? ""))
        }
        var changed: [String: (old: ClassFile, new: ClassFile)] = [:]
        for name in identities.keys.sorted() where identities[name] != earlier.identities[name] {
            guard application.contains(name), let before = earlier.classes[name], let after = classBytes?(name)
            else { return .failure(Reason(.dependencyChanged, name)) }
            guard let old = try? withoutDeadBranches(ClassFile.parse(before, source: name)),
                let new = try? withoutDeadBranches(ClassFile.parse(after, source: name))
            else { return .failure(Reason(.unreadable, name)) }
            guard ModuleObjectIndex.metadataDigest(old, ofSearch: true)
                == ModuleObjectIndex.metadataDigest(new, ofSearch: true),
                reachabilityMemberShape(of: old) == reachabilityMemberShape(of: new)
            else { return .failure(Reason(.shapeChanged, name)) }
            changed[name] = (old, new)
        }
        metrics.changedClasses = changed.count
        return .success(changed)
    }

    /// Keep the result of a search that ran. `added` are the classes that it
    /// loaded.
    func record(
        key: String, result: ReachabilityResult, added: [String], searched: Set<String>, read: Set<String>,
        usesThreadPool: Bool
    ) {
        unencoded[calls.count] = result
        calls.append(.init(
            key: key, loaded: added.sorted(), searched: searched.sorted(), read: read.sorted(),
            usesThreadPool: usesThreadPool, result: []))
    }

    /// Write what `reuse` and `record` kept, beside the rest of the build.
    /// `finishedMetrics` waits for it.
    /// No search runs after this. What they needed holds every parsed class, so
    /// it goes now, and the rest once it is written.
    func save() {
        prepare = nil
        comparison = nil
        DispatchQueue.global(qos: .userInitiated).async(group: saving) {
            self.write()
            self.classBytes = nil
            self.calls = []
            self.unencoded = [:]
        }
    }

    func finishedMetrics() -> ReachabilityDeltaMetrics {
        saving.wait()
        return metrics
    }

    private func write() {
        let started = Date()
        defer { metrics.saveSeconds = Date().timeIntervalSince(started) }
        for (index, result) in unencoded.sorted(by: { $0.key < $1.key }) {
            // A search that ran in place of an earlier one says what it changed.
            if calls[index].result.isEmpty, let earlier, index < earlier.calls.count,
                let before = decodeReachabilityResult(earlier.calls[index].result)
            {
                metrics.newlyReachable += result.methods.subtracting(before.methods).count
                metrics.newlyReachableClasses += result.classes.subtracting(before.classes).count
                metrics.newlyUnreachable += before.methods.subtracting(result.methods).count
            }
            calls[index].result = encodeReachabilityResult(result)
        }
        var contents = ReachabilitySnapshotContents(identities: identities, calls: calls)
        for name in application where identities[name] != nil {
            if identities[name] == earlier?.identities[name], let data = earlier?.classes[name] {
                contents.classes[name] = data
            } else if let data = classBytes?(name) {
                contents.classes[name] = data
            }
        }
        guard contents != earlier else {
            // Pruning removes what was not used for the longest time.
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return
        }
        let sealed = Sealed.seal(contents.encoded())
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let grown = try Sealed.replace(file, with: sealed)
            usage?.adjustUsage(by: Int64(grown))
            metrics.bytesWritten = sealed.count
        } catch {
            // Without it the next build searches as a whole.
        }
    }
}
