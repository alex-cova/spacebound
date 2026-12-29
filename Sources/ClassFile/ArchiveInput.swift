import Foundation
import ZIPFoundation

/// A ZIP input that cannot be opened or whose entry cannot be extracted.
/// The location is always an input path or `outer.jar!entry.jar`, so the
/// error tells the user which file to replace rather than naming a library
/// error case.
public struct InputArchiveError: Error, CustomStringConvertible, Sendable {
    public let location: String
    public let reason: String

    public init(location: String, reason: String) {
        self.location = location
        self.reason = reason
    }

    public var description: String { "\(location): \(reason)" }
}

/// Limits for inflating nested archives. The defaults leave room for normal
/// Spring Boot and JDK inputs while bounding crafted archives.
public struct ArchiveLimits: Sendable {
    public var perEntryBytes: UInt64
    public var totalBytes: UInt64
    public var maxNestedArchives: Int
    public var maxDepth: Int

    public static let `default` = ArchiveLimits(
        perEntryBytes: 512 << 20, totalBytes: 2 << 30, maxNestedArchives: 4096, maxDepth: 8)

    public init(perEntryBytes: UInt64, totalBytes: UInt64, maxNestedArchives: Int, maxDepth: Int) {
        self.perEntryBytes = perEntryBytes
        self.totalBytes = totalBytes
        self.maxNestedArchives = maxNestedArchives
        self.maxDepth = maxDepth
    }
}

/// Per-input accounting of inflated bytes and nested archive count.
final class ArchiveBudget {
    let limits: ArchiveLimits
    private var total: UInt64 = 0
    private var entryBytes: UInt64 = 0
    private var nested = 0

    init(limits: ArchiveLimits) { self.limits = limits }

    func noteNestedArchive(location: String) throws {
        nested += 1
        guard nested <= limits.maxNestedArchives else {
            throw InputArchiveError(
                location: location,
                reason: "too many nested archives (limit \(limits.maxNestedArchives))")
        }
    }

    func checkDepth(_ depth: Int, next location: String) throws {
        guard depth <= limits.maxDepth else {
            throw InputArchiveError(
                location: location,
                reason: "nested archive exceeds the depth limit of \(limits.maxDepth)")
        }
    }

    func beginEntry(_ entry: Entry, location: String) throws {
        let declared = UInt64(entry.uncompressedSize)
        guard declared <= limits.perEntryBytes else {
            throw InputArchiveError(
                location: location,
                reason: "entry is \(declared) bytes uncompressed, over the limit of \(limits.perEntryBytes) bytes")
        }
        entryBytes = 0
        guard total <= limits.totalBytes else {
            throw InputArchiveError(
                location: location,
                reason: "inflated bytes exceed the limit of \(limits.totalBytes) bytes")
        }
    }

    func add(_ count: Int, location: String) throws {
        let amount = UInt64(count)
        guard entryBytes <= limits.perEntryBytes,
            amount <= limits.perEntryBytes - entryBytes
        else {
            throw InputArchiveError(
                location: location,
                reason: "entry inflates beyond the limit of \(limits.perEntryBytes) bytes")
        }
        entryBytes += amount
        guard total <= limits.totalBytes, amount <= limits.totalBytes - total else {
            throw InputArchiveError(
                location: location,
                reason: "inflated bytes exceed the limit of \(limits.totalBytes) bytes")
        }
        total += amount
    }
}

/// Reads ZIP/JAR inputs with errors that name the archive and entry.
enum InputArchive {
    static func open(url: URL, location: String) throws -> Archive {
        do {
            return try Archive(url: url, accessMode: .read)
        } catch {
            throw InputArchiveError(location: location, reason: openingReason(error))
        }
    }

    static func open(data: Data, location: String) throws -> Archive {
        do {
            return try Archive(data: data, accessMode: .read)
        } catch {
            throw InputArchiveError(location: location, reason: openingReason(error))
        }
    }

    static func extract(
        _ archive: Archive, _ entry: Entry, from location: String,
        budget: ArchiveBudget? = nil
    ) throws -> Data {
        let entryLocation = location + "!" + entry.path
        if let budget { try budget.beginEntry(entry, location: entryLocation) }
        var data = Data()
        do {
            _ = try archive.extract(entry, skipCRC32: false, consumer: { chunk in
                if let budget { try budget.add(chunk.count, location: entryLocation) }
                data.append(chunk)
            })
            return data
        } catch let error as InputArchiveError {
            throw error
        } catch {
            throw InputArchiveError(
                location: entryLocation, reason: extractionReason(error))
        }
    }

    private static func openingReason(_ error: Error) -> String {
        guard let archiveError = error as? Archive.ArchiveError else {
            return "cannot open archive: \(error.localizedDescription)"
        }
        switch archiveError {
        case .missingEndOfCentralDirectoryRecord:
            return "not a valid jar/zip (end of central directory not found; the file is truncated or not a zip)"
        case .invalidCentralDirectoryOffset, .invalidCentralDirectorySize,
            .invalidCentralDirectoryEntryCount, .invalidLocalHeaderDataOffset,
            .invalidLocalHeaderSize, .invalidEntrySize:
            return "not a valid jar/zip (\(detail(archiveError)))"
        case .unreadableArchive:
            return "cannot open archive (\(detail(archiveError)))"
        default:
            return "cannot open archive: \(detail(archiveError))"
        }
    }

    private static func extractionReason(_ error: Error) -> String {
        guard let archiveError = error as? Archive.ArchiveError else {
            return "cannot read entry: \(error.localizedDescription)"
        }
        return "cannot read entry (\(detail(archiveError)))"
    }

    private static func detail(_ error: Archive.ArchiveError) -> String {
        switch error {
        case .unreadableArchive: return "the archive is unreadable or inaccessible"
        case .unwritableArchive: return "the archive is not writable"
        case .invalidEntryPath: return "an entry has an invalid path"
        case .invalidCompressionMethod: return "an entry uses an unsupported compression method"
        case .invalidCRC32: return "CRC-32 checksum mismatch"
        case .cancelledOperation: return "the operation was cancelled"
        case .invalidBufferSize: return "invalid buffer size"
        case .invalidEntrySize: return "an entry has an invalid size"
        case .invalidLocalHeaderDataOffset: return "an entry has an invalid local header offset"
        case .invalidLocalHeaderSize: return "an entry has an invalid local header size"
        case .invalidCentralDirectoryOffset: return "the central directory has an invalid offset"
        case .invalidCentralDirectorySize: return "the central directory has an invalid size"
        case .invalidCentralDirectoryEntryCount: return "the central directory has an invalid entry count"
        case .missingEndOfCentralDirectoryRecord:
            return "end of central directory not found; the file is truncated or not a zip"
        case .uncontainedSymlink: return "an entry is a symlink outside the archive"
        @unknown default: return "unexpected archive error"
        }
    }
}
