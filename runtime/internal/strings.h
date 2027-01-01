// The String of the runtime, and what units other than the one that has it use.
#ifndef SB_INTERNAL_STRINGS_H
#define SB_INTERNAL_STRINGS_H

#include "common.h"
#include "object.h"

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

uint32_t sb_decode_seq(const char *s, int n);
int sb_encode_code_point(uint32_t cp, char *out);
void sb_forget_text_places(void);
void sb_free_text_indexes(void);
int sb_is_ascii(const char *p, int n);
int sb_seq_len_at(const char *p, int remaining);
string_t *sb_string_alloc_coder(int n, int coder);
string_t *sb_string_alloc_latin1(int n);
string_t *sb_string_copy(const string_t *s);
uint16_t *sb_string_copy_units(const string_t *s, int *count);
string_t *sb_string_decode_with(void *(*allocate)(size_t), const char *utf8, int len);
int sb_string_equals_utf8(const string_t *s, const char *p, size_t n);
string_t *sb_string_from_latin1(const uint8_t *bytes, int n);
string_t *sb_string_from_units(const uint16_t *units, int n);
string_t *sb_string_from_utf8(const char *utf8, int len);
void sb_string_get_units(const string_t *s, int from, int n, uint16_t *out);
int32_t sb_string_hash_code(string_t *s);
int sb_string_region_equals(const string_t *s, int at, const string_t *p, int from, int n);
string_t *sb_string_slice(const string_t *s, int begin, int end);
void sb_throw_string_index(int index, int length);
uint16_t sb_units_widest(const uint16_t *units, int n);
void sb_utf8_decode_units(const char *p, int n, uint16_t *out);
int32_t sb_utf8_hash_code(const char *p, int n);
int sb_utf8_measure(const char *p, int n, uint32_t *widest);
int sb_utf8_seq_len(unsigned char b);

static inline string_t *string_done(string_t *s);

static inline int string_length(const string_t *s) {
    return s->length_;
}

static inline int string_is_empty(const string_t *s) {
    return s->length_ == 0;
}

static inline int string_is_latin1(const string_t *s) {
    return s->coder_ == STRING_LATIN1;
}

// Every unit is below 0x80, so the units are also the UTF-8 bytes.
static inline int string_is_ascii(const string_t *s) {
    return s->coder_ == STRING_LATIN1 && s->ascii_ == STRING_ASCII_YES;
}

static inline const uint8_t *string_latin1(const string_t *s) {
    return (const uint8_t *)s->value_;
}

static inline const uint16_t *string_utf16(const string_t *s) {
    return (const uint16_t *)(const void *)s->value_;
}

// UTF-16 unit `index`, which the String has.
static inline int string_unit_at(const string_t *s, int index) {
    return s->coder_ == STRING_LATIN1 ? string_latin1(s)[index] : string_utf16(s)[index];
}

static inline int string_equals_cstr(const string_t *s, const char *c) {
    return sb_string_equals_utf8(s, c, strlen(c));
}

// Same text; both are canonical.
static inline int string_same_text(const string_t *a, const string_t *b) {
    return a->length_ == b->length_ && a->coder_ == b->coder_
        && memcmp(a->value_, b->value_, (size_t)a->length_ << a->coder_) == 0;
}

static inline int32_t string_known_hash(const string_t *s) {
    return atomic_load_explicit(&s->hash_, memory_order_relaxed);
}

static inline size_t string_size(int n, int coder) {
    // The units start at offset 20; sizeof(string_t) would add the 4 bytes
    // of padding after them that its 8-byte alignment asks for.
    return offsetof(string_t, value_) + ((size_t)n + 1) * (coder == STRING_UTF16 ? 2 : 1);
}

static inline uint8_t *string_latin1_buffer(string_t *s) {
    return (uint8_t *)s->value_;
}

static inline uint16_t *string_utf16_buffer(string_t *s) {
    return (uint16_t *)(void *)s->value_;
}

// A producer that knows its Latin-1 text is ASCII (or not) can say so.
static inline void string_set_ascii(string_t *s, int ascii) {
    s->ascii_ = ascii ? STRING_ASCII_YES : STRING_ASCII_NO;
}

// The one place where a String that the runtime made is complete and can be
// handed to compiled code or other threads. Producers call it through
// string_done, or directly when the String is canonical already. The release
// fence orders the header and unit stores before the store that publishes
// the String (RT-006); a producer must not call sb_publish itself.
static inline string_t *string_finish(string_t *s) {
    sb_publish();
    return s;
}

// Makes a new String canonical, then string_finish.
static inline string_t *string_done(string_t *s) {
    int n = s->length_;
    if (s->coder_ == STRING_UTF16) {
        const uint16_t *units = string_utf16(s);
        if (sb_units_widest(units, n) <= 0xFF) {
            // Units of at most 8 bits: Latin-1, in place. Byte i is written
            // after unit i, the last that it overlaps, was read.
            uint8_t *bytes = (uint8_t *)s->value_;
            for (int i = 0; i < n; i++) {
                bytes[i] = (uint8_t)units[i];
            }
            bytes[n] = 0;
            bytes[n + 1] = 0;
            s->coder_ = STRING_LATIN1;
            s->ascii_ = STRING_ASCII_UNKNOWN;
        }
    }
    if (s->ascii_ == STRING_ASCII_UNKNOWN) {
        s->ascii_ = sb_is_ascii(s->value_, n) ? STRING_ASCII_YES : STRING_ASCII_NO;
    }
    return string_finish(s);
}

const char *sb_string_bytes(void *string, int *length);

#pragma GCC visibility pop

#endif
