/// Minimal SHA-256 (FIPS 180-4) for cache keys. A small self-contained
/// implementation keeps the cache working on every Swift platform without
/// new package dependencies.
public enum SHA256 {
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

    private static func compressBlock(_ block: [UInt8], state: inout [UInt32]) {
        precondition(block.count == 64)
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0 ..< 16 {
            let j = i * 4
            w[i] = (UInt32(block[j]) << 24) | (UInt32(block[j + 1]) << 16)
                | (UInt32(block[j + 2]) << 8) | UInt32(block[j + 3])
        }
        for i in 16 ..< 64 {
            let s0 = rotateRight(w[i - 15], 7) ^ rotateRight(w[i - 15], 18) ^ (w[i - 15] >> 3)
            let s1 = rotateRight(w[i - 2], 17) ^ rotateRight(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }
        var (a, b, c, d, e, f, g, hh) = (state[0], state[1], state[2], state[3], state[4], state[5], state[6], state[7])
        for i in 0 ..< 64 {
            let s1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
            let ch = (e & f) ^ (~e & g)
            let t1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
            let s0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let t2 = s0 &+ maj
            hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
        }
        state[0] = state[0] &+ a; state[1] = state[1] &+ b; state[2] = state[2] &+ c; state[3] = state[3] &+ d
        state[4] = state[4] &+ e; state[5] = state[5] &+ f; state[6] = state[6] &+ g; state[7] = state[7] &+ hh
    }

    /// Incremental SHA-256 for large payloads without holding the full message.
    public struct Digest: Sendable {
        private var state: [UInt32]
        private var buffer: [UInt8] = []
        private var totalBytes: UInt64 = 0

        public init() {
            state = SHA256.initial
        }

        public mutating func update(_ bytes: [UInt8]) {
            totalBytes += UInt64(bytes.count)
            buffer.append(contentsOf: bytes)
            while buffer.count >= 64 {
                let block = Array(buffer.prefix(64))
                buffer.removeFirst(64)
                SHA256.compressBlock(block, state: &state)
            }
        }

        public mutating func update(_ string: String) {
            update(Array(string.utf8))
        }

        public func finalize() -> String {
            var state = state
            var buffer = buffer
            let bitLength = totalBytes * 8
            buffer.append(0x80)
            while buffer.count % 64 != 56 {
                buffer.append(0)
            }
            for i in (0 ..< 8).reversed() {
                buffer.append(UInt8((bitLength >> (i * 8)) & 0xFF))
            }
            for chunk in stride(from: 0, to: buffer.count, by: 64) {
                let block = Array(buffer[chunk ..< chunk + 64])
                SHA256.compressBlock(block, state: &state)
            }
            return state.map { String(format: "%08x", $0) }.joined()
        }
    }

    /// Hex digest of the input bytes.
    public static func hex(_ bytes: [UInt8]) -> String {
        var digest = Digest()
        digest.update(bytes)
        return digest.finalize()
    }

    /// Hex digest of a UTF-8 string.
    public static func hex(_ string: String) -> String {
        hex(Array(string.utf8))
    }
}
