import Second

// In a file of its own, because both libraries have a `Numbers`.
enum SecondLibrary {
    static func count() throws -> Int32 {
        try Numbers.count()
        return try Numbers.counted()
    }
}
