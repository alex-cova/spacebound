import Analysis
import ClassFile

/// Files of the inputs, which the image holds. The runtime finds one and
/// gives its URL or its path; here the program gets the object of the JDK.
/// See `ResourceLookup`.
extension MethodEmitter {
    mutating func emitResourceLookup(
        _ lookup: ResourceLookup, isStatic: Bool, depth: inout Int, offset: Int
    ) throws {
        let name = try popRefSlot(depth: &depth)
        syncLine(at: offset)
        switch lookup {
        case .url:
            try emitResource(
                function: "spacebound_loader_resource_url", arguments: ["ptr \(name)", "i32 0"],
                constructor: ResourceLookup.urlConstructor, depth: &depth, offset: offset)
        case .classURL, .classStream:
            let receiver = try popReceiverNonNull(depth: &depth, offset: offset)
            try emitResource(
                function: lookup == .classURL ? "spacebound_class_resource_url" : "spacebound_class_resource_path",
                arguments: ["ptr \(receiver)", "ptr \(name)"],
                constructor: lookup == .classURL ? ResourceLookup.urlConstructor : ResourceLookup.streamConstructor,
                depth: &depth, offset: offset)
        case .allURLs:
            try emitResourceList(name: name, depth: &depth, offset: offset)
        }
    }

    /// Calls the function, and the constructor with the text that it returns.
    /// Null stays null.
    private mutating func emitResource(
        function: String, arguments: [String], constructor: MethodRef, depth: inout Int, offset: Int
    ) throws {
        let text = emitRuntimeText(function, arguments, offset: offset)
        let base = depth
        pushPtr("null", depth: &depth)
        let (found, done) = (fresh("%Found"), fresh("%Done"))
        emitBranch(ifNull: text, to: done, else: found)
        emit("\(found.dropFirst()):")
        let object = try emitJavaNew(constructor, ["ptr \(text)"], offset: offset)
        depth = base
        pushPtr(object, depth: &depth)
        emitPendingCheck(at: offset)
        emit("  br label \(done)")
        emit("\(done.dropFirst()):")
    }

    /// An Enumeration of the URLs with this name, one for each input.
    private mutating func emitResourceList(name: String, depth: inout Int, offset: Int) throws {
        let list = try emitJavaNew(ResourceLookup.listConstructor, [], offset: offset)
        emitPendingCheck(at: offset)
        let (next, found, done) = (fresh("%Next"), fresh("%Found"), fresh("%Done"))
        emit("  br label \(next)")
        emit("\(next.dropFirst()):")
        let size = try declareMethod(ResourceLookup.listSize, isStatic: false)
        let index = fresh("%index")
        emit("  \(index) = call i32 @\(size)(ptr \(list))")
        let text = emitRuntimeText(
            "spacebound_loader_resource_url", ["ptr \(name)", "i32 \(index)"], offset: offset)
        emitBranch(ifNull: text, to: done, else: found)
        emit("\(found.dropFirst()):")
        let url = try emitJavaNew(ResourceLookup.urlConstructor, ["ptr \(text)"], offset: offset)
        emitPendingCheck(at: offset)
        let add = try declareMethod(ResourceLookup.listAdd, isStatic: false)
        emit("  call void @\(add)(ptr \(list), ptr \(url))")
        emitPendingCheck(at: offset)
        emit("  br label \(next)")
        emit("\(done.dropFirst()):")
        let elements = try emitJavaCall(
            ResourceLookup.listElements, isStatic: false, ["ptr \(list)"], offset: offset)
        pushPtr(elements, depth: &depth)
        emitPendingCheck(at: offset)
    }

    private mutating func emitRuntimeText(_ function: String, _ arguments: [String], offset: Int) -> String {
        let types = arguments.map { String($0.prefix { $0 != " " }) }.joined(separator: ", ")
        declares.insert("declare ptr @\(function)(\(types))")
        let text = fresh("%text")
        emit("  \(text) = call ptr @\(function)(\(arguments.joined(separator: ", ")))")
        emitPendingCheck(at: offset)
        return text
    }

    private mutating func emitBranch(ifNull value: String, to null: String, else other: String) {
        let isNull = fresh("%none")
        emit("  \(isNull) = icmp eq ptr \(value), null")
        emit("  br i1 \(isNull), label \(null), label \(other)")
    }
}
