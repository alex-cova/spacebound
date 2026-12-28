import Demo
import Dispatch
import Foundation

// Prints what fixtures/swift/src/Check.java prints on the JVM, and then checks
// what only a program with threads of its own can do.

func show(_ name: String, _ call: () throws -> Any?) {
    do {
        let value = try call()
        print(name, value.map { "\($0)" } ?? "null")
    } catch let error as JavaException {
        print(name, "threw", error.classNames.joined(separator: " < "))
        print("  message", error.message ?? "null")
        // Not the calls around the library, which are other ones on the JVM.
        for line in error.stackTrace.split(separator: "\n")
        where line.contains("at demo.") || !line.contains("\tat ") && !line.contains("... ") {
            print("  " + line.trimmingCharacters(in: .whitespaces))
        }
    } catch {
        print(name, "threw something else: \(error)")
    }
}
func hex(_ data: Data?) -> String? { data.map { $0.map { String(format: "%02x", $0) }.joined() } }

show("not") { try Numbers.not(true) }
show("not") { try Numbers.not(false) }
show("byte") { try Numbers.next(Int8.max) }
show("short") { try Numbers.next(Int16.max) }
show("char") { try Numbers.next(UInt16.max) }
show("char") { try Numbers.next(UInt16(0x7FFF)) }
show("int") { try Numbers.next(Int32.max) }
show("long") { try Numbers.next(Int64.max) }
show("float") { try Numbers.half(Float(0.5)) }
show("double") { try Numbers.half(-0.25) }
show("infinite") { try Numbers.half(Double.infinity) == .infinity }
show("nan") { try Numbers.half(Float.nan).isNaN }
show("divide") { try Numbers.divide(7, -2) }
show("divide") { try Numbers.divide(7, 0) }
show("all") { try Numbers.all(true, -1, -2, 0x41, -3, 1 << 40, 1.5, -2.25, "é", Data([1, 2, 3]), -4) }
show("count") { for _ in 0 ..< 5 { try Numbers.count() }; return try Numbers.counted() }

for text in ["", "plain", "ñandú", "🎄 tree", "zero\0inside"] {
    show("same") { try demo_Texts.same(text) }
    show("length") { try demo_Texts.length(text) }
}
show("null") { try demo_Texts.same(nil) }
show("null") { try demo_Texts.length(nil) }
show("wrap") { try demo_Texts.wrap("text") }
show("join") { try demo_Texts.join("a", nil, "c") }
show("upper") { try demo_Texts.upper("straße") }
show("half") { let half: String = try demo_Texts.half("🎄"); return half.unicodeScalars.allSatisfy { $0 == "\u{FFFD}" } }
show("format") { try demo_Texts.format("x", 2.0 / 3) }
show("words") { try demo_Texts.words("the cat and The dog and the end") }
show("init") { try demo_Texts.`init`("it") }
show("func") { try demo_Texts.func("a", "b") }
show("dollar") { try demo_Texts._dollar("$") }
show("other") { try other_Texts.same("text") }

show("bytes") { hex(try Bytes.same(Data([0, 127, 128, 255]))) }
show("bytes") { hex(try Bytes.same(Data())) }
show("bytes") { hex(try Bytes.same(nil)) }
show("bytes") { hex(try Bytes.none()) }
let given = Data([1, 2, 3])
show("reversed") { hex(try Bytes.reversed(given))! + " " + hex(given)! }
show("slice") { hex(try Bytes.reversed(Data([9, 1, 2, 3, 9])[1 ..< 4])) }
show("zip") { try Bytes.unzip(try Bytes.zip(String(repeating: "zip ", count: 1000))).count }

show("no message") { try Failures.withoutMessage() }
show("own") { try Failures.own(7) }
show("rude") { hex(try Failures.rude()) }
show("open") { try Failures.open("/no/such/file"); return nil }
show("nothing") { try Failures.nothing(nil) }
show("element") { try Failures.element(3) }
do {
    _ = try Failures.deep(0)
} catch let error as JavaException {
    print("deep", error.className, error.isInstance(of: "java.lang.Error"), error.isInstance(of: "java.lang.Exception"))
}
show("broken") { try Broken.value() }
show("broken") { try Broken.value() }
show("still") { try Numbers.next(Int32(1)) }
show("pool") { try Work.pool(40) }
show("name") { try Work.threadName() }
print("---")

