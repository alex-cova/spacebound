import Foundation
import BuildSupport

/// Statistics gathered by the persistent backend worker pool.
struct BackendStats: Sendable {
    var clangProcesses = 0
    var irModules = 0
    var supportJobs = 0
    var moduleTaskSeconds = 0.0
    var moduleCompileSeconds = 0.0
    var parseSeconds = 0.0
    var optimizeSeconds = 0.0
    var emitSeconds = 0.0
    var moduleLineTableSeconds = 0.0
    var moduleStoreSeconds = 0.0
    var supportTaskSeconds = 0.0
    /// What Clang took for each support job, by the path of its object.
    var singleSeconds: [String: Double] = [:]
    var firstWorkStarted: Date?
    var lastWorkEnded: Date?
    var firstIRStarted: Date?
    var lastIREnded: Date?
}

/// Persistent backend workers for a build.
///
/// Code generation submits the IR of each module into the live queue, and the
/// workers compile one module after another, each with an LLVM compiler of its
/// own. They also run Clang for the runtime and the launcher. The threads stay
/// alive for the whole build.
final class BackendExecutor: @unchecked Sendable {
    struct QueuedIR: Sendable {
        var job: ObjectCompiler.IRJob
        var sequence: Int
    }

    struct SingleJob: Sendable {
        var language: ObjectCompiler.Language
        var digest: String
        var args: [String]
        var output: URL
        var sequence: Int
    }

    private enum Action {
        case single(SingleJob)
        case ir(QueuedIR)
        case stop
        case wait
    }

    private let compiler: ObjectCompiler
    private let width: Int
    private let pipeline: Bool
    private let maxQueuedBytes: Int
    private let group = DispatchGroup()
    private let condition = NSCondition()
    private var irQueue: [QueuedIR] = []
    /// Where the next module is, so that taking one does not move the rest.
    private var irHead = 0
    private var queuedBytes = 0
    private var supportQueue: [SingleJob] = []
    private var producersDone = false
    private var cancelled = false
    private var started = false
    private var workersStarted = 0
    private var submittedJobs = 0
    private var nextSequence = 0
    private var firstFailure: (sequence: Int, error: Error)?
    private var stats = BackendStats()

    /// With `pipeline`, workers compile while modules are still generated, and
    /// generation waits when more than `maxQueuedBytes` of IR wait for them.
    /// Without it, they start on the modules once all are there.
    init(compiler: ObjectCompiler, width: Int, pipeline: Bool = true, maxQueuedBytes: Int = 64 << 20) {
        self.compiler = compiler
        self.width = cappedJobs(width)
        self.pipeline = pipeline
        self.maxQueuedBytes = max(1, maxQueuedBytes)
    }

    func start() {
        condition.lock()
        defer { condition.unlock() }
        guard !started else { return }
        started = true
        ensureWorkersLocked()
    }

    private var waitingIR: Int { irQueue.count - irHead }

    /// Start workers lazily: only as many as there is work for, up to `width`.
    /// A huge `-j` with three modules must not reserve thousands of threads.
    private func ensureWorkersLocked() {
        var work = supportQueue.count
        if pipeline || producersDone { work += waitingIR }
        let wanted = min(width, min(submittedJobs, work))
        while workersStarted < wanted {
            workersStarted += 1
            group.enter()
            let thread = Thread { [self] in
                defer { group.leave() }
                workerLoop()
            }
            // LLVM recurses deeply on large functions.
            thread.stackSize = 16 << 20
            thread.start()
        }
    }

    @discardableResult
    func submitIR(_ job: ObjectCompiler.IRJob) -> Int {
        condition.lock()
        defer { condition.unlock() }
        while started && pipeline && waitingIR > 0 && queuedBytes + job.ir.count > maxQueuedBytes
            && firstFailure == nil && !cancelled
        {
            condition.wait()
        }
        let sequence = nextSequence
        nextSequence += 1
        // The build fails anyway.
        if firstFailure != nil || cancelled { return sequence }
        submittedJobs += 1
        irQueue.append(QueuedIR(job: job, sequence: sequence))
        queuedBytes += job.ir.count
        if started { ensureWorkersLocked() }
        condition.broadcast()
        return sequence
    }

    @discardableResult
    func submitSingle(
        language: ObjectCompiler.Language, digest: String, args: [String], output: URL
    ) -> Int {
        condition.lock()
        defer { condition.unlock() }
        let sequence = nextSequence
        nextSequence += 1
        submittedJobs += 1
        supportQueue.append(SingleJob(
            language: language, digest: digest, args: args, output: output,
            sequence: sequence))
        if started { ensureWorkersLocked() }
        condition.broadcast()
        return sequence
    }

