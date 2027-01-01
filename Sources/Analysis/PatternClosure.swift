import ClassFile

/// The JDK's `Pattern` can do much that most regular expressions don't ask
/// for, with tables of a few megabytes: the blocks, scripts and names of
/// Unicode, its classes of letters, and its normal forms. A program whose expressions are all constants
/// needs only the parts that they use. And one that only splits texts at a
/// character needs no `Pattern`. A `DeadInvoke` for each other part tells so.

private let pattern = "java/util/regex/Pattern"
private let text = "Ljava/lang/String;"
private let string = "java/lang/String"
private let stringMethods = "java/lang/StringMethods"
let compileWithFlags = MethodRef(className: pattern, name: "compile", descriptor: "(\(text)I)L\(pattern);")

/// The methods that split a text without a `Pattern` if they can, by their name.
private let splitting: Set<String> = ["split", "splitWithDelimiters"]

let patternCalls = TextCalls(
    specs: [
        FormatSpec(owner: pattern, name: "compile", descriptor: "(\(text))L\(pattern);", operandIndex: 0),
        FormatSpec(owner: pattern, name: "compile", descriptor: "(\(text)I)L\(pattern);", operandIndex: 0),
        FormatSpec(owner: pattern, name: "matches", descriptor: "(\(text)Ljava/lang/CharSequence;)Z", operandIndex: 0),
        FormatSpec(owner: string, name: "matches", descriptor: "(\(text))Z", operandIndex: 1),
        FormatSpec(owner: string, name: "replaceAll", descriptor: "(\(text)\(text))\(text)", operandIndex: 1),
        FormatSpec(owner: string, name: "replaceFirst", descriptor: "(\(text)\(text))\(text)", operandIndex: 1),
        FormatSpec(owner: string, name: "split", descriptor: "(\(text))[\(text)", operandIndex: 1),
        FormatSpec(owner: string, name: "split", descriptor: "(\(text)I)[\(text)", operandIndex: 1),
        FormatSpec(owner: string, name: "splitWithDelimiters", descriptor: "(\(text)I)[\(text)", operandIndex: 1),
    ], compiled: { _ in nil })

/// What the regular expressions of a program use.
struct PatternNeeds: Equatable {
    var canonicalForms = false
    var names = false
    var blocks = false
    var scripts = false
    var properties = false
    /// `\X` and `\b{g}`.
    var clusters = false
    /// `\d`, `\s`, `\w` and `\b` for all of Unicode.
    var unicodeClasses = false
    /// `split` with more than one character to look for.
    var split = false
    var splitWithDelimiters = false

    init() {}

    /// The parts that `expression` can lead to, or more.
    mutating func add(_ expression: String) {
        if expression.contains("\\N") { names = true }
        if expression.contains("\\X") || expression.contains("{g") { clusters = true }
        if expression.contains("(?"), expression.contains("U") { unicodeClasses = true }
        // What follows is in braces, unless it is a single letter.
        guard expression.contains("\\p") || expression.contains("\\P") else { return }
        properties = true
        if expression.contains("=") {
            blocks = true
            scripts = true
        }
        if expression.contains("In") { blocks = true }
        if expression.contains("Is") { scripts = true }
    }
}

/// Whether `split` needs no `Pattern` for this expression. The rule of
/// `StringMethods.onlyUnit`. A constant has U+FFFD for half of a surrogate pair,
/// which does need one.
func isSplitUnit(_ expression: String) -> Bool {
    let units = Array(expression.utf16)
    guard let last = units.last, units.count <= 2, !(0xD800...0xDFFF).contains(last), last != 0xFFFD else {
        return false
    }
    if units.count == 1 { return !".$|()[{^?*+\\".utf16.contains(last) }
    let isNamed = (0x30...0x39).contains(last) || (0x41...0x5A).contains(last) || (0x61...0x7A).contains(last)
    return units[0] == 0x5C && !isNamed
}

private struct PatternPart {
    let need: KeyPath<PatternNeeds, Bool>
    let invoke: DeadInvoke

    init(_ need: KeyPath<PatternNeeds, Bool>, _ part: String, in caller: MethodRef, calls: MethodRef) {
        self.need = need
        invoke = DeadInvoke(
            caller: caller, owner: calls.className, name: calls.name, descriptor: calls.descriptor,
            conversion: "\(DeadInvoke.patternPrefix)\(part)")
    }
}

