// The String of the runtime, and what units other than the one that has it use.
#ifndef SB_INTERNAL_STRINGS_H
#define SB_INTERNAL_STRINGS_H

#include "common.h"

#pragma GCC visibility push(hidden)

enum { STRING_LATIN1 = 0, STRING_UTF16 = 1 };
enum { STRING_ASCII_NO = 0, STRING_ASCII_YES = 1, STRING_ASCII_UNKNOWN = 2 };

typedef struct {
    spacebound_class_t *cls;
    int32_t length_; // UTF-16 units
    uint8_t coder_; // STRING_LATIN1 or STRING_UTF16
    uint8_t ascii_; // Latin-1 with every unit below 0x80 (STRING_ASCII_*)
    uint16_t spare_;
    _Atomic(int32_t) hash_; // Java's hash code, or 0 until first computed, as in the JVM
    char value_[];
} string_t;

int sb_string_utf8_length(const string_t *s);
const char *sb_string_utf8(const string_t *s);

#pragma GCC visibility pop

#endif
