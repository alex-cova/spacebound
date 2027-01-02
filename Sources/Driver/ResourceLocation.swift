import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
import CSystemZlib
#if canImport(Compression)
import Compression
#else
import BuildSupport
#endif

/// Raw DEFLATE (window bits -15), or nil when zlib cannot encode it.
func rawDeflate(_ bytes: Data) -> Data? {
    guard !bytes.isEmpty else { return nil }
    var stream = z_stream()
    guard deflateInit2_(
        &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY,
        ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
    else { return nil }
    defer { deflateEnd(&stream) }
    var input = [UInt8](bytes)
    let bound = Int(compressBound(uLong(input.count)))
    var output = [UInt8](repeating: 0, count: bound)
    let status = input.withUnsafeMutableBufferPointer { input in
        output.withUnsafeMutableBufferPointer { output in
            stream.next_in = input.baseAddress
            stream.avail_in = uInt(input.count)
            stream.next_out = output.baseAddress
            stream.avail_out = uInt(output.count)
            return deflate(&stream, Z_FINISH)
        }
    }
    guard status == Z_STREAM_END else { return nil }
    return Data(output.prefix(Int(stream.total_out)))
}

/// Whether raw deflate data expands to exactly `bytes`.
func expands(_ compressed: Data, to bytes: Data) -> Bool {
    var stream = z_stream()
    guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return false }
    defer { inflateEnd(&stream) }
    // One more byte than wanted, to tell when there are more.
    var output = [UInt8](repeating: 0, count: bytes.count + 1)
    var input = [UInt8](compressed)
    let status = input.withUnsafeMutableBufferPointer { input in
        output.withUnsafeMutableBufferPointer { output in
            stream.next_in = input.baseAddress
            stream.avail_in = uInt(input.count)
            stream.next_out = output.baseAddress
            stream.avail_out = uInt(output.count)
            return inflate(&stream, Z_FINISH)
        }
    }
    return status == Z_STREAM_END && Int(stream.total_out) == bytes.count && output.dropLast().elementsEqual(bytes)
}

struct ResourceLocation {
    let offset: Int
    var compressedSize = 0

    // Archive offsets are only hints. The normal loader's extracted bytes
    // remain authoritative even for duplicate names or unusual ZIP layouts.
    func matches(_ bytes: Data, in image: Data) -> Bool {
        guard offset <= image.count else { return false }
        if compressedSize == 0 {
            return bytes.count <= image.count - offset
                && image[offset..<(offset + bytes.count)] == bytes
        }
        #if canImport(Compression)
        guard compressedSize <= image.count - offset else { return false }
        return image.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count + 1)
            defer { buffer.deallocate() }
            let count = compression_decode_buffer(buffer, bytes.count + 1,
                source.bindMemory(to: UInt8.self).baseAddress! + offset, compressedSize, nil, COMPRESSION_ZLIB)
            guard count == bytes.count else { return false }
            guard count > 0 else { return true }
            return bytes.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return false }
                return memcmp(base, buffer, count) == 0
            }
        }
        #else
        guard compressedSize <= image.count - offset else { return false }
        return expands(image[(image.startIndex + offset) ..< (image.startIndex + offset + compressedSize)], to: bytes)
        #endif
    }
}

// ZIPFoundation does not expose payload offsets. Read only ordinary ZIP
// central directory records. ZIP64 and unsupported layouts fall back to
// embedding the extracted bytes. No archive field controls allocation of
// a decompression buffer.
func indexArchive(_ archive: Data, root: String, base: Int, members: inout [String: ResourceLocation]) {
    archive.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        func u16(_ p: Int) -> Int { Int(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: p, as: UInt16.self))) }
        func u32(_ p: Int) -> Int { Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: p, as: UInt32.self))) }
        guard raw.count >= 22 else { return }
        let end = raw.count - 22
        guard let footer = stride(from: end, through: max(0, end - 65535), by: -1).first(where: {
            u32($0) == 0x06054b50 && $0 + u16($0 + 20) == end
        }) else { return }
        var p = u32(footer + 16)
        for _ in 0..<u16(footer + 10) {
            guard p + 46 <= footer, u32(p) == 0x02014b50 else { return }
            let nameEnd = p + 46 + u16(p + 28)
            let next = nameEnd + u16(p + 30) + u16(p + 32)
            guard next <= footer else { return }
            defer { p = next }
            let local = u32(p + 42), method = u16(p + 10), length = u32(p + 20)
            guard local + 30 <= footer, u32(local) == 0x04034b50,
                  length > 0, method == 0 || method == 8 else { continue }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + length <= footer else { continue }
            let name = String(decoding: raw[(p + 46)..<nameEnd], as: UTF8.self)
            members[root + "/" + name] = ResourceLocation(
                offset: base + start, compressedSize: method == 8 ? length : 0)
        }
    }
}
