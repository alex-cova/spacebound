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

#pragma GCC visibility pop

#endif
