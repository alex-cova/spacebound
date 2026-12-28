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
            let types = parsed.parameters.count == 4 ? try popRefSlot(depth: &depth) : "null"
            let count = try popIntSlot(depth: &depth)
            let name = try popRefSlot(depth: &depth)
            let base = try popRefSlot(depth: &depth)
            let result = fresh("%bean")
            emit("  \(result) = call ptr @spacebound_bean_find_method(ptr \(base), ptr \(name), i32 \(count), ptr \(types))")
            pushPtr(result, depth: &depth)
            emitPendingCheck(at: offset)
        case .packageAccessible:
            _ = try popSlot(depth: &depth)
            emit("  store i64 1, ptr \(slot(depth))")
            depth += 1
        }
    }
}
