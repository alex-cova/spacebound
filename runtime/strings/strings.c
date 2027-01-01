// String storage and the accessors that the rest of the runtime uses.
// Only this file touches the fields of string_t; everything else goes
// through string_length, string_unit_at, string_copy_units, string_utf8,
// string_utf8_length and the producers, which all end with string_done.

#include "internal/common.h"
#include "internal/strings.h"

#ifndef SB_STRING_H
#define SB_STRING_H

// A String holds its UTF-16 units as the JDK does with compact strings: one
// byte per unit (Latin-1) when every unit is below 0x100, else two bytes per
// unit in native order. The form is canonical (UTF-16 only when a unit needs
// it), so two Strings are equal exactly when coder, length and bytes are.
// Lone surrogates are units like any other. After the units comes one zero
// unit, so the value of an ASCII String is also its C string.
//
// Compiled code reads `length_` and `coder_` and the units at fixed offsets
// (Codegen.swift, StringLayout); keep them where they are.
#include "internal/strings.h"
#include "internal/core.h"

_Static_assert(offsetof(string_t, length_) == 8, "compiled code reads the length here");
_Static_assert(offsetof(string_t, coder_) == 12, "compiled code reads the coder here");
_Static_assert(offsetof(string_t, value_) == 20, "compiled code reads the units here");


int sb_utf8_seq_len(unsigned char b) {
    if ((b & 0x80) == 0) {
        return 1;
    }
    if ((b & 0xE0) == 0xC0) {
        return 2;
    }
    if ((b & 0xF0) == 0xE0) {
        return 3;
    }
    if ((b & 0xF8) == 0xF0) {
        return 4;
    }
    return 1;
}

// Length of the sequence at p, clamped so a truncated tail counts bytewise.
int sb_seq_len_at(const char *p, int remaining) {
    int n = sb_utf8_seq_len((unsigned char)p[0]);
    return n > remaining ? 1 : n;
}

uint32_t sb_decode_seq(const char *s, int n) {
    const unsigned char *p = (const unsigned char *)s;
    switch (n) {
    case 2:
        return ((uint32_t)(p[0] & 0x1F) << 6) | (uint32_t)(p[1] & 0x3F);
    case 3:
        return ((uint32_t)(p[0] & 0x0F) << 12) | ((uint32_t)(p[1] & 0x3F) << 6) | (uint32_t)(p[2] & 0x3F);
    case 4:
        return ((uint32_t)(p[0] & 0x07) << 18) | ((uint32_t)(p[1] & 0x3F) << 12)
            | ((uint32_t)(p[2] & 0x3F) << 6) | (uint32_t)(p[3] & 0x3F);
    default:
        return p[0];
    }
}

