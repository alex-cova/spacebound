import Analysis
import ClassFile
import Optimizer

/// Cross-class inlining.
///
/// A module is one class, so LLVM inlines only within a class. A method that
/// is small and whose code calls nothing is also given to the modules that
/// call it, as `available_externally`: a body to inline, not one to link.
///
/// A method that calls nothing is in no stack trace. It can't throw, it has no
/// stack check, nothing asks it who its caller is and it takes no monitor, so
/// nobody can tell whether it was inlined. Its code must also name no symbol,
/// which leaves out static fields, literals and class initialization.
public enum Inlining {
    /// The longest bytecode that is inlined, as HotSpot's `MaxInlineSize`.
    static let longestCode = 35

    /// For the symbol of each method with code: what to inline for it, or an
    /// empty string.
    public static func bodies(
        _ modules: [(classFile: ClassFile, methods: [(method: MethodInfo, analysis: MethodAnalysis)])],
        context: CodegenContext
    ) -> [String: String] {
        var bodies: [String: String] = [:]
        for (classFile, methods) in modules {
            var module = ModuleGen(classFile: classFile, methods: methods, context: context)
            for (method, analysis) in methods {
                let symbol = mangleMethod(
                    className: classFile.thisClass, name: method.name, descriptor: method.descriptor)
                bodies[symbol] = module.inlineBody(of: method, analysis: analysis) ?? ""
            }
        }
        return bodies
    }
}

extension ModuleGen {
    mutating func inlineBody(of method: MethodInfo, analysis: MethodAnalysis) -> String? {
        guard let code = method.code, code.instructions.last.map({ $0.offset < Inlining.longestCode }) == true,
            method.name != "<clinit>", method.accessFlags & 0x0020 == 0,
            // Only its own class calls it, where LLVM sees it already.
            !isModuleLocalMethod(method, in: classFile),
            !isDefaultedInitializer(owner: classFile.thisClass, name: method.name),
            !drainsClearedReferences(owner: classFile.thisClass, name: method.name),
            (try? replacementBody(of: method)) == .some(nil),
            var emitter = try? MethodEmitter(
                classFile: classFile, method: method, analysis: analysis, context: context,
                source: source, nodes: TraceNodes(first: LineTable.firstNode, number: 0))
        else { return nil }
        var declares: Set<String> = []
        var fieldGlobals: [String: String] = [:]
        var stringConstants: [(label: String, value: [UInt8])] = []
        var stringStaticInits: [(global: String, value: [UInt8])] = []
        let bytes: [UInt8]?
        if let function = javaIR(of: method, analysis: analysis) {
            bytes = try? emitter.run(
                function, declares: &declares, fieldGlobals: &fieldGlobals,
                stringConstants: &stringConstants, stringStaticInits: &stringStaticInits)
        } else {
            bytes = try? emitter.run(
                declares: &declares, fieldGlobals: &fieldGlobals,
                stringConstants: &stringConstants, stringStaticInits: &stringStaticInits)
        }
        guard let body = bytes.map({ String(decoding: $0, as: UTF8.self) }), emitter.nodes?.changes == 0, emitter.emittedLambdas.isEmpty,
            let header = body.firstIndex(of: "\n")
        else { return nil }
        // Every method starts by computing its single TLS block address; the
        // intrinsic does not make a class method ineligible for inlining.
        let bodyForCheck = body.replacingOccurrences(
            of: "  %sb.tls = call ptr @llvm.threadlocal.address.p0(ptr @spacebound_tls_block)\n", with: "")
        guard !bodyForCheck[header...].contains("@") else { return nil }
        return "define available_externally " + body[..<header].dropFirst("define ".count)
            .replacingOccurrences(of: ") nounwind {", with: ") alwaysinline nounwind {") + body[header...]
    }
}
