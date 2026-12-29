/// Identifies the method an analysis diagnostic belongs to.
public struct MethodContext: Sendable {
    public let className: String
    public let methodName: String
    public let descriptor: String

    public init(className: String, methodName: String, descriptor: String) {
        self.className = className
        self.methodName = methodName
        self.descriptor = descriptor
    }
}

/// A precise analysis failure: unsupported construct, unverifiable code,
/// or unresolvable reference, always naming class, method, descriptor,
/// and (when inside bytecode) the offset. This is what milestone 8
/// surfaces for unsupported bytecode.
public struct UnsupportedDiagnostic: Error, CustomStringConvertible, Sendable {
    public let context: MethodContext
    public let offset: Int?
    public let message: String
    /// Source line from the method's LineNumberTable, when present.
    public let line: Int?
    /// Java source file name, when known.
    public let sourceFile: String?

    public init(
        context: MethodContext, offset: Int?, message: String,
        line: Int? = nil, sourceFile: String? = nil
    ) {
        self.context = context
        self.offset = offset
        self.message = message
        self.line = line
        self.sourceFile = sourceFile
    }

    public var description: String {
        let where_: String
        if context.methodName.isEmpty {
            where_ = context.className.isEmpty ? "<descriptor>" : context.className
        } else if let offset {
            where_ = "\(context.className).\(context.methodName)\(context.descriptor) @\(offset)"
        } else {
            where_ = "\(context.className).\(context.methodName)\(context.descriptor)"
        }
        let location = line.map { l in
            " (\(sourceFile ?? (context.className.split(separator: "/").last.map(String.init) ?? context.className) + ".java"):\(l))"
        } ?? ""
        return "\(where_)\(location): \(message)"
    }
}
