import Analysis
import ClassFile

extension MethodEmitter {
    /// See `beanHook`. All are static methods.
    mutating func emitBeanHook(
        _ hook: BeanHook, parsed: ParsedMethodDescriptor, depth: inout Int, offset: Int
    ) throws {
        switch hook {
        case .returnType, .parameterTypes:
            let method = try popRefSlot(depth: &depth)
            let base = try popRefSlot(depth: &depth)
            let function = hook == .returnType ? "spacebound_bean_return_type" : "spacebound_bean_parameter_types"
            let result = fresh("%bt")
            emit("  \(result) = call ptr @\(function)(ptr \(base), ptr \(method))")
            pushPtr(result, depth: &depth)
            emitPendingCheck(at: offset)
        case .findMethod:
            for _ in parsed.parameters { _ = try popSlot(depth: &depth) }
            emitUnimplementedJDKTrap("java/beans/Introspector.findMethod", depth: &depth, offset: offset)
        case .packageAccessible:
            _ = try popSlot(depth: &depth)
            emit("  store i64 1, ptr \(slot(depth))")
            depth += 1
        }
    }
}
