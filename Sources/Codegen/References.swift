import Analysis
import ClassFile

/// `java.lang.ref`: the classes compile from the JDK, the collector clears
/// weak and phantom references, and a queue enqueues them when it is asked.
extension MethodEmitter {
    /// `Reference.get0`, `clear0` and `refersTo0` on the receiver's field.
    mutating func emitReferenceNative(name: String, depth: inout Int) throws {
        guard
            let referent = try instanceLayout(
                of: referenceOwner, hierarchy: context.hierarchy, context: methodContext
            ).fields["referent:Ljava/lang/Object;"]
        else { throw fail("Reference has no referent field", at: nil) }
        let other = name == "refersTo0" ? try popRefSlot(depth: &depth) : nil
        // The caller is an instance method of the same object, never null.
        let receiver = try popRefSlot(depth: &depth)
        let field = fresh("%rf")
        emit("  \(field) = getelementptr i8, ptr \(receiver), i64 \(referent.byteOffset)")
        if name == "clear0" {
            emit("  store ptr null, ptr \(field)")
            return
        }
        let value = fresh("%rv")
        emit("  \(value) = load ptr, ptr \(field)")
        guard let other else {
            pushPtr(value, depth: &depth)
            return
        }
        let same = fresh("%rs")
        let wide = fresh("%rw")
        emit("  \(same) = icmp eq ptr \(value), \(other)")
        emit("  \(wide) = zext i1 \(same) to i64")
        emit("  store i64 \(wide), ptr \(slot(depth))")
        depth += 1
    }

    /// Enqueue everything the collector cleared since the last call. The JVM
    /// does this on its reference handler thread.
    mutating func emitDrainClearedReferences() {
        let enqueue = mangleMethod(
            className: referenceOwner, name: "enqueueFromPending", descriptor: "()V")
        if classFile.thisClass != referenceOwner {
            declares.insert(llvmDeclare(mangled: enqueue, returns: nil, params: [], isStatic: false))
        }
        let loop = fresh("%Drain")
        let some = fresh("%Clr")
        let done = fresh("%Drained")
        let reference = fresh("%cr")
        let isNull = fresh("%z")
        emit("  br label \(loop)")
        emit("\(String(loop.dropFirst())):")
        emit("  \(reference) = call ptr @spacebound_next_cleared_reference()")
        emit("  \(isNull) = icmp eq ptr \(reference), null")
        emit("  br i1 \(isNull), label \(done), label \(some)")
        emit("\(String(some.dropFirst())):")
        emit("  call void @\(enqueue)(ptr \(reference))")
        emitPendingCheck(at: 0)
        emit("  br label \(loop)")
        emit("\(String(done.dropFirst())):")
    }

    /// True for the store to `$assertionsDisabled`, which is always true here.
    func putsAssertionFlag(_ insn: Instruction) throws -> Bool {
        guard case .constantPool(let index) = insn.operand,
            case .fieldref(_, let nat) = try poolEntry(index)
        else { return false }
        return try nameAndType(at: nat).0 == "$assertionsDisabled"
    }
}
