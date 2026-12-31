// The C interface of the LLVM bridge: LLVM IR in memory to an object file in
// memory. See sb_llvm.cpp.
#ifndef SB_LLVM_H
#define SB_LLVM_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Compiles modules for one target at one optimization level. One thread at a
/// time may use it; each worker has its own.
typedef struct sb_llvm_compiler sb_llvm_compiler;

typedef struct {
    /// The triple that Clang would use, such as arm64-apple-macosx26.0.0.
    const char *triple;
    /// 0 or 2.
    int optimization;
    /// Run the IR verifier on every module.
    int verify;
    /// Select instructions with FastISel at optimization 0. Without it, and
    /// always at 2, LLVM chooses as it does for the target.
    int fast_isel;
} sb_llvm_options;

typedef struct {
    char *data;
    size_t size;
} sb_llvm_buffer;

/// Seconds that the last compile took in each stage.
typedef struct {
    double parse;
    double optimize;
    double emit;
} sb_llvm_times;

/// NULL on failure, with a message in `error`, which `sb_llvm_string_free`
/// takes back.
sb_llvm_compiler *sb_llvm_create(const sb_llvm_options *options, char **error);
void sb_llvm_destroy(sb_llvm_compiler *compiler);

/// Compiles the textual IR of one module. Returns 0 and fills `object`, or
/// returns nonzero with a message in `error`. `name` names the module in
/// messages. `times` may be NULL.
int sb_llvm_compile(sb_llvm_compiler *compiler, const char *ir, size_t size, const char *name,
                    sb_llvm_buffer *object, sb_llvm_times *times, char **error);

void sb_llvm_buffer_free(sb_llvm_buffer *buffer);
void sb_llvm_string_free(char *string);

/// The version of the linked LLVM, such as "22.1.8".
const char *sb_llvm_version(void);
/// Changes when the bridge would make another object from the same IR.
int sb_llvm_revision(void);
/// The processor that objects for `triple` are made for.
const char *sb_llvm_cpu(const char *triple);

#ifdef __cplusplus
}
#endif

#endif
