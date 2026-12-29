import Analysis

/// Stack traces without code for them.
///
/// Compiled methods keep nothing about themselves while they run. A trace is
/// the return addresses on the stack, which the runtime finds through the
/// frame pointers, and these tables say what each of them stands for: the
/// method that has the code, and the line of the call.
///
/// Only Clang knows where the code of a call ends up. So each call names its
/// line as debug information, Clang writes that down as a DWARF line table,
/// and `LineTable.fill` in the driver turns it into the bytes that the module
/// left room for. `spacebound_method_t` and `find_place` in the runtime read
/// the result:
///
///     sb_methods   for each method: where its code and its `place` are
///     place        its number in the module, the module's `unit`, its name
///     unit         where the module's lines are, the class and the file
///     sb_lines     for each number, where its rows start and how much code it has; then the rows
enum LineTable {
    /// Added to a line, since Clang leaves out line 0. 1 stands for no line.
    static let lineBias = 2
    /// The line of the start of a method is this and its number.
    static let firstMethod = 1 << 24
    /// The first number of a metadata node that belongs to a method.
    static let firstNode = 10
    /// What a function in the tables needs. The runtime follows the frame
    /// pointers; a call in place of a return would leave no trace. On arm64,
    /// Clang moves equal code of a method that always throws into a function
    /// that they share, and its lines are gone then.
    static let attributes = "\(caller) \"disable-tail-calls\"=\"true\" \"nooutline\""
    /// What any other function needs that calls something: the way through it.
    static let caller = "nounwind \"frame-pointer\"=\"all\""

    /// The body of a function without lines that Clang can put in place of a
    /// call. Two such calls have the lines of the places that they came from,
    /// so they must not become one, as with `TraceNodes.attachment`.
    static func inlinable(_ body: [String]) -> [String] {
        body.map { $0.contains(" call ") ? $0 + " nomerge" : $0 }
    }

    static func location(line: Int?, scope: Int) -> String {
        "!DILocation(line: \(line.map { $0 + lineBias } ?? 1), scope: !\(scope))"
    }
}

/// A function that shows up in traces.
struct TracedFunction {
    let symbol: String
    let name: String
    /// How often the line changes from one call to the next.
    let changes: Int
}

/// The nodes that one function adds to the metadata of its module: its own,
/// and one for each line that it calls from.
struct TraceNodes {
    let scope: Int
    private(set) var lines: [String]
    private(set) var next: Int
    private(set) var changes = 0
    private var known: [Int?: Int] = [:]
    private var last: Int??

    /// `number` is the place of the function among those of its module.
    init(first: Int, number: Int) {
        scope = first
        next = first + 1
        lines = [
            "!\(first) = distinct !DISubprogram(scope: !1, file: !1, line: 0, scopeLine: \(LineTable.firstMethod + number), "
                + "unit: !0, spFlags: DISPFlagDefinition)"
        ]
    }

    /// The end of the line with a call on `line` of the source.
    mutating func attachment(line: Int?) -> String {
        if last != .some(line) {
            changes += 1
            last = .some(line)
        }
        // `#0` keeps Clang from making one call of two with different lines.
        if let node = known[line] { return " #0, !dbg !\(node)" }
        known[line] = next
        lines.append("!\(next) = \(LineTable.location(line: line, scope: scope))")
        next += 1
        return " #0, !dbg !\(next - 1)"
    }
}

/// Whether the line of IR calls something other than an intrinsic.
func isCall(_ line: String) -> Bool {
    var line = line
    return line.withUTF8 { bytes in
        // `  call …` or `  %name = call …`
        var at = 2
        guard bytes.count > 8, bytes[0] == 32, bytes[1] == 32 else { return false }
        if bytes[2] == UInt8(ascii: "%") {
            while at < bytes.count, bytes[at] != 32 { at += 1 }
            at += 3
        }
        guard at + 5 < bytes.count, bytes[at] == UInt8(ascii: "c"), bytes[at + 1] == UInt8(ascii: "a"),
            bytes[at + 2] == UInt8(ascii: "l"), bytes[at + 3] == UInt8(ascii: "l"), bytes[at + 4] == 32
        else { return false }
        while at < bytes.count, bytes[at] != UInt8(ascii: "@") {
            if bytes[at] == UInt8(ascii: "(") { return true }
            at += 1
        }
        return !(at + 5 < bytes.count && bytes[at + 1] == UInt8(ascii: "l") && bytes[at + 2] == UInt8(ascii: "l")
            && bytes[at + 3] == UInt8(ascii: "v") && bytes[at + 4] == UInt8(ascii: "m") && bytes[at + 5] == UInt8(ascii: "."))
    }
}

