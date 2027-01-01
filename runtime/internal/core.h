// What the core of the runtime (spacebound_runtime.c) offers to other units.
#ifndef SB_INTERNAL_CORE_H
#define SB_INTERNAL_CORE_H

#include "common.h"

#pragma GCC visibility push(hidden)

typedef struct {
    const char *pkg;
    const char *module;
    unsigned char loader; // 0 bootstrap, 1 platform, 2 app
} jdk_pkg_t;

// The String of a C literal, found once for each place in the code.
#define LITERAL(text)                                                                              \
    ({                                                                                             \
        static void *literal_slot;                                                                 \
        void *known = __atomic_load_n(&literal_slot, __ATOMIC_ACQUIRE);                            \
        known ? known : spacebound_literal(&literal_slot, "" text, (int)sizeof(text) - 1);         \
    })

void *sb_new_text(const char *utf8, int len);
extern const jdk_pkg_t *sb_jdk_pkgs;
extern int sb_jdk_pkg_count;

typedef struct {
    const char *cls;
    const char *method;
    const char *file;
    int line; // -1 if not known, -2 for a native method
} call_place_t;

// A call in a trace: the address that it returns to, or a place for Thread.run
// and for what the program made up.
typedef struct {
    uintptr_t address;
    const call_place_t *given;
} trace_entry_t;

void *sb_string_of(const char *cstr);
int sb_lookup_exception_trace(void *obj, const trace_entry_t **trace, size_t *count);
void sb_remember_exception_trace(void *obj, const trace_entry_t *trace, size_t count);
void sb_set_private_ref(spacebound_class_t *cls, void *object, const char *name, void *value);
void sb_set_private_long(spacebound_class_t *cls, void *object, const char *name, long long value);
spacebound_class_t *sb_lookup_class(const char *name);

double sb_bits_d(unsigned long long bits);

int sb_double_compare_bits(unsigned long long ab, unsigned long long bb);

unsigned long long sb_double_to_long_bits(unsigned long long bits);

int sb_float_compare_bits(unsigned ab, unsigned bb);

void sb_format_fp(char *buf, size_t buflen, double value, int is_float);

#pragma GCC visibility pop

#endif
