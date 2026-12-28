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
