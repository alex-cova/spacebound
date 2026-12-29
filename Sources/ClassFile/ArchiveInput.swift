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

    static func extract(_ archive: Archive, _ entry: Entry, from location: String) throws -> Data {
        var data = Data()
        do {
            _ = try archive.extract(entry, skipCRC32: false, consumer: { data.append($0) })
            return data
        } catch {
            throw InputArchiveError(
                location: location + "!" + entry.path, reason: extractionReason(error))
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
