// DEFLATE, for where the system has no library for it (io/inflate.c).
#ifndef SB_INTERNAL_INFLATE_H
#define SB_INTERNAL_INFLATE_H

#include "common.h"

#pragma GCC visibility push(hidden)

int sb_inflate_all(unsigned char *out, size_t out_size, size_t known, const unsigned char *in, size_t in_size);

#pragma GCC visibility pop

#endif
