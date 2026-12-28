import Dispatch
import Foundation
import ShapeKit

// Prints what fixtures/swift/src/CheckObjects.java prints on the JVM, and then
// checks what only Swift does: letting go of objects, on many threads.

func show(_ name: String, _ call: () throws -> Any?) {
    do {
        print(name, text(try call()))
    } catch {
        print(name, "threw", error)
    }
}
/// As Java's `Arrays.deepToString` has it.
func text(_ value: Any?) -> String {
    guard let value else { return "null" }
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle == .optional { return mirror.children.first.map { text($0.value) } ?? "null" }
    if let list = value as? [Any?] { return "[" + list.map(text).joined(separator: ", ") + "]" }
    if let data = value as? Data { return text(data.map { Int8(bitPattern: $0) } as [Any?]) }
    return "\(value)"
}
func list(_ parts: Any?...) -> Any? { parts }

show("square") { try Square(3) }
show("bad") { try Square(-1) }
show("bad size") {
    do { return try Square(-7) } catch let error as JavaException { return try (error.object as? BadSize)?.size() }
}
show("circle") { list(try Circle(2), try Circle(), try Circle("1.5")) }
show("no number") { try Circle("x") }
show("constants") { list(try Shape.CORNERS, try Shape.KIND, try Shape.UNIT, try Named.PREFIX) }
show("made") { let before = try Shape.made; _ = try Square(1); return try Shape.made - before }
show("fields") {
    let square = try Square(4)
    let none = square.label
    square.label = "läbel"
    square.weight *= 2
    square.next = try Circle(3)
    square.marks[0] = 5
    return list(none, square.label, square.weight, square.next, square.side, square.next.next)
}
show("marks") { let square = try Square(4); let was = square.marks; square.marks = [7, 8, 9]; return list(was, square.marks) }

show("virtual") { let shape: Shape = try Shape.of(5); return list(try shape.name(), try shape.area(), try shape.title(), shape is Square) }
show("hidden") { let shape: Shape = try Shape.hidden(); return list(try shape.name(), try shape.area(), shape.className, shape is Circle) }
show("copy") {
    let circle = try Circle(2)
    let copy: Circle = try circle.copy()
    return list(copy, copy.isSame(as: circle), copy == circle, try Square(1) == circle)
}
show("copied") { let shape: Shape = try Circle(2); return try shape.copy().isSame(as: shape) }
show("static") { list(try Shape.of(2), try Circle.of(2)) }
show("interface") { let named: Named = try Named.of("cat"); return list(try named.name(), try named.title(), named.as(Shape.self) != nil) }
show("as named") { let named = try Square(2).as(Named.self)!; return list(try named.title(), named.as(Square.self) != nil) }
show("overloads") { let any = try AnyKind(); return list(try any.kind(Square(1)), try any.kind(Circle(1)), try AnyKind(Circle(1)).made, try AnyKind(Square(1)).made) }
show("compare") { list(try Square(2).compareTo(Circle(9)), try Square(1).hashValue == Square(1).hashValue) }
show("nobody") { try Values.nobody() }

show("enum") {
    let styles: [Shape.Style?] = try Shape.Style.values()
    return list(try Shape.Style.valueOf("DOTTED"), try Shape.Style.DOTTED.sign(), try Shape.Style.PLAIN.sign(), try Shape.Style.DOTTED.ordinal(), styles)
}
show("no constant") { try Shape.Style.valueOf("NONE") }
show("same constant") { try Shape.Style.valueOf("PLAIN").isSame(as: Shape.Style.PLAIN) }
show("builder") { try Shape.Builder().add("a").style(Shape.Style.DOTTED).add("b").add("c").build() }
show("hiding") { try Shape.Data_.Circle().outer(Circle(4)) }

