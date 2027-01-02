import ClassFile
import Foundation

/// How the resource image treats resources of the inputs.
public enum ResourceMode: String, Sendable, CaseIterable {
    /// Preserve the existing resource behavior and storage layout.
    case compatible
    /// Explicit opt-in closed-world resource selection and compact storage.
    case compact
}

/// A root-level retention decision, for diagnostics and cache/measurement
/// reports.
struct ResourceRootDecision: Sendable, Equatable {
    let root: String
    let kind: String
    let reason: String
    var selected = 0
    var omitted = 0
    var archiveBytes = 0

    var jsonObject: [String: Any] {
        [
            "root": root, "kind": kind, "reason": reason,
            "selected_entries": selected, "omitted_entries": omitted,
            "archive_bytes_retained": archiveBytes,
        ]
    }
}

/// What selection decided before payloads are stored in the image.
struct ResourceSelectionReport: Sendable {
    var mode: ResourceMode = .compatible
    var selectedEntries = 0
    var omittedEntries = 0
    var roots: [ResourceRootDecision] = []
    var conservativeFallbacks = 0
    var fallbackReasons: [String: Int] = [:]
    var payloadBytes = 0
    var deduplicatedBytes = 0
    var compressedBytesSaved = 0
    var compressedEntries = 0

    var fullArchiveRoots: Int { roots.filter { $0.kind == "full-archive" }.count }
    var virtualRoots: Int { roots.filter { $0.kind == "compact-root" }.count }
    var retainedArchiveBytes: Int { roots.reduce(0) { $0 + $1.archiveBytes } }

    func jsonObject() -> [String: Any] {
        [
            "mode": mode.rawValue,
            "selected_entries": selectedEntries,
            "omitted_entries": omittedEntries,
            "full_archive_roots": fullArchiveRoots,
            "virtual_logical_roots": virtualRoots,
            "raw_archive_bytes_retained": retainedArchiveBytes,
            "image_payload_bytes": payloadBytes,
            "deduplicated_bytes": deduplicatedBytes,
            "compressed_bytes_saved": compressedBytesSaved,
            "compressed_entries": compressedEntries,
            "conservative_fallbacks": conservativeFallbacks,
            "fallback_reasons": fallbackReasons,
            "roots": roots.map(\.jsonObject),
        ]
    }
}

struct ResourceSelectionResult {
    let resources: [Resource]
    let report: ResourceSelectionReport
}

/// Whether a metadata resource pattern matches a logical resource path.
/// Supports `*` and `?` within a path component and `**` across components.
/// A pattern without wildcards is an exact resource path, including a
/// directory entry; use `dir/**` to include the files below a directory.
func resourcePatternMatches(_ pattern: String, _ name: String) -> Bool {
    var pattern = pattern
    while pattern.hasPrefix("/") { pattern.removeFirst() }
    let name = name.hasPrefix("/") ? String(name.dropFirst()) : name
    if pattern == "**" { return true }
    if pattern.isEmpty || pattern == "/" { return name.isEmpty }
    if !pattern.contains("*") && !pattern.contains("?") {
        return name == pattern
    }
    let p = Array(pattern)
    let n = Array(name)
    var memo: [Int: [Int: Bool]] = [:]

    func match(_ pi: Int, _ ni: Int) -> Bool {
        if let saved = memo[pi]?[ni] { return saved }
        var result = false
        if pi == p.count {
            result = ni == n.count
        } else if p[pi] == "*" {
            if pi + 1 < p.count && p[pi + 1] == "*" {
                // ** matches zero or more characters, including '/'.
                var next = pi + 2
                while next < p.count && p[next] == "*" { next += 1 }
                if match(next, ni) {
                    result = true
                } else if ni < n.count, match(pi, ni + 1) {
                    result = true
                }
            } else {
                if match(pi + 1, ni) {
                    result = true
                } else if ni < n.count, n[ni] != "/", match(pi, ni + 1) {
                    result = true
                }
            }
        } else if p[pi] == "?" {
            if ni < n.count, n[ni] != "/" { result = match(pi + 1, ni + 1) }
        } else if ni < n.count, p[pi] == n[ni] {
            result = match(pi + 1, ni + 1)
        }
        memo[pi, default: [:]][ni] = result
        return result
    }
    return match(0, 0)
}