    /// No more work will be submitted. Workers drain the queues and exit.
    func finishProducing() {
        condition.lock()
        producersDone = true
        started = true
        ensureWorkersLocked()
        condition.broadcast()
        condition.unlock()
    }

    /// Stop accepting work, discard queued work and join every worker.
    func abort() {
        condition.lock()
        producersDone = true
        cancelled = true
        irQueue.removeAll()
        irHead = 0
        queuedBytes = 0
        supportQueue.removeAll()
        condition.broadcast()
        condition.unlock()
        group.wait()
    }

    /// Drain the queues and wait for every worker. Throws the first job error
    /// in submission order, matching the deterministic parallel-map behavior.
    func wait() throws -> BackendStats {
        finishProducing()
        group.wait()
        condition.lock()
        let result = stats
        let failure = firstFailure
        condition.unlock()
        if let failure { throw failure.error }
        return result
    }

    private func recordFailure(sequence: Int, _ error: Error) {
        condition.lock()
        if firstFailure == nil || sequence < firstFailure!.sequence {
            firstFailure = (sequence, error)
        }
        condition.broadcast()
        condition.unlock()
    }

    private func recordStartLocked(_ date: Date, ir: Bool) {
        if stats.firstWorkStarted == nil { stats.firstWorkStarted = date }
        if ir, stats.firstIRStarted == nil { stats.firstIRStarted = date }
    }

    private func recordEndLocked(_ date: Date, ir: Bool) {
        if date > (stats.lastWorkEnded ?? .distantPast) { stats.lastWorkEnded = date }
        if ir, date > (stats.lastIREnded ?? .distantPast) { stats.lastIREnded = date }
    }

    private func takeActionLocked() -> Action {
        if firstFailure != nil || cancelled { return .stop }
        if !supportQueue.isEmpty {
            return .single(supportQueue.removeFirst())
        }
        if waitingIR > 0, pipeline || producersDone {
            let next = irQueue[irHead]
            irHead += 1
            queuedBytes -= next.job.ir.count
            // Let go of the IR of the modules that were taken.
            if irHead > 64, irHead * 2 > irQueue.count {
                irQueue.removeFirst(irHead)
                irHead = 0
            }
            // The producer can be waiting for room.
            condition.broadcast()
            return .ir(next)
        }
        return producersDone ? .stop : .wait
    }

    private func workerLoop() {
        var llvm: LLVMCompiler?
        while true {
            condition.lock()
            let action = takeActionLocked()
            switch action {
            case .stop:
                condition.unlock()
                return
            case .wait:
                condition.wait()
                condition.unlock()
            case .single(let job):
                let started = Date()
                recordStartLocked(started, ir: false)
                condition.unlock()
                do {
                    let build = { [compiler] in
                        try compiler.build(
                            language: job.language, digest: job.digest,
                            args: job.args, output: job.output)
                    }
                    if let trace = BuildTrace.shared {
                        try trace.span("clang-job", job.output.lastPathComponent) { try build() }
                    } else {
                        try build()
                    }
                } catch {
                    recordFailure(sequence: job.sequence, error)
                }
                let ended = Date()
                condition.lock()
                stats.supportJobs += 1
                stats.clangProcesses += 1
                stats.supportTaskSeconds += ended.timeIntervalSince(started)
                stats.singleSeconds[job.output.path] = ended.timeIntervalSince(started)
                recordEndLocked(ended, ir: false)
                condition.unlock()
            case .ir(let queued):
                let started = Date()
                recordStartLocked(started, ir: true)
                condition.unlock()
                var result = ObjectCompiler.IRResult()
                // Darwin's Foundation leaves temporary objects to the pool.
                func compile() {
                    do {
                        try BuildCancellation.shared.check()
                        if let trace = BuildTrace.shared {
                            result = try trace.span("ir-job", queued.job.name, [String(queued.job.ir.count)]) {
                                try compiler.compileIR(queued.job, llvm: &llvm)
                            }
                        } else {
                            result = try compiler.compileIR(queued.job, llvm: &llvm)
                        }
                    } catch {
                        recordFailure(sequence: queued.sequence, error)
                    }
                }
                #if canImport(ObjectiveC)
                autoreleasepool { compile() }
                #else
                compile()
                #endif
                let ended = Date()
                condition.lock()
                stats.irModules += 1
                stats.moduleCompileSeconds += result.compileSeconds
                stats.parseSeconds += result.parseSeconds
                stats.optimizeSeconds += result.optimizeSeconds
                stats.emitSeconds += result.emitSeconds
                stats.moduleLineTableSeconds += result.lineTableSeconds
                stats.moduleStoreSeconds += result.storeSeconds
                stats.moduleTaskSeconds += ended.timeIntervalSince(started)
                recordEndLocked(ended, ir: true)
                condition.unlock()
            }
        }
    }
}
