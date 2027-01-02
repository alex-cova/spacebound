// LLVM IR to object files in this process, with the settings that
// `clang -c -x ir` has for the same target and level.
#include "sb_llvm.h"

#include "llvm/ADT/SmallVector.h"
#include "llvm/Analysis/TargetLibraryInfo.h"
#include "llvm/Config/llvm-config.h"
#include "llvm/IR/DiagnosticInfo.h"
#include "llvm/IR/DiagnosticPrinter.h"
#include "llvm/IR/LLVMContext.h"
#include "llvm/IR/LegacyPassManager.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/Verifier.h"
#include "llvm/IRReader/IRReader.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Support/CodeGen.h"
#include "llvm/Support/ErrorHandling.h"
#include "llvm/Support/MemoryBuffer.h"
#include "llvm/Support/SourceMgr.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Target/TargetMachine.h"
#include "llvm/Target/TargetOptions.h"
#include "llvm/TargetParser/Triple.h"

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <optional>
#include <string>

#if LLVM_VERSION_MAJOR != 22
#error "spacebound needs LLVM 22 (set SPACEBOUND_LLVM_PREFIX)"
#endif

using namespace llvm;

struct sb_llvm_compiler {
    Triple triple;
    std::string name;
    const Target *target = nullptr;
    bool fastIsel = false;
    std::unique_ptr<TargetMachine> machine;
    int optimization = 0;
    bool verify = false;
};

namespace {

/// The module that this thread compiles, for a crash message.
thread_local const char *currentModule = nullptr;

void fatalError(void *, const char *reason, bool) {
    std::fprintf(stderr, "spacebound: LLVM failed on %s: %s\n",
                 currentModule ? currentModule : "a module", reason);
}

void initializeOnce() {
    static std::once_flag once;
    std::call_once(once, [] {
        LLVMInitializeAArch64TargetInfo();
        LLVMInitializeAArch64Target();
        LLVMInitializeAArch64TargetMC();
        LLVMInitializeAArch64AsmPrinter();
        LLVMInitializeAArch64AsmParser();
        LLVMInitializeX86TargetInfo();
        LLVMInitializeX86Target();
        LLVMInitializeX86TargetMC();
        LLVMInitializeX86AsmPrinter();
        LLVMInitializeX86AsmParser();
        install_fatal_error_handler(fatalError, nullptr);
    });
}

char *copyString(const std::string &text) {
    return strdup(text.c_str());
}

struct Diagnostics {
    std::string text;
};

void collectDiagnostic(const DiagnosticInfo *info, void *context) {
    if (info->getSeverity() != DS_Error) return;
    auto &text = static_cast<Diagnostics *>(context)->text;
    raw_string_ostream stream(text);
    DiagnosticPrinterRawOStream printer(stream);
    info->print(printer);
    stream << '\n';
}

double since(std::chrono::steady_clock::time_point &start) {
    auto now = std::chrono::steady_clock::now();
    double seconds = std::chrono::duration<double>(now - start).count();
    start = now;
    return seconds;
}

void optimize(Module &module, sb_llvm_compiler &compiler) {
    PipelineTuningOptions tuning;
    bool optimizing = compiler.optimization > 0;
    tuning.LoopUnrolling = optimizing;
    tuning.LoopInterleaving = optimizing;
    tuning.LoopVectorization = optimizing;
    tuning.SLPVectorization = optimizing;

    LoopAnalysisManager loops;
    FunctionAnalysisManager functions;
    CGSCCAnalysisManager sccs;
    ModuleAnalysisManager modules;
    PassBuilder builder(compiler.machine.get(), tuning);
    TargetLibraryInfoImpl libraries(compiler.triple);
    functions.registerPass([&] { return TargetLibraryAnalysis(libraries); });
    builder.registerModuleAnalyses(modules);
    builder.registerCGSCCAnalyses(sccs);
    builder.registerFunctionAnalyses(functions);
    builder.registerLoopAnalyses(loops);
    builder.crossRegisterProxies(loops, functions, sccs, modules);
    ModulePassManager passes = optimizing
        ? builder.buildPerModuleDefaultPipeline(OptimizationLevel::O2)
        : builder.buildO0DefaultPipeline(OptimizationLevel::O0);
    passes.run(module, modules);
}

std::unique_ptr<TargetMachine> createMachine(const sb_llvm_compiler &compiler) {
    TargetOptions targetOptions;
    targetOptions.FunctionSections = true;
    targetOptions.DebuggerTuning = compiler.triple.isOSDarwin() ? DebuggerKind::LLDB : DebuggerKind::GDB;
    targetOptions.EmitAddrsig = compiler.triple.isOSBinFormatELF();
    targetOptions.EnableTLSDESC = compiler.triple.isAArch64() && compiler.triple.isOSLinux();
    std::unique_ptr<TargetMachine> machine(compiler.target->createTargetMachine(
        compiler.triple, sb_llvm_cpu(compiler.name.c_str()), "", targetOptions, Reloc::PIC_, std::nullopt,
        compiler.optimization > 0 ? CodeGenOptLevel::Default : CodeGenOptLevel::None));
    // GlobalISel, LLVM's choice for AArch64 at -O0, cannot select
    // llvm.threadlocal.address or llvm.frameaddress, which most methods call.
    // It gives up on them, and they are selected a second time.
    if (machine && compiler.optimization == 0 && compiler.fastIsel) {
        machine->setGlobalISel(false);
        machine->setO0WantsFastISel(true);
        machine->setFastISel(true);
    }
    return machine;
}

} // namespace

