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

    public static func write(_ text: String, to url: URL) throws {
        try seal(Array(text.utf8)).write(to: url, options: .atomic)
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
