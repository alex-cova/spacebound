import Analysis
import ClassFile
import Codegen
import Foundation
import BuildSupport

/// One JMOD's method inventory. Counts always cover the whole module.
/// `compiled`, `blocked`, and `notAttempted` partition `concrete`.
/// A module that was not probed has `compiled == 0`, `blocked == 0`, and
/// `notAttempted == concrete` — that is not the same as "nothing is blocked".
struct InventoryModule: Encodable {
    var name: String
    var classes: Int
    var unparsedClasses: Int
    var methodsTotal: Int
    var abstract: Int
    var nativeBound: Int
    var nativeUnbound: Int
    var runtimeHook: Int
    var concrete: Int
    var compiled: Int
    var blocked: Int
    var notAttempted: Int
    var probed: Bool
}

struct InventoryBlockerGroup: Encodable {
    var blocker: String
    var count: Int
    var example: String
    var exampleMessage: String
}

struct InventoryBlockedMethod: Encodable {
    var module: String
    var className: String
    var name: String
    var descriptor: String
    var offset: Int?
    var blocker: String
    var message: String
}

/// How a default build gets a class.
enum InventoryAdmission: String, Encodable {
    /// In the slice that every default build loads.
    case always
    /// Loaded when reachable code first names it.
    case onDemand = "on_demand"
    /// Its methods are implemented in the C runtime, not compiled.
    case runtime
    /// Named by no catalog: code that needs it does not build.
    case notAdmitted = "not_admitted"
    /// Deliberately left out of the catalog: a withheld package, or a nested
    /// class of a class whose body the runtime replaces.
    case withheld
}

/// One class of a probed module. The method lists are complete: together with
/// `compiled` they hold every method that the class file declares.
struct InventoryClass: Encodable {
    var module: String
    var name: String
    var admission: InventoryAdmission
    var compiled: [String] = []
    var blocked: [String] = []
    var runtimeHook: [String] = []
    var nativeBound: [String] = []
    var nativeUnbound: [String] = []
    var abstract: [String] = []
    /// Those of `runtimeHook` and `nativeBound` that end the program when they
    /// are called, because they exist by name only.
    var stops: [String] = []
    /// Members that are not public API: private/package helpers, and the
    /// synthetic bridges javac adds. A runtime-owned class replaces these too.
    var nonApi: [String] = []
    /// Why a `withheld` class is left out of the catalog.
    var withheldReason: String? = nil
}

/// The admission of a class with these runtime methods, by the catalogs that
/// a default build uses.
func inventoryAdmission(_ name: String, hasRuntimeMethods: Bool) -> InventoryAdmission {
    if isRuntimeOwnedClass(name) { return .runtime }
    if defaultBuildJDKAdmits.contains(name) { return .always }
    if !onDemandModules(of: name).isEmpty { return .onDemand }
    if withheldPolicyReason(for: name) != nil || isNestedOfRuntimeClass(name) { return .withheld }
    return hasRuntimeMethods ? .runtime : .notAdmitted
}

struct InventoryIdentity: Encodable {
    var implementor: String
    var implementorVersion: String
    var javaRuntimeVersion: String
    var javaVersion: String
    var osArch: String
    var osName: String
    var source: String
    var javaHome: String
}

struct InventoryReport: Encodable {
    var openjdk: InventoryIdentity
    var target: String
    var runtimeABI: Int
    var spacebound: String
    var probe: Bool
    var probedModules: [String]
    var modules: [InventoryModule]
    var totals: InventoryModule
    var blockerGroups: [InventoryBlockerGroup]
    var blockedMethods: [InventoryBlockedMethod]
    /// Every class of the probed modules.
    var classes: [InventoryClass]
}

/// Inputs for `spacebound jdk-inventory`.
public struct InventoryRequest: Sendable {
    public var jdkHome: String
    public var statsJson: String?
    /// Modules whose concrete methods are codegen-probed. Empty with
    /// `probe == true` probes every module. Classification always covers
    /// every JMOD, whether or not it is probed.
    public var modules: [String]
    public var probe: Bool
    public var clang: String?
    /// The runtime directory, whose `classes` are the methods that replace
    /// or add to a JDK class in a default build.
    public var runtimeDir: String?
    public var platformSource: PlatformSource

