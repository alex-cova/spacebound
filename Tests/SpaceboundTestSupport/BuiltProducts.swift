import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum TestSupportError: Error, CustomStringConvertible {
    case builtProductMissing(String)

    public var description: String {
        switch self {
        case .builtProductMissing(let path):
            return "built product not found or not executable: \(path)"
        }
    }
}

/// Resolve the `spacebound` executable built alongside the running test binary.
/// This follows SwiftPM's active build configuration, target triple and scratch
/// path instead of assuming a fixed debug directory.
public func builtSpaceboundURL() throws -> URL {
    let fileManager = FileManager.default
    // Swift Testing may run tests from a toolchain-owned driver executable, so
    // locate this test image itself instead of trusting argv[0].
    #if canImport(Darwin)
    var image = Dl_info()
    let hasImage = dladdr(#dsohandle, &image) != 0 && image.dli_fname != nil
    let imagePath = hasImage ? String(cString: image.dli_fname!) : (CommandLine.arguments.first ?? "")
    #else
    // Glibc declares dladdr only with _GNU_SOURCE, which Swift does not set.
    // Tests link into one executable there, so it is the running one.
    let imagePath = (try? fileManager.destinationOfSymbolicLink(atPath: "/proc/self/exe"))
        ?? CommandLine.arguments.first ?? ""
    #endif
    let executable = URL(fileURLWithPath: imagePath)
        .standardizedFileURL
        .resolvingSymlinksInPath()
    let components = executable.pathComponents

    // The test executable lives below the configuration directory on both
    // macOS (.xctest/Contents/MacOS/...) and Linux. Take the last matching
    // component so a parent directory named debug/release cannot win.
    for index in components.indices.reversed() {
        let component = components[index]
        guard component == "debug" || component == "release" else { continue }
        let buildDirectory = URL(fileURLWithPath: NSString.path(withComponents: Array(components[...index])))
        let candidate = buildDirectory.appendingPathComponent("spacebound")
        if fileManager.isExecutableFile(atPath: candidate.path) {
            return candidate
        }
        throw TestSupportError.builtProductMissing(candidate.path)
    }

    // Fallback for a custom layout without a debug/release component: walk up
    // from the executable looking for a sibling product.
    var directory = executable.deletingLastPathComponent()
    for _ in 0 ..< 5 {
        let candidate = directory.appendingPathComponent("spacebound")
        if fileManager.isExecutableFile(atPath: candidate.path) {
            return candidate
        }
        directory.deleteLastPathComponent()
    }
    let expected = executable.deletingLastPathComponent().appendingPathComponent("spacebound").path
    throw TestSupportError.builtProductMissing(expected)
}
