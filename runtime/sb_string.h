// String storage and the accessors that the rest of the runtime uses.
// Only this file touches the fields of string_t; everything else goes
// through string_length, string_unit_at, string_copy_units, string_utf8,
// string_utf8_length and the producers, which all end with string_done.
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

_Static_assert(offsetof(string_t, length_) == 8, "compiled code reads the length here");
_Static_assert(offsetof(string_t, coder_) == 12, "compiled code reads the coder here");
_Static_assert(offsetof(string_t, value_) == 20, "compiled code reads the units here");

static inline string_t *string_done(string_t *s);

static int utf8_seq_len(unsigned char b) {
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
static int seq_len_at(const char *p, int remaining) {
    int n = utf8_seq_len((unsigned char)p[0]);
    return n > remaining ? 1 : n;
}

static uint32_t decode_seq(const char *s, int n) {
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
static int encode_code_point(uint32_t cp, char *out) {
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

static int is_ascii(const char *p, int n) {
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
        int k = encode_code_point(cp, out ? out + len : tmp);
        len += k;
    }
    return len;
}


// Collections so far. A collection can move a String, or put another one in
// its place, so what a thread remembers about one counts only until the next.
static uint64_t text_collections;

static void forget_text_places(void) {
    text_collections++;
}

// ---------------------------------------------------------------------------
// Reading.
// ---------------------------------------------------------------------------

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

// Copies units `from` to `from + n` to `out`.
static void string_get_units(const string_t *s, int from, int n, uint16_t *out) {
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
static uint16_t *string_copy_units(const string_t *s, int *count) {
    int n = s->length_;
    uint16_t *units = malloc(sizeof(uint16_t) * (size_t)(n > 0 ? n : 1));
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    string_get_units(s, 0, n, units);
    *count = n;
    return units;
}

// Bytes of the generalized UTF-8 of units: a pair is one 4-byte sequence and
// a lone surrogate a 3-byte one.
static int string_utf8_length(const string_t *s) {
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
static void free_text_indexes(void) {
    memset(string_utf8_views, 0, sizeof(string_utf8_views));
}

// The text as NUL-terminated generalized UTF-8 (a pair as one 4-byte
// sequence, a lone surrogate as a 3-byte one), for C APIs, messages and
// names. For an ASCII String this is its own value; otherwise a copy in the
// heap, so the call can collect. The pointer is valid while the caller's
// frame holds it (stacks are scanned conservatively, interior pointers
// included); don't store it where the collector doesn't look.
static const char *string_utf8(const string_t *s) {
    if (string_is_ascii(s)) {
        return s->value_;
    }
    for (int i = 0; i < STRING_UTF8_VIEWS; i++) {
        string_utf8_view_t *v = &string_utf8_views[i];
        if (v->string == s && v->period == text_collections) {
            return v->text;
        }
    }
    int len = string_utf8_length(s);
    char *text = alloc_atomic((int64_t)len + 1);
    string_encode_utf8(s, text);
    text[len] = '\0';
    string_utf8_view_t *v = &string_utf8_views[string_utf8_view_next++ % STRING_UTF8_VIEWS];
    *v = (string_utf8_view_t){s, text_collections, text};
    return text;
}

static const char *string_bytes(void *string, int *length) {
    *length = string_utf8_length(string);
    return string_utf8(string);
}

// Units and the widest unit of `n` bytes of generalized UTF-8, decoded as
// utf8_decode_units does: a 4-byte sequence of U+10000-U+10FFFF is a pair,
// any other sequence one unit (U+FFFD above U+FFFF), and a byte that starts
// no sequence one unit of its own value.
static int utf8_measure(const char *p, int n, uint32_t *widest) {
    uint32_t wide = 0;
    int units = 0;
    for (int i = 0; i < n;) {
        int k = seq_len_at(p + i, n - i);
        uint32_t cp = decode_seq(p + i, k);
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
static void utf8_decode_units(const char *p, int n, uint16_t *out) {
    for (int i = 0; i < n;) {
        int k = seq_len_at(p + i, n - i);
        uint32_t cp = decode_seq(p + i, k);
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
static int string_equals_utf8(const string_t *s, const char *p, size_t n) {
    if (string_is_ascii(s)) {
        return (size_t)s->length_ == n && memcmp(s->value_, p, n) == 0;
    }
    int len = (int)n;
    int at = 0;
    for (int i = 0; i < len;) {
        int k = seq_len_at(p + i, len - i);
        uint32_t cp = decode_seq(p + i, k);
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

static inline int string_equals_cstr(const string_t *s, const char *c) {
    return string_equals_utf8(s, c, strlen(c));
}

// Same text; both are canonical.
static inline int string_same_text(const string_t *a, const string_t *b) {
    return a->length_ == b->length_ && a->coder_ == b->coder_
        && memcmp(a->value_, b->value_, (size_t)a->length_ << a->coder_) == 0;
}

// Units `at` to `at + n` of `s` are units `from` to `from + n` of `p`; both
// ranges are in bounds.
static int string_region_equals(const string_t *s, int at, const string_t *p, int from, int n) {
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

static inline int32_t string_known_hash(const string_t *s) {
    return atomic_load_explicit(&s->hash_, memory_order_relaxed);
}

// Java's String.hashCode, kept in the String.
static int32_t string_hash_code(string_t *s) {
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
static int32_t utf8_hash_code(const char *p, int n) {
    uint32_t h = 0;
    for (int i = 0; i < n;) {
        int k = seq_len_at(p + i, n - i);
        uint32_t cp = decode_seq(p + i, k);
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

static inline size_t string_size(int n, int coder) {
    // The units start at offset 20; sizeof(string_t) would add the 4 bytes
    // of padding after them that its 8-byte alignment asks for.
    return offsetof(string_t, value_) + ((size_t)n + 1) * (coder == STRING_UTF16 ? 2 : 1);
}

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

static string_t *string_alloc_latin1(int n) {
    return string_header(alloc_atomic((int64_t)string_size(n, STRING_LATIN1)), n, STRING_LATIN1);
}

static string_t *string_alloc_utf16(int n) {
    return string_header(alloc_atomic((int64_t)string_size(n, STRING_UTF16)), n, STRING_UTF16);
}

static string_t *string_alloc_coder(int n, int coder) {
    return coder == STRING_UTF16 ? string_alloc_utf16(n) : string_alloc_latin1(n);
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

// Widest of `n` units.
static uint16_t units_widest(const uint16_t *units, int n) {
    uint16_t wide = 0;
    for (int i = 0; i < n; i++) {
        wide |= units[i];
    }
    return wide;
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
        if (units_widest(units, n) <= 0xFF) {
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
        s->ascii_ = is_ascii(s->value_, n) ? STRING_ASCII_YES : STRING_ASCII_NO;
    }
    return string_finish(s);
}

static string_t *string_from_latin1(const uint8_t *bytes, int n) {
    string_t *s = string_alloc_latin1(n);
    memcpy(s->value_, bytes, (size_t)n);
    return string_done(s);
}

static string_t *string_from_units(const uint16_t *units, int n) {
    if (units_widest(units, n) <= 0xFF) {
        string_t *s = string_alloc_latin1(n);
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
static string_t *string_decode_with(void *(*allocate)(size_t), const char *utf8, int len) {
    if (is_ascii(utf8, len)) {
        string_t *s = string_header(allocate(string_size(len, STRING_LATIN1)), len, STRING_LATIN1);
        memcpy(s->value_, utf8, (size_t)len);
        string_set_ascii(s, 1);
        return string_done(s);
    }
    uint32_t widest = 0;
    int n = utf8_measure(utf8, len, &widest);
    if (widest <= 0xFF) {
        string_t *s = string_header(allocate(string_size(n, STRING_LATIN1)), n, STRING_LATIN1);
        uint8_t *to = string_latin1_buffer(s);
        for (int i = 0; i < len;) {
            int k = seq_len_at(utf8 + i, len - i);
            *to++ = (uint8_t)decode_seq(utf8 + i, k);
            i += k;
        }
        string_set_ascii(s, 0);
        return string_done(s);
    }
    string_t *s = string_header(allocate(string_size(n, STRING_UTF16)), n, STRING_UTF16);
    utf8_decode_units(utf8, len, string_utf16_buffer(s));
    return string_done(s);
}

static void *string_heap_memory(size_t size) {
    return alloc_atomic((int64_t)size);
}

// A new String of `len` bytes of generalized UTF-8.
static string_t *string_from_utf8(const char *utf8, int len) {
    return string_decode_with(string_heap_memory, utf8, len);
}

// A new String with the text of `s`.
static string_t *string_copy(const string_t *s) {
    string_t *copy = string_alloc_coder(s->length_, s->coder_);
    memcpy(copy->value_, s->value_, (size_t)s->length_ << s->coder_);
    copy->ascii_ = s->ascii_;
    return string_done(copy);
}

// Units `begin` to `end` of `s` as a new String.
static string_t *string_slice(const string_t *s, int begin, int end) {
    int n = end - begin;
    if (s->coder_ == STRING_LATIN1) {
        string_t *part = string_alloc_latin1(n);
        memcpy(part->value_, string_latin1(s) + begin, (size_t)n);
        if (s->ascii_ == STRING_ASCII_YES) {
            string_set_ascii(part, 1);
        }
        return string_done(part);
    }
    return string_from_units(string_utf16(s) + begin, n);
}

static void throw_string_index(int index, int length) {
    char buf[96];
    snprintf(buf, sizeof(buf), "Index %d out of bounds for length %d", index, length);
    spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
}

#endif
