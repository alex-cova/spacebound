#ifndef SPACEBOUND_CSHA256_H
#define SPACEBOUND_CSHA256_H

#include <stddef.h>
#include <stdint.h>

// Whether this processor has instructions for SHA-256 that `sb_sha256_blocks` uses.
int sb_sha256_available(void);

// Compress `blocks` blocks of 64 bytes into `state`. Only call it if
// `sb_sha256_available`.
void sb_sha256_blocks(uint32_t *state, const uint8_t *data, size_t blocks);

#endif