    public init(
        jdkHome: String, statsJson: String? = nil, modules: [String] = [],
        probe: Bool = false, clang: String? = nil, runtimeDir: String? = nil,
        platformSource: PlatformSource = .auto
    ) {
        self.jdkHome = jdkHome
        self.statsJson = statsJson
        self.modules = modules
        self.probe = probe
        self.clang = clang
        self.runtimeDir = runtimeDir
        self.platformSource = platformSource
    }
}

/// Classes of `runtime/classes`: replacements of JDK classes and the
/// `<Class>Methods` classes that add methods to runtime-owned ones.
private func loadRuntimeOverlay(directory: String) -> [String: ClassFile] {
    let root = URL(fileURLWithPath: directory).appendingPathComponent("classes")
    guard let enumerator = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
    ) else { return [:] }
    var out: [String: ClassFile] = [:]
    for case let url as URL in enumerator where url.pathExtension == "class" {
        // The `<Class>Methods` additions supply methods the runtime-owned
        // class lacks. `Perf` is a small public replacement whose callers only
        // use its methods and static singleton.
        let simple = url.deletingPathExtension().lastPathComponent
        let stableReplacement = simple == "Perf" && url.path.contains("/jdk/internal/perf/")
        guard simple.hasSuffix("Methods") || stableReplacement else { continue }
        guard let data = try? Data(contentsOf: url),
            let parsed = try? withoutDeadBranches(ClassFile.parse(data, source: url.path))
        else { continue }
        out[parsed.thisClass] = parsed
    }
    return out
}

private struct ClassifiedMethod {
    var module: String
    var className: String
    var name: String
    var descriptor: String
    var kind: Kind
    enum Kind {
        case abstract
        case nativeBound
        case nativeUnbound
        case runtimeHook
        case concrete
    }
}

/// Group recurring diagnostics so one compiler or runtime fix is visible.
/// Class-literal and non-concat `invokedynamic` failures collapse to one
/// group each. An unloaded-class failure keeps the class name, because
/// admitting that class is the fix.
func inventoryBlockerGroup(_ message: String) -> String {
    if message.hasPrefix("class literals need reflection") {
        return "class literals need reflection (unsupported)"
    }
    if message.hasPrefix("only StringConcatFactory")
        || message.hasPrefix("unsupported invokedynamic bootstrap")
    {
        return "unsupported invokedynamic bootstrap"
    }
    return message
}

