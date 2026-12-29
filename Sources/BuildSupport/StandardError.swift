import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
import BuildSupport
#endif

/// Writes text to standard error without touching the imported `stderr`
/// global variable, which Swift 6 treats as unsafe shared mutable state on
/// Linux. No spacebound diagnostic is allowed to be silently lost.
public func writeStandardError(_ text: String) {
    let bytes = Array(text.utf8)
    guard !bytes.isEmpty else { return }
    bytes.withUnsafeBytes { buffer in
        guard let base = buffer.baseAddress else { return }
        var written = 0
        while written < buffer.count {
            let result = write(2, base.advanced(by: written), buffer.count - written)
            if result <= 0 {
                if result < 0 && errno == EINTR { continue }
                break
            }
            written += result
        }
    }
}
