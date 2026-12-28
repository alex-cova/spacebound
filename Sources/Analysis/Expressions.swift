import ClassFile

/// What the Spring expressions of a program name, such as `toUpperCase` in
/// `@Value("#{user.name.toUpperCase()}")`. Spring finds methods of the JDK by
/// these names, and no code of the program calls them.
public struct ExpressionNames: Sendable {
    /// Methods, also those that read a property.
    public private(set) var methods: Set<String> = []
    /// Fields and properties, as they are written.
    public private(set) var fields: Set<String> = []
    /// Classes in `T(…)` and after `new`, with slashes.
    public private(set) var types: Set<String> = []

    public init() {}

    public var isEmpty: Bool { methods.isEmpty && types.isEmpty }

    /// Add what the expressions of a class name: those in its annotations, and
    /// the strings of code that parses expressions itself.
    public mutating func add(_ classFile: ClassFile) {
        for text in AnnotationReflection.names(in: classFile, readsTypes: false).strings {
            if text.contains("#{") {
                add(template: text)
            } else if Self.looksLikeExpression(text) {
                add(expression: text)
            }
        }
        guard !classFile.thisClass.hasPrefix("org/springframework/") else { return }
        let pool = classFile.pool
        var parses = false
        var texts: [String] = []
        for index in 1 ..< max(1, pool.count) {
            switch try? pool.entry(at: index, source: classFile.thisClass) {
            case .class(let name)?:
                let name = (try? pool.utf8(at: name, source: classFile.thisClass)) ?? ""
                if name.hasPrefix("org/springframework/expression/") { parses = true }
            case .string(let text)?:
                texts.append((try? pool.utf8(at: text, source: classFile.thisClass)) ?? "")
            default: break
            }
        }
        guard parses else { return }
        for text in texts {
            if text.contains("#{") { add(template: text) } else { add(expression: text) }
        }
    }

    /// Whether an annotation such as `@EventListener(condition = "…")` may
    /// have the text as an expression: it has a variable or a call.
    static func looksLikeExpression(_ text: String) -> Bool {
        var last: UInt8 = 0
        for byte in text.utf8 {
            if last == UInt8(ascii: "#"), isIdentifier(byte) || byte == UInt8(ascii: "#") { return true }
            if byte == UInt8(ascii: "("), isIdentifier(last) { return true }
            last = byte
        }
        return false
    }

    /// Add the expressions in the `#{…}` of a text.
    public mutating func add(template: String) {
        let text = Array(template.utf8)
        var at = 0
        while at + 1 < text.count {
            guard text[at] == UInt8(ascii: "#"), text[at + 1] == UInt8(ascii: "{") else {
                at += 1
                continue
            }
            let start = at + 2
            var depth = 1
            var quote: UInt8?
            at = start
            while at < text.count {
                let byte = text[at]
                if let open = quote {
                    if byte == open { quote = nil }
                } else if byte == UInt8(ascii: "'") || byte == UInt8(ascii: "\"") {
                    quote = byte
                } else if byte == UInt8(ascii: "{") {
                    depth += 1
                } else if byte == UInt8(ascii: "}") {
                    depth -= 1
                    if depth == 0 { break }
                }
                at += 1
            }
            add(expression: text[start ..< at])
        }
    }

    public mutating func add(expression: String) { add(expression: Array(expression.utf8)[...]) }

    private static let operators: Set<String> = [
        "and", "or", "not", "eq", "ne", "lt", "le", "gt", "ge", "div", "mod", "between", "instanceof", "matches",
        "null", "true", "false",
    ]

    private mutating func add(expression text: ArraySlice<UInt8>) {
        var at = text.startIndex
        /// The last byte that is not a space, before `at`.
        var last: UInt8 = 0
        func skipSpaces() {
            while at < text.endIndex, text[at] <= 0x20 { at += 1 }
        }
        /// A name, with its dots if it is the name of a class.
        func name(qualified: Bool) -> String {
            let start = at
            while at < text.endIndex, Self.isIdentifier(text[at]) || (qualified && text[at] == UInt8(ascii: ".")) {
                at += 1
            }
            return String(decoding: text[start ..< at], as: UTF8.self)
        }
        while at < text.endIndex {
            let byte = text[at]
            if byte == UInt8(ascii: "'") || byte == UInt8(ascii: "\"") {
                at += 1
                while at < text.endIndex, text[at] != byte { at += 1 }
                at += 1
                last = byte
                continue
            }
            guard Self.isIdentifier(byte) else {
                at += 1
                // `&&` is an operator, and `&` alone is part of the name of a bean.
                let isSecond = byte == UInt8(ascii: "&") && last == byte
                if byte > 0x20 { last = isSecond ? 0 : byte }
                continue
            }
            let before = last
            let word = name(qualified: false)
            last = UInt8(ascii: "a")
            skipSpaces()
            let isCall = at < text.endIndex && text[at] == UInt8(ascii: "(")
            guard let first = word.utf8.first, !(UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(first) else { continue }
            if word == "$" {
                // A placeholder such as `${count}`.
                continue
            } else if word == "T", isCall, before != UInt8(ascii: ".") {
                at += 1
                skipSpaces()
                add(type: name(qualified: true))
            } else if word == "new", !isCall, before != UInt8(ascii: ".") {
                add(type: name(qualified: true))
            } else if before == UInt8(ascii: "#") || before == UInt8(ascii: "@") || before == UInt8(ascii: "&") {
                // A variable, a function or a bean.
                continue
            } else if isCall {
                methods.insert(word)
            } else if before == UInt8(ascii: ".") || !Self.operators.contains(word.lowercased()) {
                fields.insert(word)
                let property = word.prefix(1).uppercased() + word.dropFirst()
                methods.insert("get" + property)
                methods.insert("is" + property)
            }
        }
    }

    private mutating func add(type name: String) {
        guard !name.isEmpty else { return }
        types.insert(name.contains(".") ? name.split(separator: ".").joined(separator: "/") : "java/lang/\(name)")
    }

    private static func isIdentifier(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
            UInt8(ascii: "0") ... UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "$"), 0x80...:
            true
        default: false
        }
    }
}
