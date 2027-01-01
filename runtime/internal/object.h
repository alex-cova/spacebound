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

#endif