show("booleans") { list(try Values.flip([true, false])) }
show("shorts") { list(try Values.shorts([-1, 300])) }
show("chars") { let text: String = try Values.chars("aé").map { "\($0) " }.joined(); return text + "55356 " }
show("sum") { list(try Values.sum([1, 2, 3]), try Values.sum([])) }
show("null sum") { try Values.sum(nil) }
show("longs") { list(try Values.longs(3), try Values.longs(0)) }
show("floats") { list(try Values.floats([1.5, -0.25])) }
show("doubles") { list(try Values.doubles([0.1]), try Values.doubles(nil)) }
show("pieces") { list(try Values.pieces([Data([1, 2]), nil, Data()])) }
show("grid") { list(try Values.grid([[1, 2], nil])) }
show("split") { list(try Values.split("a,ü,c")) }
show("join") { list(try Values.join(["a", nil]), try Values.join([]), try Values.join(nil)) }
show("sorted") { list(try Values.sorted([Square(3), Circle(1), Square(1)])) }
show("sorted null") { try Values.sorted([Square(3), nil]) }
show("objects") {
    let objects: [JavaObject?] = try Values.objects()
    return objects.map { object in
        guard let object else { return "null, " }
        return object.className == "[I" ? "[I, " : "\(object.className) \(object), "
    }.joined()
}

show("describe") {
    try Values.describe([
        "text", true, Int8(1), UInt16(65), Int16(2), Int32(3), Int64(4), Float(0.5), 0.25, Square(2), nil,
    ])
}
show("described lists") { try Values.describe([["a", "b"], [String](), ["k": Int32(1)]]).replacingOccurrences(of: "ArrayList", with: "ListN").replacingOccurrences(of: "LinkedHashMap", with: "Map1").replacingOccurrences(of: "ListN [a", with: "List12 [a") }
show("nothing") { list(try Values.describe([]), try Values.describe(nil)) }
show("same") {
    list(try Values.same("t"), try Values.same(Int32(5)), try Values.same(nil), try Values.same(1.5).as(Double.self),
         try Values.same(UInt16(120)).as(UInt16.self) == 120)
}
show("exactly") { let five: JavaObject = try Values.same(Int32(5)); return list(five.as(Int64.self) != nil, five.as(Int32.self) != nil) }
show("boxes") { list(try Values.half(8), try Values.half(7), try Values.half(nil), try Values.not(false), try Values.not(nil), try Values.boxes([1, nil])) }
show("length") { try Values.length("five!") }
show("larger") { list(try Values.larger("a", "b"), try Values.larger(Int32(3), Int32(2))) }
show("mixed") { try Values.larger("a", Int32(1)) }

show("words") { list(try Values.words("x y z"), try Values.words("")) }
show("live list") {
    let words: JavaList = try Values.words("a b")
    try words.add("c")
    try words.remove("a")
    return list(words, try words.size(), try words.get(1), try words.contains("b"), try words.indexOf("q"))
}
show("out of bounds") { try Values.words("a b").get(2) }
show("shapes") { try Values.shapes(3) }
show("iterator") {
    var circles = 0
    let iterator: JavaIterator = try Values.shapes(4).iterator()
    while try iterator.hasNext() { if try iterator.next() is Circle { circles += 1 } }
    return circles
}
show("lengths") { try Values.lengths(["one", "three"]) }
show("live map") {
    let map: JavaMap = try Values.lengths(["one"])
    try map.put("two", Int32(2))
    return list(map, try map.get("two"), try map.get("no"), try map.containsKey("one"), try map.size())
}
show("map") { try Values.show(["a": [Int32(1), 2], "b": []]) }
show("kinds") { list(try Values.kind(["a"]), try Values.kind(Set([Int32(1)]))) }
show("styles") { try Values.styles() }
show("total") { try Values.total([Square(2), Circle(1)]) }
show("range") { try Range_all() }
show("own list") {
    let words = try Words(["b", "a"])
    try words.add("c")
    return list(try words.joined(), try words.size(), words, try Values.length(words.get(0).as(String.self)))
}
func Range_all() throws -> [Int32] { try JavaRange(3, 6).array(of: Int32.self) }
print("---")

let lock = NSLock()
var problems = Set<String>()
func expect(_ condition: @autoclosure () throws -> Bool, _ what: @autoclosure () throws -> String) {
    var problem: String?
    do { if try !condition() { problem = try what() } } catch { problem = "\((try? what()) ?? ""): \(error)" }
    if let problem { lock.withLock { _ = problems.insert(problem) } }
}

