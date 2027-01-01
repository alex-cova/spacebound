import Foundation
import Hashing
import ZIPFoundation

/// Identities of the entries of one archive, by the SHA-256 of their bytes as
/// stored. The CRC-32 that a ZIP file has for an entry cannot be one: other
/// bytes of the same length can have it too.
///
/// Only the entries that are asked about are hashed, and none is inflated. An
/// archive with another compression of the same class gives another identity,
/// which only costs a miss.
struct EntryDigests {
    private let bytes: Data
    /// The compressed bytes and their method, of the first entry of each name.
    private var stored: [String: (method: Int, range: Range<Int>)] = [:]

    /// `bytes` is the whole archive.
    init(_ bytes: Data) {
        self.bytes = bytes
        bytes.withUnsafeBytes { stored = Self.directory($0) }
    }

    /// Nil for an entry that the directory does not have in a form that this
    /// reads.
    func digest(of path: String) -> String? {
        guard let (method, range) = stored[path] else { return nil }
        var digest = Hashing.SHA256.Digest()
        bytes.withUnsafeBytes { digest.update(UnsafeRawBufferPointer(rebasing: $0[range])) }
        return "\(method):\(digest.finalize())"
    }

    private static func directory(_ raw: UnsafeRawBufferPointer) -> [String: (method: Int, range: Range<Int>)] {
        func u16(_ p: Int) -> Int { Int(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: p, as: UInt16.self))) }
        func u32(_ p: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: p, as: UInt32.self))) }
        func u64(_ p: Int) -> Int? {
            Int(exactly: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: p, as: UInt64.self)))
        }
        guard raw.count >= 22 else { return [:] }
        let last = raw.count - 22
        guard let footer = stride(from: last, through: max(0, last - 65535), by: -1).first(where: {
            u32($0) == 0x0605_4b50 && $0 + 22 + u16($0 + 20) == raw.count
        }) else { return [:] }
        var p = u32(footer + 16)
        // An archive with more than 65535 entries says where in another record.
        if footer >= 20, u32(footer - 20) == 0x0706_4b50, let end = u64(footer - 12), end >= 0,
            end <= footer - 56, u32(end) == 0x0606_4b50, let start = u64(end + 48)
        {
            p = start
        }
        var result: [String: (method: Int, range: Range<Int>)] = [:]
        while p >= 0, p <= footer - 46, u32(p) == 0x0201_4b50 {
            let nameEnd = p + 46 + u16(p + 28)
            let next = nameEnd + u16(p + 30) + u16(p + 32)
            guard next <= footer else { break }
            defer { p = next }
            // Sizes and offsets of 4 GiB and more are left to the caller.
            let method = u16(p + 10), length = u32(p + 20), local = u32(p + 42)
            guard length != 0xFFFF_FFFF, local != 0xFFFF_FFFF, local <= raw.count - 30,
                u32(local) == 0x0403_4b50
            else { continue }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start <= raw.count, length <= raw.count - start else { continue }
            let name = String(decoding: raw[(p + 46) ..< nameEnd], as: UTF8.self)
            if result[name] == nil { result[name] = (method, start ..< start + length) }
        }
        return result
    }
}
