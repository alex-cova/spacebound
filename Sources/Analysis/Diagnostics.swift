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

    public init(context: MethodContext, offset: Int?, message: String) {
        self.context = context
        self.offset = offset
        self.message = message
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
        return "\(where_): \(message)"
    }
}