extension DeadInvoke {
    static let patternPrefix = "regular expression with "

    /// What the program says if it comes here after all.
    public static func message(for conversion: String) -> String {
        conversion.hasPrefix(patternPrefix)
            ? "no \(conversion) is a constant in this closure"
            : "format conversion \(conversion) is not used by a constant format string in this closure"
    }
}

// Never changed. Key paths are not `Sendable` to the compiler.
nonisolated(unsafe) private let patternParts: [PatternPart] = {
    let predicate = "Ljava/util/regex/Pattern$CharPredicate;"
    let predicates = "java/util/regex/CharPredicates"
    let family = MethodRef(className: pattern, name: "family", descriptor: "(ZZ)\(predicate)")
    let nextBoundary = MethodRef(
        className: "jdk/internal/util/regex/Grapheme", name: "nextBoundary", descriptor: "(Ljava/lang/CharSequence;II)I")
    func match(_ node: String) -> MethodRef {
        MethodRef(
            className: "\(pattern)$\(node)", name: "match",
            descriptor: "(Ljava/util/regex/Matcher;ILjava/lang/CharSequence;)Z")
    }
    let escape = MethodRef(className: pattern, name: "escape", descriptor: "(ZZZ)I")
    func predicateMethod(_ name: String, _ parameters: String) -> MethodRef {
        MethodRef(className: predicates, name: name, descriptor: "(\(parameters))\(predicate)")
    }
    var parts = [
        PatternPart(
            \.canonicalForms, "CANON_EQ", in: MethodRef(className: pattern, name: "compile", descriptor: "()V"),
            calls: MethodRef(className: pattern, name: "normalize", descriptor: "(\(text))\(text)")),
        PatternPart(\.canonicalForms, "CANON_EQ", in: match("NFCCharProperty"), calls: nextBoundary),
        PatternPart(
            \.canonicalForms, "CANON_EQ", in: match("NFCCharProperty"),
            calls: MethodRef(
                className: "java/text/Normalizer", name: "normalize",
                descriptor: "(Ljava/lang/CharSequence;Ljava/text/Normalizer$Form;)\(text)")),
        PatternPart(\.clusters, "\\X", in: match("XGrapheme"), calls: nextBoundary),
        PatternPart(\.clusters, "\\b{g}", in: match("GraphemeBound"), calls: nextBoundary),
        PatternPart(\.unicodeClasses, "UNICODE_CHARACTER_CLASS", in: escape, calls: predicateMethod("DIGIT", "")),
        PatternPart(\.unicodeClasses, "UNICODE_CHARACTER_CLASS", in: escape, calls: predicateMethod("WHITE_SPACE", "")),
        PatternPart(\.unicodeClasses, "UNICODE_CHARACTER_CLASS", in: escape, calls: predicateMethod("WORD", "")),
        PatternPart(
            \.unicodeClasses, "UNICODE_CHARACTER_CLASS",
            in: MethodRef(className: "\(pattern)$Bound", name: "isWord", descriptor: "(I)Z"),
            calls: predicateMethod("WORD", "")),
        PatternPart(
            \.names, "\\N", in: MethodRef(className: pattern, name: "N", descriptor: "()I"),
            calls: MethodRef(className: "java/lang/Character", name: "codePointOf", descriptor: "(\(text))I")),
        PatternPart(\.blocks, "\\p{In...}", in: family, calls: predicateMethod("forUnicodeBlock", text)),
        PatternPart(\.scripts, "\\p{Is...}", in: family, calls: predicateMethod("forUnicodeScript", text)),
        PatternPart(\.scripts, "\\p{Is...}", in: family, calls: predicateMethod("forUnicodeProperty", text + "Z")),
        PatternPart(\.properties, "\\p", in: family, calls: predicateMethod("forProperty", text + "Z")),
        PatternPart(\.properties, "\\p", in: family, calls: predicateMethod("forPOSIXName", text + "Z")),
    ]
    for (name, need) in [("split", \PatternNeeds.split), ("splitWithDelimiters", \PatternNeeds.splitWithDelimiters)] {
        let method = MethodRef(className: stringMethods, name: name, descriptor: "(\(text)\(text)I)[\(text)")
        for call in [
            MethodRef(className: pattern, name: "compile", descriptor: "(\(text))L\(pattern);"),
            MethodRef(className: pattern, name: name, descriptor: "(Ljava/lang/CharSequence;I)[\(text)"),
        ] {
            parts.append(PatternPart(need, "more than a character in \(name)", in: method, calls: call))
        }
    }
    return parts
}()

