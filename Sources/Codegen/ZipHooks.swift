import Analysis
import ClassFile

/// The JDK's own `java.util.zip` reads and writes archives. Its native methods
/// compute checksums, and call the zlib of the system. See `runtime/sb_zip.h`.
func zipFunction(owner: String, name: String, descriptor: String) -> String? {
    let reads = owner == "java/util/zip/Inflater"
    switch (owner, name) {
    case ("java/util/zip/Adler32", "update") where descriptor == "(II)I": return "spacebound_adler32_byte"
    case ("java/util/zip/Adler32", "updateBytes"): return "spacebound_adler32_bytes"
    case ("java/util/zip/Adler32", "updateByteBuffer"): return "spacebound_adler32_memory"
    // Written in Java, for `Unsafe` and arrays whose elements are bytes.
    case ("java/util/zip/CRC32C", "updateBytes"): return "spacebound_crc32c_bytes"
    case ("java/util/zip/CRC32C", "updateDirectByteBuffer"): return "spacebound_crc32c_memory"
    case ("java/util/zip/Inflater", _), ("java/util/zip/Deflater", _): break
    default: return nil
    }
    let kind = reads ? "inflate" : "deflate"
    switch name {
    case "init" where descriptor == (reads ? "(Z)J" : "(IIZ)J"): return "spacebound_\(kind)r_init"
    case "setDictionary" where descriptor == "(J[BII)V": return "spacebound_\(kind)r_dictionary"
    case "setDictionaryBuffer": return "spacebound_\(kind)r_dictionary_memory"
    case "getAdler" where descriptor == "(J)I": return "spacebound_zip_adler"
    case "reset" where descriptor == "(J)V": return "spacebound_\(kind)r_reset"
    case "end" where descriptor == "(J)V": return "spacebound_\(kind)r_end"
    case "\(kind)BytesBytes": return "spacebound_\(kind)_bytes_bytes"
    case "\(kind)BytesBuffer": return "spacebound_\(kind)_bytes_buffer"
    case "\(kind)BufferBytes": return "spacebound_\(kind)_buffer_bytes"
    case "\(kind)BufferBuffer": return "spacebound_\(kind)_buffer_buffer"
    default: return nil
    }
}

/// `Inflater` reads from two of its fields how far a call got before it threw.
func passesInflaterCounts(owner: String, name: String) -> Bool {
    owner == "java/util/zip/Inflater" && name.hasPrefix("inflateB")
}
