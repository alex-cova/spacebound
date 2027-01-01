// What arrays offers to other units.
#ifndef SB_INTERNAL_ARRAYS_H
#define SB_INTERNAL_ARRAYS_H

#include "common.h"

#pragma GCC visibility push(hidden)



void sb_arrays_deep_tostring_rec(void *a, char **buf, int *len, int *cap, void **seen, int *seen_n, int seen_cap);

int sb_arrays_range_check(int length, int from, int to);

#pragma GCC visibility pop

#endif