public func runJDKInventory(_ request: InventoryRequest) throws {
    let started = Date()
    let home = URL(fileURLWithPath: request.jdkHome).resolvingSymlinksInPath().path
    let release = try readJDKRelease(javaHome: home)
    let reportToolchain = try probeBuildToolchain(explicitClangPath: request.clang)
    let platform = try openJDKPlatform(javaHome: home, source: request.platformSource)
    let modules: [String]
    do {
        modules = try platform.modules().map(\.name)
    } catch {
        throw BuildError.io(String(describing: error))
    }

    let selected = Set(request.modules)
    if !selected.isEmpty {
        let known = Set(modules)
        let missing = selected.subtracting(known).sorted()
        if !missing.isEmpty {
            throw BuildError.io(
                "spacebound: --module not in this JDK: \(missing.joined(separator: ", "))")
        }
    }
    let probeAll = request.probe && selected.isEmpty
    func shouldProbe(_ name: String) -> Bool {
        request.probe && (probeAll || selected.contains(name))
    }

    var rows: [InventoryModule] = []
    var kept: [String: ClassFile] = [:]
    var concrete: [ClassifiedMethod] = []
    var probedClassNames = Set<String>()
    var classRows: [String: InventoryClass] = [:]

    for module in modules {
        var classes = 0
        var unparsed = 0
        var abstract = 0
        var nativeBound = 0
        var nativeUnbound = 0
        var runtimeHook = 0
        var concreteCount = 0
        do {
            for name in try platform.classNames(in: module) {
                guard let data = try platform.readClass(name, in: module) else { continue }
                classes += 1
                let parsed: ClassFile
                do {
                    parsed = try ClassFile.parse(data, source: "classes/\(name).class")
                } catch {
                    unparsed += 1
                    continue
                }
                let keep = request.probe
                if keep {
                    kept[parsed.thisClass] = parsed
                }
                if shouldProbe(module) {
                    probedClassNames.insert(parsed.thisClass)
                }
                var row = InventoryClass(module: module, name: parsed.thisClass, admission: .notAdmitted)
                for method in parsed.methods {
                    let member = method.name + method.descriptor
                    if method.accessFlags & 0x0001 == 0 || method.accessFlags & 0x1000 != 0 {
                        row.nonApi.append(member)
                    }
                    let isStatic = method.accessFlags & 0x0008 != 0
                    let intrinsic = isIntrinsic(
                        owner: parsed.thisClass, name: method.name,
                        descriptor: method.descriptor, isStatic: isStatic)
                    if method.accessFlags & 0x0100 != 0 {
                        if intrinsic {
                            nativeBound += 1
                            row.nativeBound.append(member)
                        } else {
                            nativeUnbound += 1
                            row.nativeUnbound.append(member)
                        }
                    } else if method.code == nil || method.accessFlags & 0x0400 != 0 {
                        abstract += 1
                        row.abstract.append(member)
                    } else if intrinsic {
                        runtimeHook += 1
                        row.runtimeHook.append(member)
                    } else {
                        concreteCount += 1
                        if shouldProbe(module) {
                            concrete.append(ClassifiedMethod(
                                module: module, className: parsed.thisClass,
                                name: method.name, descriptor: method.descriptor,
                                kind: .concrete))
                        }
                    }
                }
                if shouldProbe(module) {
                    row.admission = inventoryAdmission(
                        parsed.thisClass, hasRuntimeMethods: !row.runtimeHook.isEmpty || !row.nativeBound.isEmpty)
                    if row.admission == .withheld {
                        row.withheldReason = withheldPolicyReason(for: parsed.thisClass)
                            ?? "the runtime replaces the class and its internals"
                    }
                    classRows[parsed.thisClass] = row
                }
            }
        } catch let error as JmodError {
            throw BuildError.io(error.description)
        } catch let error as PlatformError {
            throw BuildError.io(error.description)
        }
        let methodsTotal = abstract + nativeBound + nativeUnbound + runtimeHook + concreteCount
        let probing = shouldProbe(module)
        rows.append(InventoryModule(
            name: module, classes: classes, unparsedClasses: unparsed,
            methodsTotal: methodsTotal, abstract: abstract,
            nativeBound: nativeBound, nativeUnbound: nativeUnbound,
            runtimeHook: runtimeHook, concrete: concreteCount,
            compiled: 0, blocked: 0,
            notAttempted: probing ? 0 : concreteCount,
            probed: probing))
    }

    var blocked: [InventoryBlockedMethod] = []
    var compiledByModule: [String: Int] = [:]
    if request.probe {
        writeStandardError(
            "spacebound: probing \(concrete.count) concrete methods "
                + "(\(probedClassNames.count) classes)\n")
        // A default build resolves calls against the runtime's replacements
        // and its `<Class>Methods` additions, not only the JMOD bytes.
        let overlay = request.runtimeDir.map(loadRuntimeOverlay(directory:)) ?? [:]
        let probeClasses = kept.merging(overlay) { _, runtime in runtime }
        let hierarchy = ClassHierarchy(classes: probeClasses)
        var clinits = Set<String>()
        for (name, classFile) in probeClasses where classFile.methods.contains(where: {
            $0.name == "<clinit>" && $0.descriptor == "()V" && $0.code != nil
        }) {
            clinits.insert(name)
        }
        let slots = vtableSlots(classes: probeClasses)
        let context = CodegenContext(
            hierarchy: hierarchy, clinits: clinits,
            targetTriple: reportToolchain.targetTriple, vtableSlots: slots)
        for (index, ref) in concrete.enumerated() {
            if index > 0, index % 2000 == 0 {
                writeStandardError("spacebound: probed \(index)/\(concrete.count)\n")
            }
            guard let classFile = kept[ref.className],
                let method = classFile.methods.first(where: {
                    $0.name == ref.name && $0.descriptor == ref.descriptor && $0.code != nil
                })
            else {
                blocked.append(InventoryBlockedMethod(
                    module: ref.module, className: ref.className, name: ref.name,
                    descriptor: ref.descriptor, offset: nil,
                    blocker: "no implementation to compile",
                    message: "no implementation to compile"))
                continue
            }
            let diagnostic: UnsupportedDiagnostic?
            do {
                let analysis = try analyzeMethod(classFile, method, hierarchy: hierarchy)
                diagnostic = firstCodegenDiagnostic(
                    classFile, method: method, analysis: analysis, context: context)
            } catch let error as UnsupportedDiagnostic {
                diagnostic = error
            } catch {
                diagnostic = UnsupportedDiagnostic(
                    context: MethodContext(
                        className: ref.className, methodName: ref.name,
                        descriptor: ref.descriptor),
                    offset: nil, message: "analysis failed: \(error)")
            }
            if let diagnostic {
                let message = diagnostic.message
                blocked.append(InventoryBlockedMethod(
                    module: ref.module, className: ref.className, name: ref.name,
                    descriptor: ref.descriptor, offset: diagnostic.offset,
                    blocker: inventoryBlockerGroup(message), message: message))
            } else {
                compiledByModule[ref.module, default: 0] += 1
                classRows[ref.className]?.compiled.append(ref.name + ref.descriptor)
            }
        }
        for name in classRows.keys.sorted() {
            guard let row = classRows[name], let classFile = kept[name] else { continue }
            let provided = Set(row.runtimeHook + row.nativeBound)
            let methods = classFile.methods.filter { provided.contains($0.name + $0.descriptor) }
            guard !methods.isEmpty,
                let calls = try? CallClass.make(calling: methods, reading: [], of: classFile)
            else { continue }
            for method in methods {
                let caller = CallClass.method(calling: method, of: name)
                var stops = false
                guard let call = calls.methods.first(where: { $0.name == caller.name && $0.descriptor == caller.descriptor }),
                    let analysis = try? analyzeMethod(calls, call, hierarchy: hierarchy)
                else { continue }
                _ = codegenProbe(calls, method: call, analysis: analysis, context: context, stops: &stops)
                if stops { classRows[name]?.stops.append(method.name + method.descriptor) }
            }
        }
        for item in blocked { classRows[item.className]?.blocked.append(item.name + item.descriptor) }
        var blockedByModule: [String: Int] = [:]
        for item in blocked {
            blockedByModule[item.module, default: 0] += 1
        }
        for i in rows.indices where rows[i].probed {
            let name = rows[i].name
            let compiledCount = compiledByModule[name, default: 0]
            let blockedCount = blockedByModule[name, default: 0]
            rows[i].compiled = compiledCount
            rows[i].blocked = blockedCount
            rows[i].notAttempted = rows[i].concrete - compiledCount - blockedCount
        }
    }

    var groups: [String: (count: Int, example: String, message: String)] = [:]
    for item in blocked {
        let example = item.offset.map {
            "\(item.className).\(item.name)\(item.descriptor) @\($0)"
        } ?? "\(item.className).\(item.name)\(item.descriptor)"
        var entry = groups[item.blocker] ?? (0, example, item.message)
        entry.count += 1
        if entry.count == 1 {
            entry.example = example
            entry.message = item.message
        }
        groups[item.blocker] = entry
    }
    let blockerGroups = groups.map { key, value in
        InventoryBlockerGroup(
            blocker: key, count: value.count, example: value.example,
            exampleMessage: value.message)
    }.sorted { lhs, rhs in
        if lhs.count != rhs.count { return lhs.count > rhs.count }
        return lhs.blocker < rhs.blocker
    }

    func add(_ modules: [InventoryModule]) -> InventoryModule {
        InventoryModule(
            name: "TOTAL",
            classes: modules.reduce(0) { $0 + $1.classes },
            unparsedClasses: modules.reduce(0) { $0 + $1.unparsedClasses },
            methodsTotal: modules.reduce(0) { $0 + $1.methodsTotal },
            abstract: modules.reduce(0) { $0 + $1.abstract },
            nativeBound: modules.reduce(0) { $0 + $1.nativeBound },
            nativeUnbound: modules.reduce(0) { $0 + $1.nativeUnbound },
            runtimeHook: modules.reduce(0) { $0 + $1.runtimeHook },
            concrete: modules.reduce(0) { $0 + $1.concrete },
            compiled: modules.reduce(0) { $0 + $1.compiled },
            blocked: modules.reduce(0) { $0 + $1.blocked },
            notAttempted: modules.reduce(0) { $0 + $1.notAttempted },
            probed: modules.contains { $0.probed })
    }
    let totals = add(rows)
    let probedNames = rows.filter(\.probed).map(\.name)
    let report = InventoryReport(
        openjdk: InventoryIdentity(
            implementor: release.implementor,
            implementorVersion: release.implementorVersion,
            javaRuntimeVersion: release.javaRuntimeVersion,
            javaVersion: release.javaVersion,
            osArch: release.osArch, osName: release.osName,
            source: release.source, javaHome: home),
        target: reportToolchain.targetTriple,
        runtimeABI: Toolchain.runtimeABIVersion,
        spacebound: Toolchain.version,
        probe: request.probe,
        probedModules: probedNames,
        modules: rows,
        totals: totals,
        blockerGroups: blockerGroups,
        blockedMethods: blocked.sorted {
            if $0.module != $1.module { return $0.module < $1.module }
            if $0.className != $1.className { return $0.className < $1.className }
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.descriptor < $1.descriptor
        },
        classes: classRows.values.sorted { ($0.module, $0.name) < ($1.module, $1.name) })

    printInventory(report, seconds: Date().timeIntervalSince(started))
    if let path = request.statsJson {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let url = URL(fileURLWithPath: path)
        do {
            try encoder.encode(report).write(to: url, options: .atomic)
        } catch {
            throw BuildError.io("spacebound: cannot write \(path): \(error)")
        }
    }
}

