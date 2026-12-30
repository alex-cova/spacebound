import Foundation
import BuildSupport

/// Statistics gathered by the persistent backend worker pool.
struct BackendStats: Sendable {
    var clangProcesses = 0
    var irBatches = 0
    var irModules = 0
    var supportJobs = 0
    var maxBatchModules = 0
    var maxBatchBytes = 0
    var moduleTaskSeconds = 0.0
    var moduleFinalizeSeconds = 0.0
    var moduleCompileSeconds = 0.0
    var moduleLineTableSeconds = 0.0
    var moduleStoreSeconds = 0.0
    var supportTaskSeconds = 0.0
    var firstWorkStarted: Date?
    var lastWorkEnded: Date?
    var firstIRStarted: Date?
    var lastIREnded: Date?
}

/// Persistent backend workers for a build: a compile pool and a smaller
/// finalize pool.
///
/// Codegen submits each generated IR file directly into the live queue. The
/// compile workers form byte-balanced batches, run Clang batches (at most one
/// per worker), and hand finished objects to the finalize workers, which fill
/// line tables and publish cache entries while Clang compiles the next batch.
/// The threads stay alive for the whole build across module generation, IR
/// compilation and runtime/launcher support objects.
final class BackendExecutor: @unchecked Sendable {
    struct QueuedIR: Sendable {
        var job: ObjectCompiler.IRJob
        var bytes: Int
        var sequence: Int
    }

    struct SingleJob: Sendable {
        var language: ObjectCompiler.Language
        var digest: String
        var args: [String]
        var output: URL
        var sequence: Int
    }

    struct FinalizeBatch: Sendable {
        var jobs: [ObjectCompiler.IRJob]
        var sequence: Int
    }

    private enum CompileAction {
        case single(SingleJob)
        case batch([QueuedIR])
        case stop
        case wait
    }

    private enum FinalizeAction {
        case finalize(FinalizeBatch)
        case stop
        case wait
    }

    private let compiler: ObjectCompiler
    private let width: Int
    private let finalizeWidth: Int
    private let pipeline: Bool
    private let maxBatchModules: Int
    private let maxBatchBytes: Int
    private let compileGroup = DispatchGroup()
    private let finalizeGroup = DispatchGroup()
    private let condition = NSCondition()
    private var irQueue: [QueuedIR] = []
    private var irQueueBytes = 0
    private var supportQueue: [SingleJob] = []
    private var finalizeQueue: [FinalizeBatch] = []
    private var producersDone = false
    private var cancelled = false
    private var started = false
    private var compileWorkersStarted = 0
    private var finalizeWorkersStarted = 0
    private var compileWorkersExited = 0
    private var submittedCompileJobs = 0
    private var submittedFinalizeBatches = 0
    private var nextSequence = 0
    private var firstFailure: (sequence: Int, error: Error)?
    private var stats = BackendStats()

    init(
        compiler: ObjectCompiler, width: Int, expectedModules: Int,
        pipeline: Bool = true, maxBatchModules: Int? = nil, maxBatchBytes: Int? = nil
    ) {
        self.compiler = compiler
        self.width = cappedJobs(width)
        self.finalizeWidth = self.width == 1 ? 1 : min(2, self.width / 2)
        self.pipeline = pipeline
        let environment = ProcessInfo.processInfo.environment
        let envModules = environment["SPACEBOUND_CLANG_BATCH_MODULES"].flatMap(Int.init)
        let envBytes = environment["SPACEBOUND_CLANG_BATCH_BYTES"].flatMap(Int.init)
        // Aim for several batches per worker so a slow batch or module does
        // not leave a tail; large builds use the full 64-module batches.
        let automatic = min(64, max(16, (max(1, expectedModules) + self.width * 4 - 1) / (self.width * 4)))
        self.maxBatchModules = max(1, envModules ?? maxBatchModules ?? automatic)
        self.maxBatchBytes = max(1, envBytes ?? maxBatchBytes ?? (8 << 20))
    }

    func start() {
        condition.lock()
        guard !started else {
            condition.unlock()
            return
        }
        started = true
        if submittedCompileJobs > 0 {
            ensureCompileWorkersLocked()
        }
        condition.unlock()
    }

    private func estimatedIRBatchesLocked() -> Int {
        guard !irQueue.isEmpty else { return 0 }
        let byModules = (irQueue.count + maxBatchModules - 1) / maxBatchModules
        let byBytes = irQueueBytes <= 0 ? 1 : max(1, (irQueueBytes + maxBatchBytes - 1) / maxBatchBytes)
        return max(1, max(byModules, byBytes))
    }

