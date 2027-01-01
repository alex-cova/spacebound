import Analysis
import Cache
import ClassFile
import Foundation
import BuildSupport

/// Derived codegen layout that depends only on class structure and hierarchy:
/// global vtable slots, compact shared numbers and enum classes.
struct LayoutCacheData: Sendable {
    var slots: [(name: String, descriptor: String)]
    var sharedSlots: [String: Int]?
    var enumClasses: Set<String>
}

enum LayoutCache {
    static let version = "layout-cache-v2"

    static func classShape(of file: ClassFile) -> String {
        var parts: [String] = [
            file.thisClass, String(file.accessFlags), file.superClass ?? "",
            String(file.interfaces.count),
        ]
        parts += file.interfaces
        for method in file.methods {
            parts += [method.name, method.descriptor, String(method.accessFlags), method.code == nil ? "n" : "c"]
            guard let code = method.code else { continue }
            for insn in code.instructions where insn.opcode == .invokedynamic {
                guard case .invokeDynamic(let index) = insn.operand else { continue }
                switch parseLambdaMetafactory(classFile: file, invokeDynamicIndex: index) {
                case .site(let site):
                    func siteKey(_ value: LambdaSite) -> String {
                        [
                            value.samName, value.samDescriptor, value.interfaceName,
                            value.markers.joined(separator: ","),
                            value.bridges.map { "\($0.samName)\t\($0.samDescriptor)\t\($0.interfaceName)" }
                                .joined(separator: "|"),
                        ].joined(separator: "\t")
                    }
                    parts.append("indy:" + siteKey(site))
                case .invalid, .notLambda:
                    // Only lambda metafactory sites affect vtable slots.
                    break
                }
            }
        }
        return cacheKey(parts: parts)
    }

    private static func shapesURL(_ cacheDir: String, compiler: String) -> URL {
        URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("layout", isDirectory: true)
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent("shapes-\(compiler).txt")
    }

    private static func loadShapes(cacheDir: String?, compiler: String) -> [String: (digest: String, shape: String)] {
        guard let cacheDir, let text = Sealed.text(of: shapesURL(cacheDir, compiler: compiler)) else { return [:] }
        var lines = text.split(separator: "\n").map(String.init)
        guard lines.first == version else { return [:] }
        lines.removeFirst()
        var result: [String: (String, String)] = [:]
        for line in lines {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 3 else { return [:] }
            result[fields[0]] = (fields[1], fields[2])
        }
        return result
    }

