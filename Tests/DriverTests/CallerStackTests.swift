import Foundation
import Testing

@testable import Driver

/// `runBuild` can be called on a thread with a small stack, as Swift Testing and
/// Swift's tasks have. An unoptimized emitter needs more than their 512 KB.
@Suite("Caller's stack")
struct CallerStackTests {
    @Test("A build from a thread with a small stack succeeds")
    func smallStack() throws {
        let jdkHome = try #require(resolveJDKHome(explicit: nil))
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("spacebound-stack-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        try files.createDirectory(at: work.appendingPathComponent("out"), withIntermediateDirectories: true)
        let source = work.appendingPathComponent("Small.java")
        try "public class Small { public static void main(String[] args) { System.out.println(Math.abs(-1)); } }"
            .write(to: source, atomically: true, encoding: .utf8)
        let javac = Process()
        javac.executableURL = URL(fileURLWithPath: jdkHome + "/bin/javac")
        javac.arguments = ["--release", "21", "-d", work.appendingPathComponent("classes").path, source.path]
        try javac.run()
        javac.waitUntilExit()
        #expect(javac.terminationStatus == 0)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let request = BuildRequest(
            output: work.appendingPathComponent("out/small").path, mainClass: "Small",
            runtimeDir: root.appendingPathComponent("runtime").path, inputs: [work.appendingPathComponent("classes").path], jdkHome: jdkHome,
            optimization: .speed)

        final class Outcome: @unchecked Sendable { var error: Error? }
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            do { try runBuild(request) } catch { outcome.error = error }
            done.signal()
        }
        thread.stackSize = 512 << 10
        thread.start()
        done.wait()
        #expect(outcome.error == nil, "\(String(describing: outcome.error))")
        #expect(files.isExecutableFile(atPath: request.output))
    }
}