extern "C" const char *sb_llvm_version(void) {
    return LLVM_VERSION_STRING;
}

extern "C" int sb_llvm_revision(void) {
    return 3;
}

extern "C" const char *sb_llvm_cpu(const char *name) {
    Triple triple(name);
    if (triple.isAArch64()) return triple.isOSDarwin() ? "apple-m1" : "generic";
    return triple.isOSDarwin() ? "penryn" : "x86-64";
}

extern "C" sb_llvm_compiler *sb_llvm_create(const sb_llvm_options *options, char **error) {
    initializeOnce();
    auto compiler = std::make_unique<sb_llvm_compiler>();
    compiler->triple = Triple(options->triple);
    compiler->optimization = options->optimization;
    compiler->verify = options->verify != 0;

    std::string message;
    const Target *target = TargetRegistry::lookupTarget(compiler->triple, message);
    if (!target) {
        *error = copyString("LLVM cannot compile for " + std::string(options->triple) + ": " + message);
        return nullptr;
    }
    compiler->name = options->triple;
    compiler->fastIsel = options->fast_isel != 0;
    compiler->target = target;
    compiler->machine = createMachine(*compiler);
    if (!compiler->machine) {
        *error = copyString("LLVM has no target machine for " + std::string(options->triple));
        return nullptr;
    }
    return compiler.release();
}

extern "C" void sb_llvm_destroy(sb_llvm_compiler *compiler) {
    delete compiler;
}

extern "C" int sb_llvm_compile(sb_llvm_compiler *compiler, const char *ir, size_t size, const char *name,
                               sb_llvm_buffer *object, sb_llvm_times *times, char **error) {
    currentModule = name;
    struct Reset {
        ~Reset() { currentModule = nullptr; }
    } reset;
    auto start = std::chrono::steady_clock::now();

    // A context for each module, which gives its memory back with it.
    LLVMContext context;
    Diagnostics diagnostics;
    context.setDiagnosticHandlerCallBack(collectDiagnostic, &diagnostics);

    // The parser reads up to a zero byte, which the copy has at its end.
    std::unique_ptr<MemoryBuffer> buffer = MemoryBuffer::getMemBufferCopy(StringRef(ir, size), name);
    SMDiagnostic parseError;
    std::unique_ptr<Module> module = parseIR(buffer->getMemBufferRef(), parseError, context);
    if (!module) {
        std::string text;
        raw_string_ostream stream(text);
        parseError.print(name, stream, false);
        *error = copyString(text);
        return 1;
    }
    // The ELF writer of a TargetMachine remembers the globals of each module's @llvm.used, by address, and
    // never forgets them. A later module's string at such an address would get a section of its own, so that
    // the same IR would not always give the same object.
    if (compiler->triple.isOSBinFormatELF()) compiler->machine = createMachine(*compiler);
    module->setTargetTriple(compiler->triple);
    module->setDataLayout(compiler->machine->createDataLayout());
    if (compiler->verify) {
        std::string text;
        raw_string_ostream stream(text);
        if (verifyModule(*module, &stream)) {
            *error = copyString(std::string(name) + ": " + text);
            return 1;
        }
    }
    double parsed = since(start);

    optimize(*module, *compiler);
    double optimized = since(start);

    SmallVector<char, 0> out;
    {
        raw_svector_ostream stream(out);
        legacy::PassManager passes;
        passes.add(new TargetLibraryInfoWrapperPass(compiler->triple));
        if (compiler->machine->addPassesToEmitFile(passes, stream, nullptr, CodeGenFileType::ObjectFile,
                                                   /*DisableVerify=*/true)) {
            *error = copyString("LLVM cannot write objects for " + compiler->triple.str());
            return 1;
        }
        passes.run(*module);
    }
    if (!diagnostics.text.empty()) {
        *error = copyString(std::string(name) + ": " + diagnostics.text);
        return 1;
    }
    object->size = out.size();
    object->data = static_cast<char *>(std::malloc(out.size() ? out.size() : 1));
    if (!object->data) {
        *error = copyString("out of memory");
        return 1;
    }
    std::memcpy(object->data, out.data(), out.size());
    if (times) *times = {parsed, optimized, since(start)};
    return 0;
}

extern "C" void sb_llvm_buffer_free(sb_llvm_buffer *buffer) {
    std::free(buffer->data);
    buffer->data = nullptr;
    buffer->size = 0;
}

extern "C" void sb_llvm_string_free(char *string) {
    std::free(string);
}