private func inventoryCell(_ text: String, width: Int, alignRight: Bool) -> String {
    if text.count >= width { return text }
    let pad = String(repeating: " ", count: width - text.count)
    return alignRight ? pad + text : text + pad
}

private func printInventory(_ report: InventoryReport, seconds: TimeInterval) {
    let jdk = report.openjdk
    print("OpenJDK: \(jdk.javaRuntimeVersion) (\(jdk.implementor))")
    print("implementor_version: \(jdk.implementorVersion)")
    print("java_version: \(jdk.javaVersion)")
    print("source: \(jdk.source)")
    print("os: \(jdk.osName) \(jdk.osArch)")
    print("java_home: \(jdk.javaHome)")
    print("target: \(report.target)")
    print("runtime ABI: \(report.runtimeABI)")
    print("spacebound: \(report.spacebound)")
    if report.probe {
        print("probe: \(report.probedModules.count) module(s)")
    } else {
        print("probe: not attempted (pass --probe to compile concrete methods; not_attempted is not zero blocked)")
    }
    print("")
    let columns: [(String, Int, Bool)] = [
        ("module", 28, false), ("classes", 8, true), ("methods", 8, true),
        ("abstract", 8, true), ("nat_bind", 8, true), ("nat_unb", 8, true),
        ("hook", 8, true), ("concrete", 8, true), ("compiled", 8, true),
        ("blocked", 8, true), ("not_att", 8, true),
    ]
    print(columns.map { inventoryCell($0.0, width: $0.1, alignRight: $0.2) }.joined(separator: " "))
    for row in report.modules + [report.totals] {
        let values = [
            row.name, String(row.classes), String(row.methodsTotal), String(row.abstract),
            String(row.nativeBound), String(row.nativeUnbound), String(row.runtimeHook),
            String(row.concrete), String(row.compiled), String(row.blocked),
            String(row.notAttempted),
        ]
        print(zip(values, columns).map { inventoryCell($0.0, width: $0.1.1, alignRight: $0.1.2) }
            .joined(separator: " "))
    }
    let unparsed = report.totals.unparsedClasses
    if unparsed > 0 {
        print("unparsed classes: \(unparsed)")
    }
    print(String(format: "elapsed: %.3fs", seconds))
    if report.probe {
        print("")
        print("blocker groups: \(report.blockerGroups.count)")
        let shown = report.blockerGroups.prefix(40)
        for group in shown {
            print("  \(group.count)\t\(group.blocker)")
            print("    e.g. \(group.example)")
        }
        if report.blockerGroups.count > shown.count {
            print("  … \(report.blockerGroups.count - shown.count) more groups in --stats-json")
        }
    }
}
