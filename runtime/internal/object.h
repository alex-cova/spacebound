// The layout of objects that more than one unit reads.
#ifndef SB_OBJECT_H
#define SB_OBJECT_H

#include "common.h"

typedef struct {
    spacebound_class_t *cls; // synthesized per (element, dims)
    int32_t length;
    int32_t reserved;
} array_header_t;

#define ARRAY_DATA(a) ((char *)(a) + sizeof(array_header_t))

static inline int array_length_of(void *array) {
    return ((array_header_t *)array)->length;
}

// Orders the stores that made an object (header, length, contents) before
// the store that publishes it, as a constructor's fence does in compiled code
// (JLS 17.5, RT-006). Call it once a runtime producer has finished an object
// that it hands to compiled code. `dmb ish` on arm64; free on x86-64.
static inline void sb_publish(void) {
    atomic_thread_fence(memory_order_release);
}

#endif
