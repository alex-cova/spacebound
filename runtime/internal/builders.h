// The buffer of a StringBuilder or StringBuffer.
#ifndef SB_INTERNAL_BUILDERS_H
#define SB_INTERNAL_BUILDERS_H

#include "common.h"
#include "object.h"
#include "strings.h"
#include "core.h"
#include "gc.h"

extern spacebound_class_t spacebound_StringBuffer_class;

#pragma GCC visibility push(hidden)

void sb_grow(sb_t *sb, int room);
void sb_grow_to(sb_t *sb, int room, int coder);
void sb_note_units(sb_t *sb);
void sb_put_string_range(sb_t *sb, const string_t *s, int from, int n);
void sb_put_unit(sb_t *sb, int unit);
void sb_put_utf16(sb_t *sb, const uint16_t *units, int n);
void sb_reserve(sb_t *sb, int extra);
void sb_reserve_coder(sb_t *sb, int extra, int coder);
void sb_splice_string(sb_t *sb, int begin, int end, const string_t *s);
void sb_splice_units(sb_t *sb, int begin, int end, const uint16_t *units, int n);
/*DECLS*/
// Copies `n` bytes that don't overlap. Most texts are a few bytes, where a call
// of memcpy takes longer than the copy.
static inline void copy_text(char *to, const char *from, size_t n) {
    if (n > 16) {
        memcpy(to, from, n);
    } else if (n >= 8) {
        uint64_t first, last;
        memcpy(&first, from, 8);
        memcpy(&last, from + n - 8, 8);
        memcpy(to, &first, 8);
        memcpy(to + n - 8, &last, 8);
    } else if (n >= 4) {
        uint32_t first, last;
        memcpy(&first, from, 4);
        memcpy(&last, from + n - 4, 4);
        memcpy(to, &first, 4);
        memcpy(to + n - 4, &last, 4);
    } else if (n > 0) {
        to[0] = from[0];
        to[n / 2] = from[n / 2];
        to[n - 1] = from[n - 1];
    }
}

static inline uint8_t *sb_latin1(const sb_t *sb) {
    return (uint8_t *)sb->buf;
}

static inline uint16_t *sb_utf16(const sb_t *sb) {
    return (uint16_t *)(void *)sb->buf;
}

static inline int sb_unit_at(const sb_t *sb, int index) {
    return sb->coder == STRING_LATIN1 ? sb_latin1(sb)[index] : sb_utf16(sb)[index];
}

static inline void sb_added(sb_t *sb, int n) {
    sb->count += n;
    if (sb->count > sb->ccap) {
        sb_note_units(sb);
    }
}

// Adds `n` Latin-1 units; `ascii` says whether all are below 0x80.
static inline void sb_put_latin1(sb_t *sb, const uint8_t *units, int n, int ascii) {
    if (sb->coder == STRING_LATIN1) {
        if (n > sb->room - sb->count) {
            sb_reserve(sb, n);
        }
        copy_text(sb->buf + sb->count, (const char *)units, (size_t)n);
        sb->ascii &= ascii;
    } else {
        if (n > sb->room - sb->count) {
            sb_reserve(sb, n);
        }
        uint16_t *to = sb_utf16(sb) + sb->count;
        for (int i = 0; i < n; i++) {
            to[i] = units[i];
        }
    }
    sb_added(sb, n);
}

// Adds `n` ASCII bytes.
static inline void sb_put_ascii(sb_t *sb, const char *text, int n) {
    sb_put_latin1(sb, (const uint8_t *)text, n, 1);
}

#pragma GCC visibility pop

#endif
