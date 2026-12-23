import Dispatch
import Foundation

/// Run `work` over `items` with at most `width` in flight, collecting
/// results in input order. Batches run sequentially and results append in
/// index order, so output and the first reported error are deterministic;
/// a failure stops later batches from starting (in-flight work in the
/// failing batch still finishes, into the temp dir only).
private final class ParallelBox<R: Sendable>: @unchecked Sendable {
    var values: [Result<R, Error>?]
    init(_ n: Int) { values = Array(repeating: nil, count: n) }
}

func parallelMap<T: Sendable, R: Sendable>(
    items: [T], width: Int, work: @Sendable @escaping (T) throws -> R
) throws -> [R] {
    let step = max(1, width)
    let box = ParallelBox<R>(items.count)
    let lock = NSLock()
    var out: [R] = []
    out.reserveCapacity(items.count)
    for base in stride(from: 0, to: items.count, by: step) {
        let end = min(base + step, items.count)
        DispatchQueue.concurrentPerform(iterations: end - base) { k in
            let i = base + k
            let result: Result<R, Error>
            do {
                result = .success(try work(items[i]))
            } catch {
                result = .failure(error)
            }
            lock.withLock { box.values[i] = result }
        }
        for i in base ..< end {
            switch box.values[i] {
            case .success(let value):
                out.append(value)
            case .failure(let error):
                throw error
            case nil:
                fatalError("parallelMap: missing result for item \(i)")
            }
        }
    }
    return out
}
