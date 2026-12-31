import CSystemZlib
import Foundation
import Testing

@testable import ClassFile

/// Writes a small runtime image, so that tests can say exactly what is in it.
private struct ImageBuilder {
    struct Entry {
        var module: String
        var path: String
        var data: [UInt8]
        /// The name of the decompressor, or nil for a resource stored as it is.
        var compression: String? = nil
        var previewFlags: UInt64 = 0
    }

    var entries: [Entry] = []
    var major: UInt32 = 1
    var minor: UInt32 = 0
    var bigEndian = false
    /// Added to the count of resources in the header.
    var countError = 0

    func build() -> [UInt8] {
        var strings: [UInt8] = [0]
        var known: [String: UInt64] = ["": 0]
        func intern(_ text: String) -> UInt64 {
            if let at = known[text] { return at }
            let at = UInt64(strings.count)
            // Modified UTF-8 is UTF-8 for the characters of these tests but zero.
            strings += Array(text.utf8) + [0]
            known[text] = at
            return at
        }
        var data: [UInt8] = []
        var locations: [UInt8] = [0]
        var offsets: [UInt32] = []
        for entry in entries {
            var stored = entry.data
            var compressedSize = 0
            if let compression = entry.compression {
                stored = header(of: entry, decompressor: intern(compression)) + zip(entry.data)
                compressedSize = stored.count
            }
            let slash = entry.path.lastIndex(of: "/")
            let parent = slash.map { String(entry.path[..<$0]) } ?? ""
            let file = String(entry.path[(slash.map { entry.path.index(after: $0) } ?? entry.path.startIndex)...])
            let dot = file.lastIndex(of: ".")
            let base = dot.map { String(file[..<$0]) } ?? file
            let suffix = dot.map { String(file[file.index(after: $0)...]) } ?? ""
            var values: [UInt64] = [
                0, intern(entry.module), intern(parent), intern(base), intern(suffix),
                UInt64(data.count), UInt64(compressedSize), UInt64(entry.data.count),
            ]
            if minor > 0 { values.append(entry.previewFlags) }
            offsets.append(UInt32(locations.count))
            for (kind, value) in values.enumerated() where value != 0 {
                let bytes = stride(from: 56, through: 0, by: -8).map { UInt8(truncatingIfNeeded: value >> $0) }
                    .drop { $0 == 0 }
                locations.append(UInt8(kind << 3 | (bytes.count - 1)))
                locations += bytes
            }
            locations.append(0)
            data += stored
        }
        var image: [UInt8] = []
        for field in [
            0xCAFE_DADA, major << 16 | minor, 0, UInt32(entries.count + countError), UInt32(entries.count),
            UInt32(locations.count), UInt32(strings.count),
        ] {
            image += word(field)
        }
        // The hash table, which the reader does not use.
        image += [UInt8](repeating: 0, count: entries.count * 4)
        for offset in offsets { image += word(offset) }
        return image + locations + strings + data
    }

    private func word(_ value: UInt32) -> [UInt8] {
        let little = (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        return bigEndian ? little.reversed() : little
    }

    private func header(of entry: Entry, decompressor: UInt64) -> [UInt8] {
        func long(_ value: UInt64) -> [UInt8] {
            let low = word(UInt32(truncatingIfNeeded: value)), high = word(UInt32(value >> 32))
            return bigEndian ? high + low : low + high
        }
        let size = long(UInt64(zip(entry.data).count)) + long(UInt64(entry.data.count))
        return word(0xCAFE_FAFA) + size + word(UInt32(decompressor)) + word(0) + [1]
    }

    private func zip(_ input: [UInt8]) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: Int(compressBound(uLong(input.count))))
        var length = uLongf(output.count)
        let status = input.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target in
                compress2(target.baseAddress, &length, source.baseAddress, uLong(source.count), 6)
            }
        }
        precondition(status == Z_OK)
        return Array(output[..<Int(length)])
    }
}

private let object = ImageBuilder.Entry(module: "java.base", path: "java/lang/Object.class", data: [1, 2, 3])
private let text = [UInt8](String(repeating: "spacebound ", count: 200).utf8)

/// A directory of its own, removed after the test.
private final class Directory {
    let path: String

