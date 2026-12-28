import Testing

@testable import Driver

@Suite("Names of temporary files")
struct TemporaryNameTests {
    @Test("Each class has its own, which a file system can hold")
    func distinct() {
        let long = String(repeating: "ż", count: 400)
        let names = ["a/b_C", "a_b/C", "a/b_c", "a/b/C", long, long + "x"].map(temporaryName(for:))
        #expect(Set(names.map { $0.lowercased() }).count == names.count)
        for name in names {
            #expect(name.utf8.count < 200)
            #expect(!name.contains("/"))
        }
    }
}