// Copies of collections.
expect(try Values.words("x y z").array(of: String.self) == ["x", "y", "z"], "an array")
expect(try Values.shapes(2).array(of: Shape.self).map { $0 is Circle } == [false, true], "an array of shapes")
expect(try Values.lengths(["one", "three"]).dictionary(of: String.self, Int32.self) == ["one": 3, "three": 5], "a dictionary")
expect(try Values.styles().as(Set<Shape.Style>.self) == [Shape.Style.PLAIN, Shape.Style.DOTTED], "a set")
expect(try ["a": [Int32(1)]].toJava().as([String: [Int32]].self) == ["a": [1]], "nested collections")
expect(try "text".toJava().as([String].self) == nil, "a text is a list")
func thrown(_ call: () throws -> Void) -> String {
    do { try call(); return "nothing" } catch { return "\(error)" }
}
expect(thrown { _ = try Values.withNull().array(of: String.self) }
    == "java.lang.ClassCastException: element 1 is null and not String", "a null element")
expect(thrown { _ = try Values.words("a").array(of: Int32.self) }
    == "java.lang.ClassCastException: element 0 is java.lang.String and not Int32", "an element of another type")
// The same object, in more than one hand.
let unit: Shape = try Shape.UNIT
expect(try Shape.UNIT.isSame(as: unit) && Shape.UNIT !== unit, "one object is two")
expect(Set([unit, try Shape.UNIT, try Square(1), try Square(2)]).count == 2, "equal objects in a set")

// Java can free what Swift lets go of, and only that.
func watched(_ count: Int32) throws -> [JavaObject] {
    try (0 ..< count).map { try Values.watch(Square($0)) }
}
do {
    var kept = try watched(3000)
    expect(try Values.alive() == 3000, "objects that Swift has are gone")
    kept.removeSubrange(1000...)
    // The stacks of the calls before can still have a few.
    for _ in 0 ..< 10 where try Values.alive() > 1000 {}
    expect(try Values.alive() - 1000 < 10, "\(try Values.alive()) objects of 1000 are alive")
    for (index, object) in kept.enumerated() { expect((object as? Square)?.side == Int32(index), "an object changed") }
    kept = []
    for _ in 0 ..< 10 where try Values.alive() > 0 {}
    expect(try Values.alive() < 10, "\(try Values.alive()) objects are alive that nobody has")
    try Values.forget()
}

// `scripts/check-swift.sh` reads in the collector's log that these move. Not
// where it collects all the time, because there are many of them.
let rounds = Int(ProcessInfo.processInfo.environment["ROUNDS"] ?? "") ?? 200
if rounds >= 200 {
    let far = try Values.apart(500, 1000).array(of: Square.self)
    for _ in 0 ..< 3 { _ = try Values.alive() }
    // Others take the places where they were.
    for _ in 0 ..< 3 { _ = try Values.apart(1, 500_000) }
    for (index, square) in far.enumerated() { expect(square.side == Int32(index * 1000), "a square moved wrongly") }
}

// Objects that move while many threads make, use and drop references, some of
// them on threads that never call Java themselves.
let shared: JavaList = try Values.words("shared")
let drops = DispatchQueue(label: "drops", attributes: .concurrent)
final class Box: @unchecked Sendable { var objects: [Shape]; init(_ objects: [Shape]) { self.objects = objects } }
DispatchQueue.concurrentPerform(iterations: 8) { thread in
    var kept: [Square] = []
    for round in 0 ..< rounds {
        let number = Int32(thread * rounds + round)
        do {
            kept.append(try Values.among(number))
            if round % 5 == 0 {
                let list: JavaList = try Values.shapes(20)
                let box = Box(try list.array(of: Shape.self))
                expect(try box.objects.last?.area() == 1200, "a shape changed")
                drops.async { box.objects = [] }
            }
            if round % 50 == 49 { _ = try Values.alive() }
            if kept.count > 100 { kept.removeFirst(30) }
            expect(try shared.get(0) == "shared".toJava(), "a shared object changed")
        } catch { expect(false, "\(error)") }
    }
    for (index, square) in kept.enumerated() {
        expect(square.side == Int32(thread * rounds + rounds - kept.count + index), "a square moved wrongly")
    }
}
drops.sync(flags: .barrier) {}

for problem in problems.sorted() { print("problem:", problem) }
print(problems.isEmpty ? "objects ok" : "objects failed")
exit(problems.isEmpty ? 0 : 1)
