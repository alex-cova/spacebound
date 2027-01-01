// What the core uses of system/properties.c.
#ifndef SB_INTERNAL_PROPERTIES_H
#define SB_INTERNAL_PROPERTIES_H

#include "common.h"

#pragma GCC visibility push(hidden)

void sb_sysprop_roots(void (*mark)(uintptr_t));

#pragma GCC visibility pop

#endif