extension ModuleGen {
    /// The tables of the module, and the metadata of its functions.
    func lineTables(
        of functions: [TracedFunction], nodes: [String], alsoUsed: [String] = []
    ) -> [String] {
        guard !functions.isEmpty || !alsoUsed.isEmpty else { return [] }
        if functions.isEmpty {
            guard !alsoUsed.isEmpty else { return [] }
            return [
                "@llvm.used = appending global [\(alsoUsed.count) x ptr] ["
                    + alsoUsed.map { "ptr \($0)" }.joined(separator: ", ")
                    + "], section \"llvm.metadata\"",
            ]
        }
        let isApple = context.targetTriple.contains("apple")
        // The linker leaves out the entry of a method that it leaves out.
        let methods = isApple ? "__TEXT,__sb_methods,regular,live_support" : "sb_methods"
        let rows = isApple ? "__TEXT,__sb_lines" : "sb_lines"
        func distance(_ target: String, from place: String) -> String {
            "i32 trunc (i64 sub (i64 ptrtoint (ptr @\(target) to i64), i64 ptrtoint (ptr \(place) to i64)) to i32)"
        }
        func text(_ parts: [String]) -> (type: String, value: String) {
            let bytes = parts.flatMap { Array($0.utf8) + [UInt8(0)] }
            return ("[\(bytes.count) x i8]", "c\"\(llvmEscape(bytes))\"")
        }
        let owner = addedMethodOwner(classFile.thisClass)
        let name = (owner ?? classFile.thisClass).replacingOccurrences(of: "/", with: ".")
        let file = owner.map { $0.split(separator: "/").last! + ".java" } ?? reflectSourceFile()
        let unit = text([name] + (file.map { [$0] } ?? []))
        // Each row takes a byte or two for the code that it skips and one for
        // the lines, more for the first and where code jumps back and forth.
        let room = functions.reduce(0) { $0 + 8 + 6 + 3 * $1.changes }
        var out = [
            "@sb_line_rows = internal constant [\(room) x i8] zeroinitializer, section \"\(rows)\", align 4",
            "@sb_unit = private constant <{ i32, i32, \(unit.type) }> <{ \(distance("sb_line_rows", from: "@sb_unit")), "
                + "i32 \(file == nil ? 0 : name.utf8.count + 1), \(unit.type) \(unit.value) }>, align 4",
        ]
        for (number, function) in functions.enumerated() {
            let place = text([function.name])
            let type = "<{ i32, i32, \(place.type) }>"
            out.append("@sb_place.\(number) = private constant \(type) <{ i32 \(number), "
                + "\(distance("sb_unit", from: "getelementptr (i8, ptr @sb_place.\(number), i64 4)")), "
                + "\(place.type) \(place.value) }>, align 4")
            out.append("@sb_method.\(number) = internal constant { i32, i32 } { "
                + "\(distance(function.symbol, from: "@sb_method.\(number)")), "
                + "\(distance("sb_place.\(number)", from: "getelementptr (i8, ptr @sb_method.\(number), i64 4)")) }, "
                + "section \"\(methods)\", align 4")
        }
        let used = functions.indices.map { "@sb_method.\($0)" }
        out.append("@llvm.compiler.used = appending global [\(used.count) x ptr] ["
            + used.map { "ptr \($0)" }.joined(separator: ", ")
            + "], section \"llvm.metadata\"")
        if !alsoUsed.isEmpty {
            out.append("@llvm.used = appending global [\(alsoUsed.count) x ptr] ["
                + alsoUsed.map { "ptr \($0)" }.joined(separator: ", ")
                + "], section \"llvm.metadata\"")
        }
        out += [
            "attributes #0 = { nomerge }",
            "!llvm.dbg.cu = !{!0}",
            "!llvm.module.flags = !{!2, !3}",
            "!0 = distinct !DICompileUnit(language: DW_LANG_C99, file: !1, emissionKind: DebugDirectivesOnly)",
            "!1 = !DIFile(filename: \"a\", directory: \"\")",
            "!2 = !{i32 7, !\"Dwarf Version\", i32 4}",
            "!3 = !{i32 2, !\"Debug Info Version\", i32 3}",
        ]
        return out + nodes
    }
}
