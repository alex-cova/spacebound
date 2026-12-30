import BuildSupport
import Foundation
import Testing

@Suite("Process runners")
struct ProcessRunnerTests {
    private func openFiles() -> Int {
        (0 ..< 4096).reduce(0) { $0 + (fcntl(Int32($1), F_GETFD) == -1 ? 0 : 1) }
    }

    /// Workers run Clang one job after another on threads that live as long
    /// as the build, so a job must not leave its pipe open.
    @Test("Running a command leaves no file open")
    func noOpenFiles() async throws {
        let left: Int = try await withCheckedThrowingContinuation { done in
            Thread {
                done.resume(with: Result {
                    let before = openFiles()
                    for _ in 0 ..< 200 { try runClang("/usr/bin/true", args: []) }
                    return openFiles() - before
                })
            }.start()
        }
        // Other tests open files at the same time.
        #expect(left < 100)
    }
}
