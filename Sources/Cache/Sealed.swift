import Foundation
import Hashing

/// A cache file that ends in the SHA-256 of what is before it, so that one that
/// is not as it was written is a miss, also where it still parses.
public enum Sealed {
    public static func seal(_ bytes: [UInt8]) -> Data {
        var data = Data(capacity: bytes.count + 64)
        data.append(contentsOf: bytes)
        data.append(contentsOf: SHA256.hex(bytes).utf8)
        return data
    }

    /// Seal `text` into the file. Returns by how much the file grew.
    @discardableResult
    public static func write(_ text: String, to url: URL) throws -> Int {
        try replace(url, with: seal(Array(text.utf8)))
    }

    /// Write `data` atomically, unless the file already holds exactly that; it
    /// then only counts as used, for `ObjectCache.prune`. The whole file is
    /// compared, so a damaged one is written again. Returns by how much the
    /// file grew.
    @discardableResult
    public static func replace(_ url: URL, with data: Data) throws -> Int {
        var info = stat()
        let old = stat(url.path, &info) == 0 ? Int(info.st_size) : nil
        if old == data.count, let held = try? Data(contentsOf: url, options: .mappedIfSafe), held == data {
            utimes(url.path, nil)
            return 0
        }
        try data.write(to: url, options: .atomic)
        return data.count - (old ?? 0)
    }

    /// What was sealed, or nil.
    public static func bytes(of url: URL) -> [UInt8]? {
        guard let data = try? Data(contentsOf: url), data.count >= 64 else { return nil }
        let bytes = [UInt8](data.dropLast(64))
        return data.suffix(64).elementsEqual(SHA256.hex(bytes).utf8) ? bytes : nil
    }

    public static func text(of url: URL) -> String? {
        bytes(of: url).map { String(decoding: $0, as: UTF8.self) }
    }
}