// Encode a code point (surrogates included) as 1-4 bytes.
int sb_encode_code_point(uint32_t cp, char *out) {
    if (cp < 0x80) {
        out[0] = (char)cp;
        return 1;
    }
    if (cp < 0x800) {
        out[0] = (char)(0xC0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        out[0] = (char)(0xE0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | (cp >> 18));
    out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    out[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

int sb_is_ascii(const char *p, int n) {
    uint64_t seen = 0;
    int i = 0;
    for (; i + 8 <= n; i += 8) {
        uint64_t word;
        memcpy(&word, p + i, sizeof(word));
        seen |= word;
    }
    for (; i < n; i++) {
        seen |= (unsigned char)p[i];
    }
    return (seen & 0x8080808080808080u) == 0;
}

// Bytes needed for `n` units; a high surrogate followed by a low one
// combines into one 4-byte sequence.
static int units_encode(const uint16_t *units, int n, char *out) {
    int len = 0;
    char tmp[4];
    for (int i = 0; i < n; i++) {
        uint32_t cp = units[i];
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < n && units[i + 1] >= 0xDC00 && units[i + 1] <= 0xDFFF) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (units[i + 1] - 0xDC00);
            i++;
        }
        int k = sb_encode_code_point(cp, out ? out + len : tmp);
        len += k;
    }
    return len;
}


// Collections so far. A collection can move a String, or put another one in
// its place, so what a thread remembers about one counts only until the next.
static uint64_t text_collections;

void sb_forget_text_places(void) {
    text_collections++;
}

// ---------------------------------------------------------------------------
// Reading.
// ---------------------------------------------------------------------------








// Copies units `from` to `from + n` to `out`.
void sb_string_get_units(const string_t *s, int from, int n, uint16_t *out) {
    if (s->coder_ == STRING_UTF16) {
        memcpy(out, string_utf16(s) + from, (size_t)n * sizeof(uint16_t));
        return;
    }
    const uint8_t *p = string_latin1(s) + from;
    for (int i = 0; i < n; i++) {
        out[i] = p[i];
    }
}

// The UTF-16 units in a malloc'd array (free it); *count gets the length.
uint16_t *sb_string_copy_units(const string_t *s, int *count) {
    int n = s->length_;
    uint16_t *units = malloc(sizeof(uint16_t) * (size_t)(n > 0 ? n : 1));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    sb_string_get_units(s, 0, n, units);
    *count = n;
    return units;
}

// Bytes of the generalized UTF-8 of units: a pair is one 4-byte sequence and
// a lone surrogate a 3-byte one.
int sb_string_utf8_length(const string_t *s) {
    int n = s->length_;
    if (s->coder_ == STRING_LATIN1) {
        if (s->ascii_ == STRING_ASCII_YES) {
            return n;
        }
        const uint8_t *p = string_latin1(s);
        int len = n;
        for (int i = 0; i < n; i++) {
            len += p[i] >> 7;
        }
        return len;
    }
    return units_encode(string_utf16(s), n, NULL);
}

// Writes the generalized UTF-8 (string_utf8_length bytes) to `out`.
static void string_encode_utf8(const string_t *s, char *out) {
    int n = s->length_;
    if (s->coder_ == STRING_UTF16) {
        units_encode(string_utf16(s), n, out);
        return;
    }
    const uint8_t *p = string_latin1(s);
    for (int i = 0; i < n; i++) {
        uint8_t c = p[i];
        if (c < 0x80) {
            *out++ = (char)c;
        } else {
            *out++ = (char)(0xC0 | (c >> 6));
            *out++ = (char)(0x80 | (c & 0x3F));
        }
    }
}

// Conversions to UTF-8 that a thread made last. A collection can move a
// String or put another in its place, so an entry counts only in the
// collection period (`text_collections`) that made it.
#define STRING_UTF8_VIEWS 4
typedef struct {
    const string_t *string;
    uint64_t period;
    const char *text;
} string_utf8_view_t;
static _Thread_local string_utf8_view_t string_utf8_views[STRING_UTF8_VIEWS];
static _Thread_local unsigned string_utf8_view_next;

// A thread that ends forgets its conversions.
void sb_free_text_indexes(void) {
    memset(string_utf8_views, 0, sizeof(string_utf8_views));
}

// The text as NUL-terminated generalized UTF-8 (a pair as one 4-byte
// sequence, a lone surrogate as a 3-byte one), for C APIs, messages and
// names. For an ASCII String this is its own value; otherwise a copy in the
// heap, so the call can collect. The pointer is valid while the caller's
// frame holds it (stacks are scanned conservatively, interior pointers
// included); don't store it where the collector doesn't look.
const char *sb_string_utf8(const string_t *s) {
    if (string_is_ascii(s)) {
        return s->value_;
    }
    for (int i = 0; i < STRING_UTF8_VIEWS; i++) {
        string_utf8_view_t *v = &string_utf8_views[i];
        if (v->string == s && v->period == text_collections) {
            return v->text;
        }
    }
    int len = sb_string_utf8_length(s);
    char *text = sb_alloc_atomic((int64_t)len + 1);
    string_encode_utf8(s, text);
    text[len] = '\0';
    string_utf8_view_t *v = &string_utf8_views[string_utf8_view_next++ % STRING_UTF8_VIEWS];
    *v = (string_utf8_view_t){s, text_collections, text};
    return text;
}

const char *sb_string_bytes(void *string, int *length) {
    *length = sb_string_utf8_length(string);
    return sb_string_utf8(string);
}

// Units and the widest unit of `n` bytes of generalized UTF-8, decoded as
// utf8_decode_units does: a 4-byte sequence of U+10000-U+10FFFF is a pair,
// any other sequence one unit (U+FFFD above U+FFFF), and a byte that starts
// no sequence one unit of its own value.
int sb_utf8_measure(const char *p, int n, uint32_t *widest) {
    uint32_t wide = 0;
    int units = 0;
    for (int i = 0; i < n;) {
        int k = sb_seq_len_at(p + i, n - i);
        uint32_t cp = sb_decode_seq(p + i, k);
        if (k == 4 && cp >= 0x10000 && cp <= 0x10FFFF) {
            units += 2;
            wide = 0xFFFF;
        } else {
            units++;
            cp = cp <= 0xFFFF ? cp : 0xFFFD;
            wide = cp > wide ? cp : wide;
        }
        i += k;
    }
    *widest = wide;
    return units;
}

// Decodes `n` bytes of generalized UTF-8 into units.
void sb_utf8_decode_units(const char *p, int n, uint16_t *out) {
    for (int i = 0; i < n;) {
        int k = sb_seq_len_at(p + i, n - i);
        uint32_t cp = sb_decode_seq(p + i, k);
        if (k == 4 && cp >= 0x10000 && cp <= 0x10FFFF) {
            *out++ = (uint16_t)(0xD800 + ((cp - 0x10000) >> 10));
            *out++ = (uint16_t)(0xDC00 + ((cp - 0x10000) & 0x3FF));
        } else {
            *out++ = (uint16_t)(cp <= 0xFFFF ? cp : 0xFFFD);
        }
        i += k;
    }
}

// The text equals these `n` bytes of generalized UTF-8. Never allocates, so
// it may run under locks.
int sb_string_equals_utf8(const string_t *s, const char *p, size_t n) {
    if (string_is_ascii(s)) {
        return (size_t)s->length_ == n && memcmp(s->value_, p, n) == 0;
    }
    int len = (int)n;
    int at = 0;
    for (int i = 0; i < len;) {
        int k = sb_seq_len_at(p + i, len - i);
        uint32_t cp = sb_decode_seq(p + i, k);
        if (k == 4 && cp >= 0x10000 && cp <= 0x10FFFF) {
            if (at + 2 > s->length_ || string_unit_at(s, at) != (int)(0xD800 + ((cp - 0x10000) >> 10))
                || string_unit_at(s, at + 1) != (int)(0xDC00 + ((cp - 0x10000) & 0x3FF))) {
                return 0;
            }
            at += 2;
        } else {
            if (at + 1 > s->length_ || string_unit_at(s, at) != (int)(cp <= 0xFFFF ? cp : 0xFFFD)) {
                return 0;
            }
            at++;
        }
        i += k;
    }
    return at == s->length_;
}



// Units `at` to `at + n` of `s` are units `from` to `from + n` of `p`; both
// ranges are in bounds.
int sb_string_region_equals(const string_t *s, int at, const string_t *p, int from, int n) {
    if (s->coder_ == p->coder_) {
        size_t shift = s->coder_;
        return memcmp(s->value_ + ((size_t)at << shift), p->value_ + ((size_t)from << shift), (size_t)n << shift) == 0;
    }
    for (int i = 0; i < n; i++) {
        if (string_unit_at(s, at + i) != string_unit_at(p, from + i)) {
            return 0;
        }
    }
    return 1;
}


// Java's String.hashCode, kept in the String.
int32_t sb_string_hash_code(string_t *s) {
    int32_t known = atomic_load_explicit(&s->hash_, memory_order_relaxed);
    if (known) {
        return known;
    }
    uint32_t h = 0;
    int n = s->length_;
    if (s->coder_ == STRING_LATIN1) {
        const uint8_t *p = string_latin1(s);
        for (int i = 0; i < n; i++) {
            h = 31 * h + p[i];
        }
    } else {
        const uint16_t *p = string_utf16(s);
        for (int i = 0; i < n; i++) {
            h = 31 * h + p[i];
        }
    }
    atomic_store_explicit(&s->hash_, (int32_t)h, memory_order_relaxed);
    return (int32_t)h;
}

// Java's hash code of the text of `n` bytes of generalized UTF-8.
int32_t sb_utf8_hash_code(const char *p, int n) {
    uint32_t h = 0;
    for (int i = 0; i < n;) {
        int k = sb_seq_len_at(p + i, n - i);
        uint32_t cp = sb_decode_seq(p + i, k);
        if (k == 4 && cp >= 0x10000 && cp <= 0x10FFFF) {
            h = 31 * h + (0xD800 + ((cp - 0x10000) >> 10));
            h = 31 * h + (0xDC00 + ((cp - 0x10000) & 0x3FF));
        } else {
            h = 31 * h + (cp <= 0xFFFF ? cp : 0xFFFD);
        }
        i += k;
    }
    return (int32_t)h;
}

// ---------------------------------------------------------------------------
// Making Strings. A producer allocates with string_alloc_latin1 or
// string_alloc_utf16 (or string_header in memory of its own), writes the units
// through string_latin1_buffer or string_utf16_buffer, and hands the String
// over with string_done, which makes the form canonical.
// ---------------------------------------------------------------------------


// A String of `n` units still to be written, in zeroed memory of
// string_size(n, coder) bytes.
static string_t *string_header(void *memory, int n, int coder) {
    string_t *s = memory;
    s->cls = &spacebound_String_class;
    s->length_ = n;
    s->coder_ = (uint8_t)coder;
    s->ascii_ = coder == STRING_LATIN1 ? STRING_ASCII_UNKNOWN : STRING_ASCII_NO;
    atomic_init(&s->hash_, 0);
    return s;
}

string_t *sb_string_alloc_latin1(int n) {
    return string_header(sb_alloc_atomic((int64_t)string_size(n, STRING_LATIN1)), n, STRING_LATIN1);
}

static string_t *string_alloc_utf16(int n) {
    return string_header(sb_alloc_atomic((int64_t)string_size(n, STRING_UTF16)), n, STRING_UTF16);
}

string_t *sb_string_alloc_coder(int n, int coder) {
    return coder == STRING_UTF16 ? string_alloc_utf16(n) : sb_string_alloc_latin1(n);
}




// Widest of `n` units.
uint16_t sb_units_widest(const uint16_t *units, int n) {
    uint16_t wide = 0;
    for (int i = 0; i < n; i++) {
        wide |= units[i];
    }
    return wide;
}



string_t *sb_string_from_latin1(const uint8_t *bytes, int n) {
    string_t *s = sb_string_alloc_latin1(n);
    memcpy(s->value_, bytes, (size_t)n);
    return string_done(s);
}

string_t *sb_string_from_units(const uint16_t *units, int n) {
    if (sb_units_widest(units, n) <= 0xFF) {
        string_t *s = sb_string_alloc_latin1(n);
        uint8_t *to = string_latin1_buffer(s);
        for (int i = 0; i < n; i++) {
            to[i] = (uint8_t)units[i];
        }
        return string_done(s);
    }
    string_t *s = string_alloc_utf16(n);
    memcpy(s->value_, units, (size_t)n * sizeof(uint16_t));
    return string_finish(s);
}

// The String of `len` bytes of generalized UTF-8, in zeroed memory from
// `allocate` (heap or malloc).
string_t *sb_string_decode_with(void *(*allocate)(size_t), const char *utf8, int len) {
    if (sb_is_ascii(utf8, len)) {
        string_t *s = string_header(allocate(string_size(len, STRING_LATIN1)), len, STRING_LATIN1);
        memcpy(s->value_, utf8, (size_t)len);
        string_set_ascii(s, 1);
        return string_done(s);
    }
    uint32_t widest = 0;
    int n = sb_utf8_measure(utf8, len, &widest);
    if (widest <= 0xFF) {
        string_t *s = string_header(allocate(string_size(n, STRING_LATIN1)), n, STRING_LATIN1);
        uint8_t *to = string_latin1_buffer(s);
        for (int i = 0; i < len;) {
            int k = sb_seq_len_at(utf8 + i, len - i);
            *to++ = (uint8_t)sb_decode_seq(utf8 + i, k);
            i += k;
        }
        string_set_ascii(s, 0);
        return string_done(s);
    }
    string_t *s = string_header(allocate(string_size(n, STRING_UTF16)), n, STRING_UTF16);
    sb_utf8_decode_units(utf8, len, string_utf16_buffer(s));
    return string_done(s);
}

static void *string_heap_memory(size_t size) {
    return sb_alloc_atomic((int64_t)size);
}

// A new String of `len` bytes of generalized UTF-8.
string_t *sb_string_from_utf8(const char *utf8, int len) {
    return sb_string_decode_with(string_heap_memory, utf8, len);
}

// A new String with the text of `s`.
string_t *sb_string_copy(const string_t *s) {
    string_t *copy = sb_string_alloc_coder(s->length_, s->coder_);
    memcpy(copy->value_, s->value_, (size_t)s->length_ << s->coder_);
    copy->ascii_ = s->ascii_;
    return string_done(copy);
}

// Units `begin` to `end` of `s` as a new String.
string_t *sb_string_slice(const string_t *s, int begin, int end) {
    int n = end - begin;
    if (s->coder_ == STRING_LATIN1) {
        string_t *part = sb_string_alloc_latin1(n);
        memcpy(part->value_, string_latin1(s) + begin, (size_t)n);
        if (s->ascii_ == STRING_ASCII_YES) {
            string_set_ascii(part, 1);
        }
        return string_done(part);
    }
    return sb_string_from_units(string_utf16(s) + begin, n);
}

void sb_throw_string_index(int index, int length) {
    char buf[96];
    snprintf(buf, sizeof(buf), "Index %d out of bounds for length %d", index, length);
    spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
}

#endif