/// Every part that a program can go without.
public let maximumPatternSuppression = Set(patternParts.map(\.invoke))

/// Whether the program can come to a call that one of the parts is about.
public func reachesPattern(_ methods: Set<MethodRef>) -> Bool {
    methods.contains { $0.className == pattern && $0.name == "<init>" }
        || methods.contains { $0.className == stringMethods && splitting.contains($0.name) }
}

/// The parts that `methods` cannot take, given their regular expressions. If
/// one of those is not a constant, they can take every part.
public func patternSuppression(
    methods: Set<MethodRef>, classes: [String: ClassFile], entries: Set<MethodRef> = [], read: ReadCalls? = nil
) -> FormatSuppression {
    guard let needs = patternNeeds(methods: methods, classes: classes, entries: entries, read: read) else {
        return .unknown
    }
    return .suppress(Set(patternParts.filter { !needs[keyPath: $0.need] }.map(\.invoke)))
}

func patternNeeds(
    methods: Set<MethodRef>, classes: [String: ClassFile], entries: Set<MethodRef>, read: ReadCalls? = nil
) -> PatternNeeds? {
    // A `Pattern` from an object stream can have any expression.
    if methods.contains(where: { $0.className == pattern && $0.name == "readObject" }) { return nil }
    // Its own methods and those of `String` pass on what they get.
    let program = methods.filter { $0.className != pattern && $0.className != stringMethods }
    var callsPattern: [String: Bool] = [:]
    var callers = Set<MethodRef>()
    for method in program {
        if let known = callsPattern[method.className] {
            if known { callers.insert(method) }
            continue
        }
        guard let classFile = classes[method.className] else { continue }
        // A name that only the running program knows can lead to any method.
        if !isOfJDK(method.className), findsMethods(classFile) { return nil }
        let calls = patternCalls.areNamed(by: classFile)
        callsPattern[method.className] = calls
        if calls { callers.insert(method) }
    }
    var found = collectFormatUses(methods: callers, classes: classes, of: patternCalls)
    if found.unknown || found.sites.contains(where: { $0.arg == .unknown }) { return nil }
    if constants(of: found.sites) == nil {
        found = collectFormatUses(methods: program, classes: classes, of: patternCalls)
        if found.unknown { return nil }
    }
    var needs = PatternNeeds()
    for (name, sites) in Dictionary(grouping: found.sites, by: { $0.name }) {
        guard
            let expressions = resolveFormatStrings(
                sites: sites, calls: found.calls, entries: entries, classes: classes, read: read)
        else { return nil }
        for expression in expressions {
            if splitting.contains(name) {
                if isSplitUnit(expression) { continue }
                if name == "split" { needs.split = true } else { needs.splitWithDelimiters = true }
            }
            needs.add(expression)
        }
    }
    for call in found.calls where call.callee == compileWithFlags {
        // Without a constant, all flags can be set.
        var flags = -1
        if call.trusted, case .number(let number)? = call.operands.last { flags = number }
        if flags & 0x80 != 0 { needs.canonicalForms = true }
        if flags & 0x100 != 0 { needs.unicodeClasses = true }
    }
    return needs
}

private func isOfJDK(_ className: String) -> Bool {
    ["java/", "javax/", "jdk/", "sun/", "com/sun/"].contains { className.hasPrefix($0) }
}

/// Whether a class calls methods that it finds by their name.
func findsMethods(_ classFile: ClassFile) -> Bool {
    let source = classFile.thisClass
    return classFile.pool.allEntries(source: source).contains { _, entry in
        guard case .methodref(let owner, let nameAndType) = entry,
            let (name, _) = try? classFile.pool.nameAndType(at: nameAndType, source: source),
            name == "invoke" || name.hasPrefix("find"),
            let owner = try? classFile.pool.className(at: owner, source: source)
        else { return false }
        return owner == "java/lang/reflect/Method" || isMemberLookup(owner: owner, name: name)
    }
}