    private static func saveShapes(
        _ shapes: [String: (digest: String, shape: String)], cacheDir: String?, compiler: String,
        usage: ObjectCache?
    ) {
        guard let cacheDir else { return }
        var lines = [version]
        for name in shapes.keys.sorted() {
            guard let entry = shapes[name] else { continue }
            lines.append("\(name)\t\(entry.digest)\t\(entry.shape)")
        }
        let url = shapesURL(cacheDir, compiler: compiler)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let grown = try Sealed.write(lines.joined(separator: "\n") + "\n", to: url)
            usage?.adjustUsage(by: Int64(grown))
        } catch {
            // A missing shape cache only costs reparsing classes next time.
        }
    }

    /// `compiler` tells builds of the compiler apart, which may derive another
    /// layout from the same classes.
    static func key(
        compiler: String, classes: [String: ClassFile], reserved: [(name: String, descriptor: String)],
        libraries: Set<String>, pinnedNumbers: [String: Int], extraParts: [String],
        cacheDir: String?, usage: ObjectCache? = nil
    ) -> String {
        let oldShapes = loadShapes(cacheDir: cacheDir, compiler: compiler)
        var shapes: [String: (digest: String, shape: String)] = [:]
        var reused = 0
        var parts = [version, compiler] + extraParts
        parts.append("classes:\(classes.count)")
        for name in classes.keys.sorted() {
            guard let file = classes[name] else { continue }
            let shape: String
            if let digest = file.sourceDigest, let old = oldShapes[name], old.digest == digest {
                shape = old.shape
                reused += 1
            } else {
                shape = classShape(of: file)
            }
            if let digest = file.sourceDigest {
                shapes[name] = (digest, shape)
            }
            parts.append(name)
            parts.append(shape)
        }
        if shapes.count != oldShapes.count || reused != shapes.count
            || shapes.contains(where: { oldShapes[$0.key]?.digest != $0.value.digest || oldShapes[$0.key]?.shape != $0.value.shape })
        {
            saveShapes(shapes, cacheDir: cacheDir, compiler: compiler, usage: usage)
        }
        parts.append("reserved:\(reserved.count)")
        for slot in reserved { parts += [slot.name, slot.descriptor] }
        parts.append("libraries:\(libraries.count)")
        parts += libraries.sorted()
        if !pinnedNumbers.isEmpty {
            parts.append("pinned:\(pinnedNumbers.count)")
            for key in pinnedNumbers.keys.sorted() {
                parts += [key, String(pinnedNumbers[key] ?? 0)]
            }
        }
        return cacheKey(parts: parts)
    }

    static func load(cacheDir: String?, key: String) -> LayoutCacheData? {
        guard let cacheDir else { return nil }
        let url = URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("layout", isDirectory: true)
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent(key + ".txt")
        guard let text = Sealed.text(of: url) else { return nil }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        guard lines.first == version, !lines.isEmpty else { return nil }
        lines.removeFirst()
        var index = 0
        func next() -> String? {
            guard index < lines.count else { return nil }
            defer { index += 1 }
            return lines[index]
        }
        guard let slotCountText = next(), let slotCount = Int(slotCountText), slotCount >= 0,
            slotCount <= 1_000_000
        else { return nil }
        var slots: [(name: String, descriptor: String)] = []
        slots.reserveCapacity(slotCount)
        for _ in 0 ..< slotCount {
            guard let line = next() else { return nil }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 2 else { return nil }
            slots.append((fields[0], fields[1]))
        }
        guard let sharedFlagText = next(), let sharedFlag = Int(sharedFlagText), sharedFlag == 0 || sharedFlag == 1
        else { return nil }
        var sharedSlots: [String: Int]? = nil
        if sharedFlag == 1 {
            guard let countText = next(), let count = Int(countText), count >= 0, count <= 1_000_000 else {
                return nil
            }
            var map: [String: Int] = [:]
            map.reserveCapacity(count)
            for _ in 0 ..< count {
                guard let line = next() else { return nil }
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard fields.count == 3, let number = Int(fields[2]) else { return nil }
                map[fields[0] + "\n" + fields[1]] = number
            }
            sharedSlots = map
        }
        guard let enumCountText = next(), let enumCount = Int(enumCountText), enumCount >= 0,
            enumCount <= 1_000_000
        else { return nil }
        var enums = Set<String>()
        enums.reserveCapacity(enumCount)
        for _ in 0 ..< enumCount {
            guard let name = next() else { return nil }
            enums.insert(name)
        }
        guard index == lines.count else { return nil }
        // `ObjectCache.prune` removes what was not used for the longest time.
        utimes(url.path, nil)
        return LayoutCacheData(slots: slots, sharedSlots: sharedSlots, enumClasses: enums)
    }

    static func store(_ data: LayoutCacheData, cacheDir: String?, key: String, usage: ObjectCache? = nil) {
        guard let cacheDir else { return }
        var lines = [version, String(data.slots.count)]
        for slot in data.slots {
            lines.append("\(slot.name)\t\(slot.descriptor)")
        }
        if let shared = data.sharedSlots {
            lines.append("1")
            lines.append(String(shared.count))
            for key in shared.keys.sorted() {
                guard let split = key.firstIndex(of: "\n") else { continue }
                let name = String(key[..<split])
                let descriptor = String(key[key.index(after: split)...])
                lines.append("\(name)\t\(descriptor)\t\(shared[key] ?? 0)")
            }
        } else {
            lines.append("0")
        }
        lines.append(String(data.enumClasses.count))
        lines.append(contentsOf: data.enumClasses.sorted())
        let url = URL(fileURLWithPath: cacheDir, isDirectory: true)
            .appendingPathComponent("layout", isDirectory: true)
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent(key + ".txt")
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let grown = try Sealed.write(lines.joined(separator: "\n") + "\n", to: url)
            usage?.adjustUsage(by: Int64(grown))
        } catch {
            // A missing layout cache only makes the next build compute it again.
        }
    }
}
