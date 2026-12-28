import Foundation
import TextTools

let slug: String = try Text.slug("Crème Brûlée, twice!")
print(slug)
print(try Text.wordCounts("the cat and the dog")!)

let digest: Data = try Text.sha256(Data("hello".utf8))
print(digest.map { String(format: "%02x", $0) }.joined())
print(try Text.utf16("hé")!.count, "bytes")

// A Java exception is a Swift error.
do {
    print(try Text.parse("twelve"))
} catch let error as JavaException {
    print("\(error.className): \(error.message ?? "")")
    print(error.isInstance(of: "java.lang.IllegalArgumentException"))
}

// Any thread can call.
let slugs = await withTaskGroup(of: String.self) { group in
    for number in 1 ... 4 {
        group.addTask { (try? Text.slug("Task \(number)")) ?? "failed" }
    }
    return await group.reduce(into: []) { $0.append($1) }
}
print(slugs.sorted().joined(separator: " "))

// A Java class is a Swift class. The objects stay in Java, as long as Swift or
// Java refers to them.
let index = try Index()
try index.add("Animals", "The cat and the dog").add("Pets", "A dog is a pet")
for page in try index.find("dog").array(of: Index.Page.self) {
    print(try page.title()!, try page.words())
}
let counts = try index.counts().dictionary(of: String.self, Int32.self)
print(counts["dog"] ?? 0, counts.count)