    /// Start compile workers lazily: only as many as there is dispatchable
    /// work (batches or support jobs), up to `width`. A huge `-j` with three
    /// modules must not reserve three thousand threads, let alone ten
    /// thousand.
    private func ensureCompileWorkersLocked() {
        var work = supportQueue.count
        if !irQueue.isEmpty, producersDone || pipeline && shouldDispatchIRLocked() {
            work += estimatedIRBatchesLocked()
        }
        let wanted = min(width, min(submittedCompileJobs, work))
        while compileWorkersStarted < wanted {
            compileWorkersStarted += 1
            compileGroup.enter()
            let thread = Thread { [self] in
                defer { compileGroup.leave() }
                compileWorkerLoop()
            }
            // Line-table filling happens on these threads too; give them
            // the same room as codegen workers.
            thread.stackSize = 16 << 20
            thread.start()
        }
    }

    private func ensureFinalizeWorkersLocked() {
        let wanted = min(finalizeWidth, submittedFinalizeBatches)
        while finalizeWorkersStarted < wanted {
            finalizeWorkersStarted += 1
            finalizeGroup.enter()
            let thread = Thread { [self] in
                defer { finalizeGroup.leave() }
                finalizeWorkerLoop()
            }
            thread.stackSize = 16 << 20
            thread.start()
        }
    }

    @discardableResult
    func submitIR(_ job: ObjectCompiler.IRJob, bytes: Int) -> Int {
        condition.lock()
        let sequence = nextSequence
        nextSequence += 1
        submittedCompileJobs += 1
        irQueue.append(QueuedIR(job: job, bytes: bytes, sequence: sequence))
        irQueueBytes += bytes
        if started {
            ensureCompileWorkersLocked()
        }
        if pipeline && shouldDispatchIRLocked() {
            condition.broadcast()
        }
        condition.unlock()
        return sequence
    }

    @discardableResult
    func submitSingle(
        language: ObjectCompiler.Language, digest: String, args: [String], output: URL
    ) -> Int {
        condition.lock()
        let sequence = nextSequence
        nextSequence += 1
        submittedCompileJobs += 1
        supportQueue.append(SingleJob(
            language: language, digest: digest, args: args, output: output,
            sequence: sequence))
        if started {
            ensureCompileWorkersLocked()
        }
        condition.broadcast()
        condition.unlock()
        return sequence
    }

    /// No more work will be submitted. Workers drain the queues and exit.
    func finishProducing() {
        condition.lock()
        producersDone = true
        if submittedCompileJobs > 0 {
            ensureCompileWorkersLocked()
        }
        condition.broadcast()
        condition.unlock()
    }

    /// Stop accepting work, discard queued work and join every worker.
    func abort() {
        condition.lock()
        producersDone = true
        cancelled = true
        irQueue.removeAll()
        irQueueBytes = 0
        supportQueue.removeAll()
        finalizeQueue.removeAll()
        condition.broadcast()
        condition.unlock()
        compileGroup.wait()
        finalizeGroup.wait()
    }