    init() throws {
        path = NSTemporaryDirectory() + "jimage-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }

    func write(_ bytes: [UInt8], to name: String) throws -> String {
        let file = path + "/" + name
        try FileManager.default.createDirectory(
            atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(bytes).write(to: URL(fileURLWithPath: file))
        return file
    }

    func image(_ builder: ImageBuilder) throws -> String {
        try write(builder.build(), to: UUID().uuidString)
    }
}

private enum Failure: Equatable { case damaged, unsupported, unreadable, unavailable }

private func failure(_ body: () throws -> Void) -> Failure? {
    do {
        try body()
        return nil
    } catch let error as PlatformError {
        switch error {
        case .damaged: return .damaged
        case .unsupported: return .unsupported
        case .unreadable: return .unreadable
        case .unavailable: return .unavailable
        }
    } catch {
        Issue.record("an error of another kind: \(error)")
        return nil
    }
}

@Suite struct JImageTests {
    @Test(arguments: [false, true], [0, 1] as [UInt32])
    func readsResources(bigEndian: Bool, minor: UInt32) throws {
        let directory = try Directory()
        var builder = ImageBuilder(minor: minor, bigEndian: bigEndian)
        builder.entries = [
            object,
            .init(module: "java.base", path: "java/lang/String.class", data: text, compression: "zip"),
            .init(module: "java.base", path: "java/lang/uni\u{e9}.properties", data: [], compression: nil),
            .init(module: "extra", path: "module-info.class", data: [9]),
            // The directory trees of an image are not modules.
            .init(module: "modules", path: "java.base", data: [1]),
            .init(module: "packages", path: "java.lang", data: [1]),
        ]
        let image = try JImage(path: try directory.image(builder))
        #expect(image.moduleNames == ["extra", "java.base"])
        #expect(try image.read("java/lang/Object.class", in: "java.base") == Data([1, 2, 3]))
        #expect(try image.read("java/lang/String.class", in: "java.base") == Data(text))
        #expect(try image.read("java/lang/uni\u{e9}.properties", in: "java.base") == Data())
        #expect(try image.read("java/lang/Missing.class", in: "java.base") == nil)
        #expect(try image.read("java/lang/Object.class", in: "no.such.module") == nil)
        #expect(image.paths(in: "extra") == ["module-info.class"])
    }

    @Test func hidesPreviewClasses() throws {
        let directory = try Directory()
        var builder = ImageBuilder(minor: 1)
        builder.entries = [
            object,
            .init(module: "java.base", path: "java/lang/Flagged.class", data: [1], previewFlags: 4),
            .init(module: "java.base", path: "META-INF/preview/java/lang/Object.class", data: [2]),
        ]
        let image = try JImage(path: try directory.image(builder))
        #expect(image.paths(in: "java.base") == ["java/lang/Object.class"])
    }

    @Test func refusesWhatItDoesNotKnow() throws {
        let directory = try Directory()
        let version = try directory.image(ImageBuilder(entries: [object], major: 2))
        #expect(failure { _ = try JImage(path: version) } == .unsupported)
        var compressed = object
        compressed.compression = "lzfoo"
        let atOpen = try directory.image(ImageBuilder(entries: [compressed]))
        #expect(failure { _ = try JImage(path: atOpen) } == .unsupported)
        var other = compressed
        other.path = "java/lang/Other.class"
        let atRead = try JImage(path: try directory.image(ImageBuilder(entries: [object, other])))
        #expect(failure { _ = try atRead.read("java/lang/Other.class", in: "java.base") } == .unsupported)
    }

    @Test func refusesDamage() throws {
        let directory = try Directory()
        let good = ImageBuilder(entries: [object]).build()
        func opening(_ bytes: [UInt8]) throws -> Failure? {
            let file = try directory.write(bytes, to: UUID().uuidString)
            return failure { _ = try JImage(path: file) }
        }
        func changed(_ at: Int, to value: UInt32) -> [UInt8] {
            var bytes = good
            for index in 0 ..< 4 { bytes[at + index] = UInt8(truncatingIfNeeded: value >> (index * 8)) }
            return bytes
        }
        #expect(try opening(good) == nil)
        #expect(try opening([]) == .damaged)
        #expect(try opening(Array(good.prefix(27))) == .damaged)
        #expect(try opening(changed(0, to: 0x1234_5678)) == .damaged)
        // The last resource is cut off, then the index.
        #expect(try opening(Array(good.dropLast())) == .damaged)
        #expect(try opening(Array(good.prefix(40))) == .damaged)
        // The number of resources, the length of the table, of the locations, of the strings.
        #expect(try opening(changed(12, to: 2)) == .damaged)
        #expect(try opening(changed(16, to: .max)) == .damaged)
        #expect(try opening(changed(20, to: .max)) == .damaged)
        #expect(try opening(changed(24, to: .max)) == .damaged)
        // The offset of the only location, after a table of one slot.
        #expect(try opening(changed(32, to: 9999)) == .damaged)
        // An empty slot drops a resource that the header counts.
        #expect(try opening(changed(32, to: 0)) == .damaged)
        #expect(try opening(ImageBuilder(entries: [object, object]).build()) == .damaged)
        #expect(try opening(ImageBuilder(entries: []).build()) == .damaged)
        // A first attribute that no version has.
        var unknown = good
        unknown[37] = 15 << 3
        #expect(try opening(unknown) == .damaged)
        // Format 1.0 has no preview flags.
        var flags = good
        flags[37] = 8 << 3
        #expect(try opening(flags) == .damaged)
    }

    @Test func refusesBadCompressedResources() throws {
        let directory = try Directory()
        var entry = ImageBuilder.Entry(module: "java.base", path: "a/B.class", data: text, compression: "zip")
        let good = ImageBuilder(entries: [object, entry]).build()
        func reading(_ change: (inout [UInt8], Int) -> Void) throws -> Failure? {
            var bytes = good
            // Where the header of the compressed resource starts.
            let start = try #require((0 ..< bytes.count - 4).last { Array(bytes[$0 ..< $0 + 4]) == [0xFA, 0xFA, 0xFE, 0xCA] })
            change(&bytes, start)
            let image = try JImage(path: try directory.write(bytes, to: UUID().uuidString))
            return failure { _ = try image.read("a/B.class", in: "java.base") }
        }
        #expect(try reading { _, _ in } == nil)
        // No header, a size that is wrong, one that is huge, bytes that are no zlib stream.
        #expect(try reading { $0[$1] = 0 } == .damaged)
        #expect(try reading { $0[$1 + 12] &+= 1 } == .damaged)
        #expect(try reading { $0[$1 + 19] = 0x7F } == .damaged)
        #expect(try reading { $0[$1 + 29] = 0 } == .damaged)
        // The index says a size that no resource has.
        entry.compression = nil
        entry.data = [UInt8](repeating: 0, count: 8)
        var huge = ImageBuilder(entries: [entry]).build()
        let length = try #require(huge.indices.first { huge[$0] == UInt8(7 << 3) && huge[$0 + 1] == 8 })
        huge.replaceSubrange(length ... length + 1, with: [UInt8(7 << 3 | 7), 1, 0, 0, 0, 0, 0, 0, 0])
        huge[20] &+= 7
        let file = try directory.write(huge, to: "huge")
        #expect(failure { _ = try JImage(path: file) } == .damaged)
    }

    @Test func readsFromManyThreads() async throws {
        let directory = try Directory()
        var builder = ImageBuilder(entries: [object])
        for index in 0 ..< 50 {
            builder.entries.append(
                .init(module: "java.base", path: "p/C\(index).class", data: text + [UInt8(index)], compression: "zip"))
        }
        let image = try JImage(path: try directory.image(builder))
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for index in 0 ..< 400 {
                group.addTask { try image.read("p/C\(index % 50).class", in: "java.base") == Data(text + [UInt8(index % 50)]) }
            }
            for try await same in group { #expect(same) }
        }
    }
}

@Suite struct PlatformSourceTests {
    private func home(image: [UInt8]?, jmod: Bool) throws -> Directory {
        let directory = try Directory()
        if let image { _ = try directory.write(image, to: "lib/modules") }
        if jmod { _ = try directory.write([], to: "jmods/java.base.jmod") }
        return directory
    }

    @Test func autoPrefersTheImage() throws {
        let both = try home(image: ImageBuilder(entries: [object]).build(), jmod: true)
        #expect(try openPlatform(javaHome: both.path, source: .auto).source == .jimage)
        #expect(try openPlatform(javaHome: both.path, source: .jmod).source == .jmod)
        let jmods = try home(image: nil, jmod: true)
        #expect(try openPlatform(javaHome: jmods.path, source: .auto).source == .jmod)
        #expect(failure { _ = try openPlatform(javaHome: jmods.path, source: .jimage) } == .unavailable)
    }

    @Test func autoFallsBackOnlyForAFormatItCannotRead() throws {
        let newer = ImageBuilder(entries: [object], major: 2).build()
        let both = try home(image: newer, jmod: true)
        #expect(try openPlatform(javaHome: both.path, source: .auto).source == .jmod)
        let alone = try home(image: newer, jmod: false)
        #expect(failure { _ = try openPlatform(javaHome: alone.path, source: .auto) } == .unsupported)
        // JMODs must not hide a damaged image.
        let damaged = try home(image: [1, 2, 3], jmod: true)
        #expect(failure { _ = try openPlatform(javaHome: damaged.path, source: .auto) } == .damaged)
    }

    @Test func aJDKWithNeitherIsAnError() throws {
        let empty = try home(image: nil, jmod: false)
        #expect(failure { _ = try openPlatform(javaHome: empty.path, source: .auto) } == .unavailable)
    }

    @Test func filesOfAbsentModulesAreNotThere() throws {
        let jdk = try home(image: ImageBuilder(entries: [object]).build(), jmod: false)
        _ = try jdk.write([7], to: "lib/tzdb.dat")
        let platform = try openPlatform(javaHome: jdk.path, source: .auto)
        #expect(try platform.readRuntimeFile("lib/tzdb.dat", in: "java.base") == Data([7]))
        #expect(try platform.readRuntimeFile("lib/tzdb.dat", in: "java.desktop") == nil)
        #expect(!platform.hasModule("java.desktop"))
        #expect(try platform.readClass("java/awt/Frame", in: "java.desktop") == nil)
    }
}

/// A JDK that has both formats: `SPACEBOUND_TEST_JMODS_JDK`, else `JAVA_HOME`.
private let jdkWithBoth: String? = {
    let environment = ProcessInfo.processInfo.environment
    return [environment["SPACEBOUND_TEST_JMODS_JDK"], environment["JAVA_HOME"]].compactMap { $0 }.first {
        FileManager.default.fileExists(atPath: $0 + "/jmods/java.base.jmod")
            && FileManager.default.fileExists(atPath: $0 + "/lib/modules")
    }
}()

@Suite struct ImageAgainstJmodsTests {
    /// `jlink` makes these anew when it writes an image.
    private func isRegenerated(_ name: String) -> Bool {
        name == "module-info" || name == "jdk/internal/module/SystemModulesMap"
            || name.hasPrefix("java/lang/invoke/") && name.hasSuffix("$Holder")
    }

    @Test(.enabled(if: jdkWithBoth != nil, "set SPACEBOUND_TEST_JMODS_JDK to a JDK with jmods and lib/modules"))
    func theImageHasTheClassesOfTheJmods() throws {
        let home = try #require(jdkWithBoth)
        let image = try openPlatform(javaHome: home, source: .jimage)
        let jmods = try openPlatform(javaHome: home, source: .jmod)
        let modules = try jmods.modules().map(\.name)
        #expect(try image.modules().map(\.name) == modules.sorted())
        var different: [String] = []
        for module in modules {
            for name in try jmods.classNames(in: module) {
                let same = try image.readClass(name, in: module) == jmods.readClass(name, in: module)
                if !same && !isRegenerated(name) { different.append("\(module)/\(name)") }
            }
            let added = try Set(image.classNames(in: module)).subtracting(jmods.classNames(in: module))
            different += added.filter {
                !$0.hasPrefix("java/lang/invoke/BoundMethodHandle$Species_")
                    && !$0.hasPrefix("jdk/internal/module/SystemModules$")
            }.map { "only in the image: \(module)/\($0)" }
            for path in try jmods.resourcePaths(in: module) {
                // A native launcher, which the two files of a JDK can have signed differently.
                if path == "jdk/jpackage/internal/resources/jpackageapplauncher" { continue }
                if try image.readResource(path, in: module) != jmods.readResource(path, in: module) {
                    different.append("\(module)/\(path)")
                }
            }
        }
        #expect(different.sorted() == [])
    }
}