/// Resources that a framework or the runtime may read without a metadata
/// pattern naming them. They are small and keep service loading, manifests,
/// configuration, web resources and legal notices available in compact mode.
private let requiredResourcePatterns: [String] = [
    "META-INF/MANIFEST.MF", "META-INF/services/**", "META-INF/native-image/**",
    "META-INF/spring/**", "META-INF/spring.*", "META-INF/spring-configuration-metadata.json",
    "META-INF/additional-spring-configuration-metadata.json",
    "META-INF/spring-autoconfigure-metadata.properties",
    "META-INF/resources/**", "META-INF/versions/**",
    "META-INF/LICENSE*", "META-INF/NOTICE*", "META-INF/COPYRIGHT*", "META-INF/DEPENDENCIES",
    "LICENSE*", "LICENCE*", "NOTICE*", "COPYRIGHT*", "COPYING*",
    // XML schemas and DTDs are looked up by name from libraries such as
    // Hibernate, JAXB and Servlet containers rather than named by metadata.
    "*.dtd", "**/*.dtd", "*.xsd", "**/*.xsd",
    "ValidationMessages*.properties", "**/ValidationMessages*.properties",
    "*.i18n.properties", "**/*.i18n.properties",
    "META-INF/*.xml", "META-INF/**/*.xml",
    "logback*.xml", "log4j*.xml", "log4j2*.properties",
]

private func requiredResource(_ name: String) -> Bool {
    if requiredResourcePatterns.contains(where: { resourcePatternMatches($0, name) }) { return true }
    let parts = name.split(separator: "/")
    guard let last = parts.last else { return false }
    let upper = last.uppercased()
    if upper.hasPrefix("LICENSE") || upper.hasPrefix("LICENCE") || upper.hasPrefix("NOTICE")
        || upper.hasPrefix("COPYRIGHT") || upper.hasPrefix("COPYING")
    {
        return true
    }
    return false
}

private func archiveIsSigned(children: [Resource]) -> Bool {
    for child in children {
        let name = child.name
        guard name.hasPrefix("META-INF/") else { continue }
        let upper = name.uppercased()
        if upper.hasSuffix(".SF") || upper.hasSuffix(".RSA") || upper.hasSuffix(".DSA")
            || upper.hasSuffix(".EC") || upper.hasPrefix("META-INF/SIG-")
        {
            return true
        }
    }
    return false
}