    /// Drain the queues and wait for every worker. Throws the first job error
    /// in submission order, matching the deterministic parallel-map behavior.
    func wait() throws -> BackendStats {
        finishProducing()
        compileGroup.wait()
        finalizeGroup.wait()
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

    private func shouldDispatchIRLocked() -> Bool {
        guard !irQueue.isEmpty else { return false }
        return producersDone || irQueue.count >= maxBatchModules || irQueueBytes >= maxBatchBytes
    }

    /// Take one batch from the live queue. When there is a backlog, pick
    /// evenly-spaced sizes across the queued IR files so every batch gets a
    /// mix of small and large modules instead of a long batch of all large
    /// ones. The byte cap bounds each Clang process while never dropping a
    /// module (a single oversized module always forms its own batch).
    private func takeIRBatchLocked() -> [QueuedIR]? {
        guard shouldDispatchIRLocked() else { return nil }
        if irQueue.count <= maxBatchModules && irQueueBytes <= maxBatchBytes {
            let batch = irQueue
            irQueue.removeAll(keepingCapacity: true)
            irQueueBytes = 0
            return batch
        }
        let ordered = irQueue.enumerated().sorted { left, right in
            if left.element.bytes != right.element.bytes {
                return left.element.bytes > right.element.bytes
            }
            return left.element.sequence < right.element.sequence
        }
        var count = min(maxBatchModules, ordered.count)
        while count > 1 {
            var total = 0
            for index in 0 ..< count {
                let position = index * (ordered.count - 1) / (count - 1)
                total += ordered[position].element.bytes
            }
            if total <= maxBatchBytes { break }
            count -= 1
        }
        var selected: Set<Int> = []
        if count == 1 {
            let fit = ordered.first { $0.element.bytes <= maxBatchBytes } ?? ordered.last!
            selected.insert(fit.offset)
        } else {
            for index in 0 ..< count {
                let position = index * (ordered.count - 1) / (count - 1)
                selected.insert(ordered[position].offset)
            }
        }
        var batch: [QueuedIR] = []
        batch.reserveCapacity(selected.count)
        var remaining: [QueuedIR] = []
        remaining.reserveCapacity(irQueue.count - selected.count)
        for (offset, item) in irQueue.enumerated() {
            if selected.contains(offset) {
                batch.append(item)
                irQueueBytes -= item.bytes
            } else {
                remaining.append(item)
            }
        }
        irQueue = remaining
        batch.sort { $0.sequence < $1.sequence }
        return batch
    }

    private func takeCompileActionLocked() -> CompileAction {
        if firstFailure != nil || cancelled { return .stop }
        if !supportQueue.isEmpty {
            return .single(supportQueue.removeFirst())
        }
        if let batch = takeIRBatchLocked() {
            return .batch(batch)
        }
        if producersDone && irQueue.isEmpty && supportQueue.isEmpty {
            return .stop
        }
        return .wait
    }

    private func takeFinalizeActionLocked() -> FinalizeAction {
        if firstFailure != nil || cancelled { return .stop }
        if !finalizeQueue.isEmpty {
            return .finalize(finalizeQueue.removeFirst())
        }
        if producersDone && compileWorkersExited == compileWorkersStarted && finalizeQueue.isEmpty {
            return .stop
        }
        return .wait
    }

    private func compileWorkerLoop() {
        while true {
            condition.lock()
            let action = takeCompileActionLocked()
            switch action {
            case .stop:
                if producersDone && firstFailure == nil && !cancelled {
                    compileWorkersExited += 1
                    if compileWorkersExited == compileWorkersStarted { condition.broadcast() }
                }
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
                    try compiler.build(
                        language: job.language, digest: job.digest,
                        args: job.args, output: job.output)
                } catch {
                    recordFailure(sequence: job.sequence, error)
                }
                let ended = Date()
                condition.lock()
                stats.supportJobs += 1
                stats.clangProcesses += 1
                stats.supportTaskSeconds += ended.timeIntervalSince(started)
                recordEndLocked(ended, ir: false)
                condition.unlock()
            case .batch(let batch):
                let started = Date()
                recordStartLocked(started, ir: true)
                condition.unlock()
                var raw = ObjectCompiler.RawIRBatch(processInvocations: 1)
                do {
                    raw = try compiler.compileIRBatchRaw(
                        batch.map(\.job),
                        workingDirectory: batch[0].job.input.deletingLastPathComponent())
                } catch {
                    let sequence = batch.map(\.sequence).min() ?? 0
                    recordFailure(sequence: sequence, error)
                }
                let compiledAt = Date()
                condition.lock()
                stats.irBatches += 1
                stats.irModules += batch.count
                stats.maxBatchModules = max(stats.maxBatchModules, batch.count)
                stats.maxBatchBytes = max(
                    stats.maxBatchBytes, batch.reduce(0) { $0 + $1.bytes })
                stats.clangProcesses += raw.processInvocations
                stats.moduleCompileSeconds += raw.compileSeconds
                stats.moduleTaskSeconds += compiledAt.timeIntervalSince(started)
                if raw.needsFinalize && firstFailure == nil && !cancelled {
                    finalizeQueue.append(FinalizeBatch(
                        jobs: batch.map(\.job),
                        sequence: batch.map(\.sequence).min() ?? 0))
                    submittedFinalizeBatches += 1
                    ensureFinalizeWorkersLocked()
                    condition.broadcast()
                } else {
                    recordEndLocked(compiledAt, ir: true)
                }
                condition.unlock()
            }
        }
    }

    private func finalizeWorkerLoop() {
        while true {
            condition.lock()
            let action = takeFinalizeActionLocked()
            switch action {
            case .stop:
                condition.unlock()
                return
            case .wait:
                condition.wait()
                condition.unlock()
            case .finalize(let task):
                condition.unlock()
                let started = Date()
                do {
                    let result = try compiler.finalizeIRBatch(task.jobs)
                    let ended = Date()
                    condition.lock()
                    let elapsed = ended.timeIntervalSince(started)
                    stats.moduleFinalizeSeconds += elapsed
                    stats.moduleTaskSeconds += elapsed
                    stats.moduleLineTableSeconds += result.lineTableSeconds
                    stats.moduleStoreSeconds += result.storeSeconds
                    recordEndLocked(ended, ir: true)
                    condition.unlock()
                } catch {
                    recordFailure(sequence: task.sequence, error)
                }
            }
        }
    }
}
