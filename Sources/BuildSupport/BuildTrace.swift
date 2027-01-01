import Foundation
#if canImport(Darwin)
import Darwin

/// A diagnostic record of one build: what the main thread did and for how long,
/// what workers and subprocesses did meanwhile, and what each of these used.
///
/// Off unless `SPACEBOUND_TRACE` names a file; every call site is then a test
/// for nil. Nothing here changes what a build makes.
///
/// The phases of the main thread follow one another without overlapping, and
/// the main thread waits for all parallel work, so their wall times are the
/// critical path of the build and add up to it.
public final class BuildTrace: @unchecked Sendable {
    public static let shared: BuildTrace? = ProcessInfo.processInfo.environment["SPACEBOUND_TRACE"]
        .map { BuildTrace(path: $0) }

    /// Keep the temporary directory of the build, so that its objects and
    /// generated sources can be looked at afterwards.
    public static let keepsTemporaries = ProcessInfo.processInfo.environment["SPACEBOUND_TRACE_KEEP_TEMP"] != nil

    private struct Sample {
        var wall: Double
        var threadCPU: Double
        var processCPU: Double
        var childCPU: Double
        var footprint: Int
        var peakFootprint: Int
        var diskRead: Int
        var diskWritten: Int
    }

    private let path: String
    private let lock = NSLock()
    private let origin = BuildTrace.clock(CLOCK_MONOTONIC)
    private var records: [[String: Any]] = []
    private var counters: [String: Double] = [:]
    private var phaseName = "start"
    private var phaseStart: Sample

    private init(path: String) {
        self.path = path
        phaseStart = Sample(
            wall: 0, threadCPU: 0, processCPU: 0, childCPU: 0, footprint: 0, peakFootprint: 0,
            diskRead: 0, diskWritten: 0)
    }

    private static func clock(_ id: clockid_t) -> Double {
        var time = timespec()
        clock_gettime(id, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
    }

    private static func cpu(_ who: Int32) -> Double {
        var usage = rusage()
        getrusage(who, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private func sample() -> Sample {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return Sample(
            wall: Self.clock(CLOCK_MONOTONIC) - origin, threadCPU: Self.clock(CLOCK_THREAD_CPUTIME_ID),
            processCPU: Self.cpu(RUSAGE_SELF), childCPU: Self.cpu(RUSAGE_CHILDREN),
            footprint: Int(info.ri_phys_footprint), peakFootprint: Int(info.ri_lifetime_max_phys_footprint),
            diskRead: Int(info.ri_diskio_bytesread), diskWritten: Int(info.ri_diskio_byteswritten))
    }

    /// End the phase of the main thread and start the one named. Only the
    /// thread that runs the build calls this.
    public func phase(_ name: String) {
        let now = sample()
        lock.lock()
        defer { lock.unlock() }
        records.append([
            "kind": "phase", "name": phaseName, "start": phaseStart.wall, "wall": now.wall - phaseStart.wall,
            "main_thread_cpu": now.threadCPU - phaseStart.threadCPU,
            "process_cpu": now.processCPU - phaseStart.processCPU,
            "child_cpu": now.childCPU - phaseStart.childCPU,
            "footprint_end": now.footprint, "peak_footprint": now.peakFootprint,
            "disk_read": now.diskRead - phaseStart.diskRead,
            "disk_written": now.diskWritten - phaseStart.diskWritten,
        ])
        phaseName = name
        phaseStart = now
    }

    /// Work that overlaps the phases: one job of a worker, or one subprocess.
    public func span<T>(_ kind: String, _ name: String, _ detail: [String] = [], _ body: () throws -> T) rethrows -> T {
        let start = Self.clock(CLOCK_MONOTONIC) - origin
        let cpu = Self.clock(CLOCK_THREAD_CPUTIME_ID)
        defer {
            let record: [String: Any] = [
                "kind": kind, "name": name, "detail": detail, "start": start,
                "wall": Self.clock(CLOCK_MONOTONIC) - origin - start,
                "thread_cpu": Self.clock(CLOCK_THREAD_CPUTIME_ID) - cpu,
                "thread": Int(pthread_mach_thread_np(pthread_self())),
            ]
            lock.withLock { records.append(record) }
        }
        return try body()
    }

    /// Add up something that happens too often to record each time.
    public func add(_ name: String, _ amount: Double = 1) {
        lock.withLock { counters[name, default: 0] += amount }
    }

    /// Time something that happens too often to record each time. The sum is
    /// of all threads, so it is no wall time of the build.
    public func time<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        let wall = Self.clock(CLOCK_MONOTONIC)
        let cpu = Self.clock(CLOCK_THREAD_CPUTIME_ID)
        defer {
            let wallSpent = Self.clock(CLOCK_MONOTONIC) - wall
            let cpuSpent = Self.clock(CLOCK_THREAD_CPUTIME_ID) - cpu
            lock.withLock {
                counters[name + ".calls", default: 0] += 1
                counters[name + ".thread_wall", default: 0] += wallSpent
                counters[name + ".thread_cpu", default: 0] += cpuSpent
            }
        }
        return try body()
    }

    public func finish() {
        phase("end")
        lock.lock()
        defer { lock.unlock() }
        let trace: [String: Any] = ["records": records, "counters": counters]
        guard let data = try? JSONSerialization.data(withJSONObject: trace, options: [.sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }
}
#else
/// Traces are made on macOS only.
public final class BuildTrace: Sendable {
    public static let shared: BuildTrace? = nil
    public static let keepsTemporaries = false
    public func phase(_ name: String) {}
    public func span<T>(_ kind: String, _ name: String, _ detail: [String] = [], _ body: () throws -> T) rethrows -> T {
        try body()
    }
    public func add(_ name: String, _ amount: Double = 1) {}
    public func time<T>(_ name: String, _ body: () throws -> T) rethrows -> T { try body() }
    public func finish() {}
}
#endif