let failures = NSLock()
var problems: [String] = []
func expect(_ condition: @autoclosure () throws -> Bool, _ what: @autoclosure () -> String) {
    let right = (try? condition()) ?? false
    guard !right else { return }
    failures.lock()
    problems.append(what())
    failures.unlock()
}

// Two libraries, each with a runtime, a heap and statics of its own.
expect(try SecondLibrary.count() == 1, "the libraries share a static field")
expect(try Numbers.counted() == 5, "the libraries share a static field")

// Threads that come and go, and some that stay, during collections.
func run(threads: Int, stack: Int = 1 << 20, _ body: @escaping (Int) throws -> Void) {
    let group = DispatchGroup()
    for number in 0 ..< threads {
        group.enter()
        let thread = Thread {
            do { try body(number) } catch { expect(false, "\(error)") }
            group.leave()
        }
        thread.stackSize = stack
        thread.start()
    }
    group.wait()
}
let rounds = Int(ProcessInfo.processInfo.environment["ROUNDS"] ?? "") ?? 200
let before = try Work.total()
let threadsBefore = try Work.threads()
for _ in 0 ..< 3 {
    run(threads: 8) { number in
        expect(try Work.alive(), "a thread is not alive")
        expect(try Work.threadName().hasPrefix("Thread-"), "a thread has no name")
        for round in 1 ... rounds {
            expect(try Work.mine() == Int32(round), "a thread-local value is wrong")
            let seed = "t\(number)-\(round)-"
            let text: String = try Work.churn(seed, 60)
            expect(text.hasPrefix(seed) && text.hasSuffix("\(seed)59"), "churn made \(text)")
            let bytes = Data((0 ..< round % 100).map { UInt8($0) })
            expect(try Bytes.same(bytes) == bytes, "bytes changed")
            if round % 50 == 0 { try Work.collect() }
        }
    }
}
expect(try Work.total() - before == Int32(3 * 8 * rounds), "calls are missing")
// The threads that ended are gone for Java too, soon.
for _ in 0 ..< 100 where try Work.threads() > threadsBefore { Thread.sleep(forTimeInterval: 0.05) }
expect(try Work.threads() <= threadsBefore, "ended threads are still there")

// An object that only Java holds outlives the calls that made it.
for index in 0 ..< 100 { expect(try Work.keep("kept \(index)") == Int32(index + 1), "keep") }
try Work.collect()
for index in 0 ..< 100 { expect(try Work.kept(Int32(index)) == "kept \(index)", "kept \(index) is gone") }

// A thread that sleeps in Java or is busy in Swift doesn't hold a collection up.
let slept = DispatchSemaphore(value: 0)
Thread { try? Work.pause(1500); slept.signal() }.start()
let busy = DispatchSemaphore(value: 0)
Thread {
    _ = try? Work.mine()
    busy.signal()
    let end = Date() + 1.5
    while Date() < end {}
    slept.signal()
}.start()
busy.wait()
let started = Date()
for _ in 0 ..< 5 { try Work.collect() }
expect(Date().timeIntervalSince(started) < 1, "a collection waited for a thread in Swift")
slept.wait()
slept.wait()

// The small stacks of Dispatch and of Swift's tasks.
DispatchQueue.concurrentPerform(iterations: 64) { index in
    expect((try? Work.churn("d\(index)-", 200)) != nil, "dispatch")
    // Not on the 8 MB of the main thread, which each forced collection would read.
    guard !Thread.isMainThread else { return }
    do { _ = try Failures.deep(0); expect(false, "no overflow") } catch {
        expect((error as? JavaException)?.className == "java.lang.StackOverflowError", "\(error)")
    }
}
let tasks = DispatchSemaphore(value: 0)
Task.detached {
    await withTaskGroup(of: Bool.self) { group in
        for index in 0 ..< 64 {
            group.addTask { (try? Work.churn("s\(index)-", 200))?.hasSuffix("s\(index)-199") == true }
        }
        for await right in group { expect(right, "a task") }
    }
    tasks.signal()
}
tasks.wait()

for problem in Set(problems).sorted() { print("problem:", problem) }
print(problems.isEmpty ? "threads ok" : "threads failed")
exit(problems.isEmpty ? 0 : 1)