/// Applies the compatible or compact retention policy to the resources that
/// discovery returned. Compatible mode returns them unchanged.
func selectResources(
    _ resources: [Resource], mode: ResourceMode, patterns: [String],
    applicationRoots: Set<String>
) -> ResourceSelectionResult {
    if mode == .compatible {
        var report = ResourceSelectionReport(mode: mode)
        report.selectedEntries = resources.count
        return ResourceSelectionResult(resources: resources, report: report)
    }

    // With no bounded requirements at all, keep everything. Compact mode is
    // explicit, but an empty requirement set does not prove any root eligible.
    if patterns.isEmpty {
        var report = ResourceSelectionReport(mode: mode)
        report.selectedEntries = resources.count
        report.conservativeFallbacks = 1
        report.fallbackReasons["no resource requirements; retained all entries"] = 1
        let roots = Set(resources.map(\.root))
        report.roots = roots.sorted().map {
            ResourceRootDecision(
                root: $0, kind: "complete-root",
                reason: "no bounded resource requirements")
        }
        return ResourceSelectionResult(resources: resources, report: report)
    }

    let normalizedPatterns = patterns.map { pattern -> String in
        var value = pattern
        while value.hasPrefix("/") { value.removeFirst() }
        return value
    }

    // Group children by root once.
    var byRoot: [String: [Resource]] = [:]
    for resource in resources {
        byRoot[resource.root, default: []].append(resource)
    }

    var decisions: [String: ResourceRootDecision] = [:]
    var kept = Set<Int>()
    let indexed = Array(resources.enumerated())

    func keep(_ index: Int) { kept.insert(index) }

    // Whole-root decisions for archive roots first.
    for (index, resource) in indexed where resource.isArchive {
        let containerPath = resource.root.isEmpty ? resource.name : resource.root + "/" + resource.name
        let childRoot = containerPath
        let children = byRoot[childRoot] ?? []
        let explicitlyIncluded = normalizedPatterns.contains {
            resourcePatternMatches($0, containerPath)
                || resourcePatternMatches($0, resource.name)
        }
        let signed = archiveIsSigned(children: children)
        if signed {
            decisions[childRoot] = ResourceRootDecision(
                root: childRoot, kind: "full-archive",
                reason: "signed archive requires original bytes", archiveBytes: resource.data?.count ?? 0)
            keep(index)
        } else if explicitlyIncluded {
            decisions[childRoot] = ResourceRootDecision(
                root: childRoot, kind: "full-archive",
                reason: "explicitly included whole-root override", archiveBytes: resource.data?.count ?? 0)
            keep(index)
        } else {
            decisions[childRoot] = ResourceRootDecision(
                root: childRoot, kind: "compact-root",
                reason: "logical entries selected; original archive structure not required")
        }
    }

    // Entry selection.
    for (index, resource) in indexed {
        let root = resource.root
        // Compact mode reports a normal missing resource for class bytes it
        // does not retain instead of preserving the compatible-mode sentinel.
        if resource.data == nil && resource.name.hasSuffix(".class") { continue }
        if resource.isArchive {
            let containerPath = root.isEmpty ? resource.name : root + "/" + resource.name
            if let parent = decisions[root], parent.kind == "full-archive" || parent.kind == "complete-root" {
                // A nested archive inside a root that is retained whole must
                // stay whole too, including its child namespace.
                decisions[containerPath] = ResourceRootDecision(
                    root: containerPath, kind: parent.kind, reason: parent.reason,
                    archiveBytes: resource.data?.count ?? 0)
                keep(index)
                continue
            }
            if let decision = decisions[containerPath], decision.kind == "full-archive" {
                keep(index)
                continue
            }
            if let decision = decisions[containerPath], decision.kind == "compact-root" {
                // Omitted in compact mode unless retained as whole-root above.
                continue
            }
            if applicationRoots.contains(root) { keep(index); continue }
            // An archive nested in a non-application root that is not itself a
            // classified member archive is conservatively retained.
            let parentRoot = root
            if decisions[parentRoot] == nil {
                let decision = ResourceRootDecision(
                    root: parentRoot, kind: "complete-root",
                    reason: "unclassified archive root retained conservatively",
                    archiveBytes: resource.data?.count ?? 0)
                decisions[parentRoot] = decision
            }
            keep(index)
            continue
        }

        // A container's own membership is handled by its root decision.
        // A resource whose root is a compact archive root:
        if let decision = decisions[root] {
            switch decision.kind {
            case "full-archive", "complete-root":
                keep(index)
            case "compact-root":
                if resource.data == nil {
                    // Directory entries are retained for enumeration and stat.
                    keep(index)
                    continue
                }
                let selected = resource.name.isEmpty
                    || requiredResource(resource.name)
                    || normalizedPatterns.contains { resourcePatternMatches($0, resource.name) }
                if selected {
                    keep(index)
                }
            default:
                keep(index)
            }
            continue
        }

        if applicationRoots.contains(root) {
            keep(index)
            continue
        }

        // Root not classified as an archive member (for example a JDK module
        // root): retain it conservatively.
        let decision = decisions[root] ?? ResourceRootDecision(
            root: root, kind: "complete-root", reason: "runtime or unclassified root retained")
        decisions[root] = decision
        keep(index)
    }

    // Count and build the report deterministically.
    var selectedCounts: [String: Int] = [:]
    var omittedCounts: [String: Int] = [:]
    var selectedResources: [Resource] = []
    for (index, resource) in indexed {
        if kept.contains(index) {
            selectedResources.append(resource)
            selectedCounts[resource.root, default: 0] += 1
        } else {
            omittedCounts[resource.root, default: 0] += 1
        }
    }

    // Ensure roots with only omitted entries have a decision too.
    for root in Set(byRoot.keys) where decisions[root] == nil {
        decisions[root] = ResourceRootDecision(
            root: root, kind: "complete-root",
            reason: applicationRoots.contains(root)
                ? "application root preserves all entries" : "unclassified root retained")
    }
    for root in decisions.keys {
        guard var decision = decisions[root] else { continue }
        // For archive child roots report counts for the child entries.
        decision.selected = selectedCounts[root] ?? 0
        decision.omitted = omittedCounts[root] ?? 0
        decisions[root] = decision
    }

    var report = ResourceSelectionReport(mode: mode)
    report.roots = decisions.keys.sorted().compactMap { decisions[$0] }
    report.selectedEntries = selectedResources.count
    report.omittedEntries = resources.count - selectedResources.count
    report.conservativeFallbacks = report.roots.filter {
        $0.reason.contains("conservatively") || $0.reason.contains("no bounded")
    }.count
    report.fallbackReasons = Dictionary(
        grouping: report.roots.filter { $0.kind == "complete-root" || $0.kind == "full-archive" },
        by: \.reason
    ).mapValues(\.count)
    return ResourceSelectionResult(resources: selectedResources, report: report)
}
