import Analysis
import ClassFile
import Optimizer

/// Summaries of the methods of the program that the IR covers.
///
/// Which method a call runs is the direct emitter's decision, among its many
/// runtime hooks, so each method is lowered once to hear it.
public func methodSummaries(
    _ modules: [(classFile: ClassFile, methods: [(method: MethodInfo, analysis: MethodAnalysis)])],
    context: CodegenContext
) -> [MethodRef: Summary] {
    var inputs: [MethodRef: SummaryInput] = [:]
    for (classFile, methods) in modules {
        var module = ModuleGen(classFile: classFile, methods: methods, context: context)
        for (method, analysis) in methods {
            // A method that is replaced, or that only the emitter compiles,
            // stays unknown.
            guard (try? module.replacementBody(of: method)) == .some(nil),
                let function = module.javaIR(of: method, analysis: analysis),
                var emitter = try? MethodEmitter(
                    classFile: classFile, method: method, analysis: analysis, context: context,
                    source: classFile.thisClass, nodes: nil)
            else { continue }
            var declares: Set<String> = []
            var fieldGlobals: [String: String] = [:]
            var stringConstants: [(label: String, value: [UInt8])] = []
            var stringStaticInits: [(global: String, value: [UInt8])] = []
            guard (try? emitter.run(
                function, declares: &declares, fieldGlobals: &fieldGlobals,
                stringConstants: &stringConstants, stringStaticInits: &stringStaticInits)) != nil
            else { continue }
            let reference = MethodRef(
                className: classFile.thisClass, name: method.name, descriptor: method.descriptor)
            inputs[reference] = SummaryInput(
                function: function, isSynchronized: method.accessFlags & 0x0020 != 0,
                targets: emitter.directTargets, inert: emitter.inertCalls, initializes: emitter.initializerCalls)
        }
    }
    return summarize(inputs)
}
