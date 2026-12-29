import ArgumentParser
import Driver
import Foundation

struct Watch: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "watch",
        abstract: "Rebuild a native executable when its inputs change, optionally running it.",
        discussion: """
            The built program starts after the first successful build. Pass --restart to
            stop it and start the new executable after each later successful rebuild.
            Failed builds leave the previous process running. Put program arguments after
            --; changes are debounced so a burst of file writes causes one rebuild.
            """)

    @OptionGroup var build: BuildOptions

    @Option(
        name: [.customLong("debounce"), .customLong("debounce-ms")],
        help: "Quiet time after a change before rebuilding, in milliseconds (default: 150).")
    var debounceMilliseconds: Int = 150
    @Option(
        name: [.customLong("poll"), .customLong("poll-ms")],
        help: "Filesystem polling interval, in milliseconds (default: 100).")
    var pollMilliseconds: Int = 100
    @Flag(
        name: .customLong("restart"),
        help: "Stop the running program and start the new executable after each successful rebuild.")
    var restart: Bool = false
    @Flag(
        name: .customLong("run"), inversion: .prefixedNo,
        help: "Run the built executable after success; --no-run only rebuilds (default: run).")
    var shouldRun: Bool = true
    @Flag(name: .customLong("once"), help: "Build once, optionally run, and do not watch for changes.")
    var once: Bool = false
    @Argument(
        parsing: .captureForPassthrough,
        help: "Build inputs, then optionally -- followed by arguments for the built program.")
    var remaining: [String] = []

    private var splitArguments: (inputs: [String], program: [String]) {
        if let separator = remaining.firstIndex(of: "--") {
            return (Array(remaining[..<separator]), Array(remaining[(separator + 1)...]))
        }
        return (remaining, [])
    }

    func validate() throws {
        try build.validate()
        if splitArguments.inputs.isEmpty {
            throw ValidationError("need at least one input JAR or directory")
        }
        if debounceMilliseconds < 0 {
            throw ValidationError("--debounce must not be negative")
        }
        if pollMilliseconds <= 0 {
            throw ValidationError("--poll must be positive")
        }
        if restart && !shouldRun {
            throw ValidationError("--restart requires running the program (remove --no-run)")
        }
    }

    func run() throws {
        if remaining == ["--help"] || remaining == ["-h"] {
            throw CleanExit.helpRequest(self)
        }
        guard let runtimeDir = Bundle.module.url(forResource: "runtime", withExtension: nil)?.path else {
            throw ExitCode(1)
        }
        let arguments = splitArguments
        let request = WatchRequest(
            build: build.makeRequest(inputs: arguments.inputs, runtimeDir: runtimeDir),
            debounce: Double(debounceMilliseconds) / 1000,
            pollInterval: Double(pollMilliseconds) / 1000,
            run: shouldRun, restart: restart, once: once,
            programArguments: arguments.program)
        let status = runWatch(request)
        if status != 0 {
            throw ExitCode(status)
        }
    }
}
