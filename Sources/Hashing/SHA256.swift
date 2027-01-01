import CSHA256
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Minimal SHA-256 (FIPS 180-4) for cache keys. A small self-contained
/// implementation keeps the cache working on every Swift platform without
/// new package dependencies.
public enum SHA256 {
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
    private static let k: [UInt32] = [
        0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
        0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
        0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
        0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
        0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
        0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
        0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
        0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
    ]

    private static func rotateRight(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x >> n) | (x << (32 - n))
    }

    private static let initial: [UInt32] = [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
        0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
    ]

    /// Whether `sb_sha256_blocks` is there and gives what `compressPortably`
    /// gives for one block, which is asked once.
    static let accelerated: Bool = {
        guard sb_sha256_available() != 0 else { return false }
        let block = (0 ..< 64).map { UInt8($0) }
        var fast = initial
        var slow = initial
        block.withUnsafeBytes { bytes in
            sb_sha256_blocks(&fast, bytes.bindMemory(to: UInt8.self).baseAddress!, 1)
            slow.withUnsafeMutableBufferPointer { compressPortably(blocks: bytes, state: $0.baseAddress!) }
        }
        return fast == slow
    }()

    /// Hash whole blocks, with the processor's instructions if it has them.
    private static func compress(
        blocks: UnsafeRawBufferPointer, state: UnsafeMutablePointer<UInt32>, accelerate: Bool
    ) {
        guard accelerate, accelerated, let base = blocks.bindMemory(to: UInt8.self).baseAddress else {
            return compressPortably(blocks: blocks, state: state)
        }
        sb_sha256_blocks(state, base, blocks.count / 64)
    }

    /// Hash whole blocks. Raw buffers keep this fast in a debug build of the
    /// compiler too: a build hashes hundreds of megabytes of LLVM IR.
    private static func compressPortably(
        blocks: UnsafeRawBufferPointer, state: UnsafeMutablePointer<UInt32>
    ) {
        k.withUnsafeBufferPointer { k in
            withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 64) { w in
                var base = 0
                while base + 64 <= blocks.count {
                    for i in 0 ..< 16 {
                        w[i] = UInt32(bigEndian: blocks.loadUnaligned(fromByteOffset: base + i * 4, as: UInt32.self))
                    }
                    for i in 16 ..< 64 {
                        let s0 = rotateRight(w[i - 15], 7) ^ rotateRight(w[i - 15], 18) ^ (w[i - 15] >> 3)
                        let s1 = rotateRight(w[i - 2], 17) ^ rotateRight(w[i - 2], 19) ^ (w[i - 2] >> 10)
                        w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
                    }
                    var (a, b, c, d) = (state[0], state[1], state[2], state[3])
                    var (e, f, g, h) = (state[4], state[5], state[6], state[7])
                    for i in 0 ..< 64 {
                        let s1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
                        let ch = (e & f) ^ (~e & g)
                        let t1 = h &+ s1 &+ ch &+ k[i] &+ w[i]
                        let s0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
                        let maj = (a & b) ^ (a & c) ^ (b & c)
                        h = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ s0 &+ maj
                    }
                    state[0] &+= a; state[1] &+= b; state[2] &+= c; state[3] &+= d
                    state[4] &+= e; state[5] &+= f; state[6] &+= g; state[7] &+= h
                    base += 64
                }
            }
        }
    }

    /// Incremental SHA-256 for large payloads without holding the full message.
    #if canImport(CryptoKit)
    /// The platform's implementation; `PortableDigest` gives the same bytes.
    public struct Digest: @unchecked Sendable {
        // CryptoKit exposes this as a value-type incremental hasher. Each
        // Digest owns its own value; mutating operations require exclusivity.
        private var hasher = CryptoKit.SHA256()

        public init() {}

        public mutating func update(_ bytes: [UInt8]) {
            bytes.withUnsafeBytes { update($0) }
        }

        public mutating func update(_ string: String) {
            var string = string
            string.withUTF8 { update(UnsafeRawBufferPointer($0)) }
        }

        public mutating func update(_ bytes: UnsafeRawBufferPointer) {
            hasher.update(bufferPointer: bytes)
        }

        public func finalizeBytes() -> [UInt8] {
            let snapshot = hasher
            return Array(snapshot.finalize())
        }

        public func finalize() -> String {
            let bytes = finalizeBytes()
            var hex = [UInt8](repeating: 0, count: 64)
            for (index, byte) in bytes.enumerated() {
                hex[index * 2] = SHA256.hexDigits[Int(byte >> 4)]
                hex[index * 2 + 1] = SHA256.hexDigits[Int(byte & 0x0F)]
            }
            return String(decoding: hex, as: UTF8.self)
        }
    }
    #else
    public typealias Digest = PortableDigest
    #endif

    /// The digest of hosts without CryptoKit.
    public struct PortableDigest: Sendable {
        /// Tests turn this off.
        private let accelerate: Bool
        private var state: [UInt32]
        private var buffer: [UInt8] = []
        private var totalBytes: UInt64 = 0

        public init() {
            self.init(accelerate: true)
        }

        init(accelerate: Bool) {
            self.accelerate = accelerate
            state = SHA256.initial
        }

        public mutating func update(_ bytes: [UInt8]) {
            bytes.withUnsafeBytes { update($0) }
        }

        public mutating func update(_ string: String) {
            var string = string
            string.withUTF8 { update(UnsafeRawBufferPointer($0)) }
        }

        public mutating func update(_ bytes: UnsafeRawBufferPointer) {
            totalBytes += UInt64(bytes.count)
            var rest = bytes[...]
            if !buffer.isEmpty {
                let taken = min(64 - buffer.count, rest.count)
                buffer.append(contentsOf: rest.prefix(taken))
                rest = rest.dropFirst(taken)
                guard buffer.count == 64 else { return }
                compress(buffer)
                buffer.removeAll(keepingCapacity: true)
            }
            let whole = rest.count & ~63
            if whole > 0 {
                state.withUnsafeMutableBufferPointer {
                    SHA256.compress(
                        blocks: UnsafeRawBufferPointer(rebasing: rest.prefix(whole)), state: $0.baseAddress!,
                        accelerate: accelerate)
                }
            }
            buffer.append(contentsOf: rest.dropFirst(whole))
        }

        private mutating func compress(_ blocks: [UInt8]) {
            let accelerate = accelerate
            blocks.withUnsafeBytes { bytes in
                state.withUnsafeMutableBufferPointer {
                    SHA256.compress(blocks: bytes, state: $0.baseAddress!, accelerate: accelerate)
                }
            }
        }

        public func finalizeBytes() -> [UInt8] {
            var copy = self
            var padding = [UInt8](repeating: 0, count: (buffer.count < 56 ? 56 : 120) - buffer.count)
            padding[0] = 0x80
            for i in (0 ..< 8).reversed() {
                padding.append(UInt8((totalBytes &* 8) >> (i * 8) & 0xFF))
            }
            copy.compress(buffer + padding)
            var bytes = [UInt8](repeating: 0, count: 32)
            for (wordIndex, word) in copy.state.enumerated() {
                for byteIndex in 0 ..< 4 {
                    bytes[wordIndex * 4 + byteIndex] = UInt8(truncatingIfNeeded: word >> ((3 - byteIndex) * 8))
                }
            }
            return bytes
        }

        public func finalize() -> String {
            let bytes = finalizeBytes()
            var hex = [UInt8](repeating: 0, count: 64)
            for (index, byte) in bytes.enumerated() {
                hex[index * 2] = SHA256.hexDigits[Int(byte >> 4)]
                hex[index * 2 + 1] = SHA256.hexDigits[Int(byte & 0x0F)]
            }
            return String(decoding: hex, as: UTF8.self)
        }
    }

    /// Hex digest of the input bytes.
    public static func hex(_ bytes: [UInt8]) -> String {
        var digest = Digest()
        digest.update(bytes)
        return digest.finalize()
    }

    /// Hex digest of bytes where they are, without a copy.
    public static func hex(_ bytes: UnsafeRawBufferPointer) -> String {
        var digest = Digest()
        digest.update(bytes)
        return digest.finalize()
    }

    /// Hex digest of a UTF-8 string.
    public static func hex(_ string: String) -> String {
        var digest = Digest()
        digest.update(string)
        return digest.finalize()
    }

    /// Hex digest of the bytes of a regular file, read piece by piece into one
    /// buffer, and its size. Nil if it cannot be read.
    public static func hex(fileAt path: String) -> (digest: String, size: Int)? {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        let size = Int(info.st_size)
        var digest = Digest()
        let complete = withUnsafeTemporaryAllocation(byteCount: max(1, min(size, 256 << 10)), alignment: 16) { buffer in
            var left = size
            while left > 0 {
                let count = read(file, buffer.baseAddress, min(left, buffer.count))
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                digest.update(UnsafeRawBufferPointer(start: buffer.baseAddress, count: count))
                left -= count
            }
            return true
        }
        return complete ? (digest.finalize(), size) : nil
    }
}
