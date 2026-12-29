import Adv

print("apply", try Api.apply({ a, b in a * b }, 6, 7))

final class AdderImpl: AdderProtocolDelegate {
    func add(_ arg0: Int32, _ arg1: Int32) throws -> Int32 { arg0 + arg1 }
    func label(_ arg0: String?) throws -> String? { "L:" + (arg0 ?? "") }
    func twice(_ arg0: Int32) throws -> Int32 { arg0 * 3 }
}
print("adder", (try Api.useAdder(AdderImpl(), 4))!)

var ran = false
try Api.run { ran = true }
print("run", ran)

let box = try Box<String>("one")
print("box", try box.get() ?? "nil")
try box.set("two")
print("box", try box.get() ?? "nil")
print("id", (try Box<Int32>.id(Int32(41))) ?? -1)

let greeted = try Api.greet({ value in
    guard let text = value?.as(String.self) else { return nil }
    return try (text + "!").toJava()
}, "hi")
print("greet", greeted ?? "nil")

let elapsed = try await runAsync()
print("async", elapsed >= 20)

func runAsync() async throws -> Int64 {
    try await Api.sleep(25)
}
