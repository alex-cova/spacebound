import Foundation
import BuildSupport

/// Largest effective job count relative to the machine's processors. A user
/// typo such as `-j 1000` must not reserve thousands of 16 MiB stacks or
/// spawn thousands of Clang processes.
let maxJobsPerProcessor = 2

/// Validate and cap a requested `-j` value. Below 1 is a usage error.
func effectiveJobs(
    _ requested: Int?, activeProcessors: Int = ProcessInfo.processInfo.activeProcessorCount
) throws -> Int {
    if let requested, requested < 1 {
        throw BuildError.usage("-j must be at least 1")
    }
    let active = max(1, activeProcessors)
    let requested = requested ?? active
    let cap = max(1, active * maxJobsPerProcessor)
    if requested > cap {
        writeStandardError(
            "spacebound: warning: -j \(requested) exceeds the limit of \(cap); using \(cap) jobs\n")
        return cap
    }
    return requested
}

func cappedJobs(_ requested: Int, activeProcessors: Int = ProcessInfo.processInfo.activeProcessorCount) -> Int {
    min(max(1, requested), max(1, max(1, activeProcessors) * maxJobsPerProcessor))
}

private final class ParallelState<R: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var next = 0
    private var failed = false
    private var results: [Result<R, Error>?]

    init(_ count: Int) { results = Array(repeating: nil, count: count) }

    /// The next item to work on, or nil when none are left or one failed.
    func take() -> Int? {
        lock.withLock {
            guard !failed, next < results.count else { return nil }
            defer { next += 1 }
            return next
        }
    }

    func finish(_ index: Int, _ result: Result<R, Error>) {
        lock.withLock {
            results[index] = result
            if case .failure = result { failed = true }
        }
    }

    func collect() throws -> [R] {
        try lock.withLock {
            // Items start in order, so everything before a failed one ran.
            try results.map { result in
                guard let result else { fatalError("parallelMap: an item before the first failure did not run") }
                return try result.get()
            }
        }
    }
}

private let compilerStackSize = 16 << 20

/// Run `work` over `items` with at most `width` in flight, collecting
/// results in input order. A free worker takes the next item, so a slow one
/// does not hold up the rest. Output and the reported error (the one of the
/// first item that fails) are deterministic; after a failure no new items
/// start, and those in flight finish.
func parallelMap<T: Sendable, R: Sendable>(
    items: [T], width: Int, work: @Sendable @escaping (T) throws -> R
) throws -> [R] {
    let workers = min(cappedJobs(width), items.count)
    if workers <= 1 { return try items.map(work) }
    let state = ParallelState<R>(items.count)
    let done = DispatchGroup()
    for _ in 0 ..< workers {
        done.enter()
        let thread = Thread {
            while let index = state.take() {
                // Darwin's Foundation leaves temporary objects to the pool.
                #if canImport(ObjectiveC)
                autoreleasepool { state.finish(index, Result { try work(items[index]) }) }
                #else
                state.finish(index, Result { try work(items[index]) })
                #endif
            }
            done.leave()
        }
        // Code generation needs more than the 512 KB of a secondary thread.
        thread.stackSize = compilerStackSize
        thread.start()
    }
    done.wait()
    return try state.collect()
}

/// What `onCompilerStack` hands to its thread and back, one side at a time.
private final class StackCall<R>: @unchecked Sendable {
    let work: () throws -> R
    var result: Result<R, Error>?
    init(_ work: @escaping () throws -> R) { self.work = work }
}

/// Run `work` on a thread with the stack that the compiler needs, and wait for
/// it. The public entry points do: their caller can be a task or a test, whose
/// thread has 512 KB, less than one frame of the unoptimized emitter and what
/// it calls. The thread has no task-local values of the caller.
func onCompilerStack<R>(_ work: @escaping () throws -> R) throws -> R {
    let call = StackCall(work)
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        #if canImport(ObjectiveC)
        autoreleasepool { call.result = Result { try call.work() } }
        #else
        call.result = Result { try call.work() }
        #endif
        done.signal()
    }
    thread.stackSize = compilerStackSize
    thread.start()
    done.wait()
    return try call.result!.get()
}
