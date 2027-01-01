// StringBuilder and StringBuffer.

#include "internal/common.h"
#include <math.h>
#include <float.h>
#include <limits.h>
#include "internal/builders.h"




void sb_note_units(sb_t *sb) {
    if (sb->count <= sb->ccap) {
        return;
    }
    int next = sb->ccap * 2 + 2;
    if (next < sb->count) {
        next = sb->count;
    }
    sb->ccap = next;
}

// A new buffer for `room` units of `coder`, with the units so far.
void sb_grow_to(sb_t *sb, int room, int coder) {
    char *grown = sb_alloc_atomic((int64_t)room << coder);
    if (sb->count > 0) {
        if (coder == sb->coder) {
            memcpy(grown, sb->buf, (size_t)sb->count << coder);
        } else {
            // Latin-1 to UTF-16.
            const uint8_t *from = sb_latin1(sb);
            uint16_t *to = (uint16_t *)(void *)grown;
            for (int i = 0; i < sb->count; i++) {
                to[i] = from[i];
            }
        }
    }
    sb->buf = grown;
    sb->room = room;
    if (coder != sb->coder) {
        sb->coder = coder;
        sb->ascii = 0;
    }
    sb_gc_touch((void **)&sb->buf);
}

void sb_grow(sb_t *sb, int room) {
    sb_grow_to(sb, room, sb->coder);
}

// Room for `extra` more units, in a buffer of at least `coder`.
void sb_reserve_coder(sb_t *sb, int extra, int coder) {
    coder |= sb->coder;
    int64_t need = (int64_t)sb->count + extra;
    if (need <= sb->room && coder == sb->coder) {
        return;
    }
    int64_t next = sb->room;
    if (need > next) {
        next = next == 0 ? 32 : next * 2;
        while (next < need) {
            next *= 2;
        }
        if (next > 2147483647) {
            next = need;
        }
    }
    sb_grow_to(sb, (int)next, coder);
}

void sb_reserve(sb_t *sb, int extra) {
    sb_reserve_coder(sb, extra, STRING_LATIN1);
}




// Adds `n` UTF-16 units.
void sb_put_utf16(sb_t *sb, const uint16_t *units, int n) {
    uint16_t widest = sb_units_widest(units, n);
    if (widest <= 0xFF && sb->coder == STRING_LATIN1) {
        sb_reserve(sb, n);
        uint8_t *to = sb_latin1(sb) + sb->count;
        for (int i = 0; i < n; i++) {
            to[i] = (uint8_t)units[i];
        }
        sb->ascii &= widest < 0x80;
    } else {
        sb_reserve_coder(sb, n, widest > 0xFF ? STRING_UTF16 : STRING_LATIN1);
        memcpy(sb_utf16(sb) + sb->count, units, (size_t)n * sizeof(uint16_t));
    }
    sb_added(sb, n);
}

void sb_put_unit(sb_t *sb, int unit) {
    uint16_t u = (uint16_t)unit;
    if (u <= 0xFF) {
        uint8_t b = (uint8_t)u;
        sb_put_latin1(sb, &b, 1, u < 0x80);
    } else {
        sb_put_utf16(sb, &u, 1);
    }
}

// Adds units `from` to `from + n` of a String.
void sb_put_string_range(sb_t *sb, const string_t *s, int from, int n) {
    if (string_is_latin1(s)) {
        sb_put_latin1(sb, string_latin1(s) + from, n, string_is_ascii(s));
    } else {
        sb_put_utf16(sb, string_utf16(s) + from, n);
    }
}

// Adds `n` bytes of generalized UTF-8, for text that the runtime makes.
void sb_put(sb_t *sb, const char *bytes, int n) {
    if (sb_is_ascii(bytes, n)) {
        sb_put_ascii(sb, bytes, n);
        return;
    }
    uint16_t small[64];
    uint16_t *units = n <= 64 ? small : malloc(sizeof(uint16_t) * (size_t)n);
    if (!units) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    uint32_t widest = 0;
    int count = sb_utf8_measure(bytes, n, &widest);
    sb_utf8_decode_units(bytes, n, units);
    sb_put_utf16(sb, units, count);
    if (units != small) {
        free(units);
    }
}

// Puts `n` units in place of units `begin` to `end` (in range).
void sb_splice_units(sb_t *sb, int begin, int end, const uint16_t *units, int n) {
    uint16_t widest = sb_units_widest(units, n);
    int grow = n - (end - begin);
    sb_reserve_coder(sb, grow > 0 ? grow : 0, widest > 0xFF ? STRING_UTF16 : STRING_LATIN1);
    size_t shift = (size_t)sb->coder;
    memmove(sb->buf + ((size_t)(begin + n) << shift), sb->buf + ((size_t)end << shift),
        (size_t)(sb->count - end) << shift);
    if (sb->coder == STRING_LATIN1) {
        uint8_t *to = sb_latin1(sb) + begin;
        for (int i = 0; i < n; i++) {
            to[i] = (uint8_t)units[i];
        }
        sb->ascii &= widest < 0x80;
    } else if (n > 0) {
        memcpy(sb_utf16(sb) + begin, units, (size_t)n * sizeof(uint16_t));
    }
    sb->count += grow;
    sb_note_units(sb);
}

// Puts the text of `s` in place of units `begin` to `end` (in range).
void sb_splice_string(sb_t *sb, int begin, int end, const string_t *s) {
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    sb_splice_units(sb, begin, end, units, n);
    free(units);
}

void *spacebound_sb_new(void) {
    sb_t *sb = spacebound_alloc(sizeof(sb_t));
    // Builders carry metadata so Object-typed dynamic dispatch can
    // recognize them; they still have no vtable (see below).
    sb->cls = &spacebound_StringBuilder_class;
    sb->count = 0;
    sb->room = 0; // the first text brings the buffer
    sb->buf = NULL;
    sb->coder = STRING_LATIN1;
    sb->ascii = 1;
    sb->ccap = 16;
    sb_publish();
    return sb;
}

void *spacebound_string_buffer_new(void) {
    sb_t *sb = spacebound_sb_new();
    sb->cls = &spacebound_StringBuffer_class;
    return sb;
}

void spacebound_sb_init_capacity(void *sb, int capacity) {
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (capacity < 0) {
        char buf[32];
        snprintf(buf, sizeof(buf), "%d", capacity);
        spacebound_throw_builtin("java/lang/NegativeArraySizeException", buf);
        return;
    }
    sb_t *s = sb;
    s->ccap = capacity;
    if (capacity == 0) {
        return;
    }
    // A program can ask for far more than it writes.
    sb_reserve(s, capacity < 1 << 20 ? capacity : 1 << 20);
}

void spacebound_sb_init_string(void *sb, void *text) {
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (!text) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.length()\" because \"str\" is null");
        return;
    }
    string_t *s = text;
    int units = string_length(s);
    int cap = units < 2147483647 - 16 ? units + 16 : 2147483647;
    sb_t *b = sb;
    b->ccap = cap;
    if (cap > b->room || !string_is_latin1(s)) {
        sb_grow_to(b, cap > b->room ? cap : b->room, string_is_latin1(s) ? b->coder : STRING_UTF16);
    }
    spacebound_sb_append_string(sb, text);
}

void spacebound_sb_append_string(void *v, void *s) {
    sb_t *sb = v;
    string_t *x = s;
    if (!x) {
        sb_put_ascii(sb, "null", 4);
    } else {
        sb_put_string_range(sb, x, 0, string_length(x));
    }
}

void spacebound_sb_append_int(void *v, int x) {
    char buf[20];
    int n = sb_put_decimal(buf, x);
    sb_put_ascii(v, buf, n);
}

void spacebound_sb_append_long(void *v, long long x) {
    char buf[20];
    int n = sb_put_decimal(buf, x);
    sb_put_ascii(v, buf, n);
}

void spacebound_sb_append_bool(void *v, int x) {
    sb_put_ascii(v, x ? "true" : "false", x ? 4 : 5);
}

void spacebound_sb_append_char(void *v, int x) {
    sb_t *sb = v;
    int unit = x & 0xffff;
    if (sb->coder == STRING_LATIN1 && unit <= 0xFF && sb->count < sb->room) {
        sb_latin1(sb)[sb->count] = (uint8_t)unit;
        sb->ascii &= unit < 0x80;
        sb_added(sb, 1);
        return;
    }
    sb_put_unit(sb, unit);
}

void spacebound_sb_append_object(void *v, void *o) {
    if (!o) {
        sb_put_ascii(v, "null", 4);
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)o;
    if (meta == &spacebound_String_class) {
        spacebound_sb_append_string(v, o);
        return;
    }
    // Only Object.toString's default shape is reachable here; overrides
    // are dispatched by generated code before falling back to this path.
    void *s = spacebound_object_tostring(o);
    spacebound_sb_append_string(v, s);
}

void *spacebound_sb_tostring(void *v) {
    sb_t *sb = v;
    return sb_slice(sb, 0, sb ? sb->count : 0);
}

int spacebound_sb_length(void *v) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((sb_t *)v)->count;
}

int spacebound_sb_charat(void *v, int index) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    sb_t *sb = v;
    if ((unsigned)index >= (unsigned)sb->count) {
        sb_throw_string_index(index, sb->count);
        return 0;
    }
    return sb_unit_at(sb, index);
}

void spacebound_sb_set_length(void *v, int new_length) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    sb_t *sb = v;
    if (new_length < 0) {
        char buf[80];
        snprintf(buf, sizeof(buf), "String index out of range: %d", new_length);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
        return;
    }
    if (new_length <= sb->count) {
        sb->count = new_length;
        return;
    }
    // Follow the JDK's capacity arithmetic where it overflows. A UTF-16
    // builder computes the target byte index as newLength << 1; near
    // Integer.MAX_VALUE that is negative, and the JDK's fill throws
    // IllegalArgumentException instead of allocating. A Latin-1 builder
    // reports an OutOfMemoryError at the array limit. Growth is done in one
    // step, so a large but valid length does not copy the buffer per char.
    if (sb->coder == STRING_UTF16) {
        int shifted = (int)((unsigned int)new_length << 1);
        if (shifted < 0) {
            int value_bytes = (sb->ccap > 0 ? sb->ccap : 0) << 1;
            int min_growth = shifted - value_bytes;
            if (min_growth > 0) {
                spacebound_throw_builtin("java/lang/OutOfMemoryError",
                    "Required length exceeds implementation limit");
                return;
            }
            char buf[80];
            snprintf(buf, sizeof(buf), "fromIndex(%d) > toIndex(%d)", sb->count << 1, shifted);
            spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
            return;
        }
    } else if (new_length > 2147483639) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError",
            "Required length exceeds implementation limit");
        return;
    }
    int extra = new_length - sb->count;
    sb_reserve(sb, extra);
    memset(sb->buf + ((size_t)sb->count << sb->coder), 0, (size_t)extra << sb->coder);
    sb->count = new_length;
    sb_note_units(sb);
}

void spacebound_sb_set_charat(void *v, int index, int ch) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    sb_t *sb = v;
    if ((unsigned)index >= (unsigned)sb->count) {
        sb_throw_string_index(index, sb->count);
        return;
    }
    uint16_t unit = (uint16_t)ch;
    if (sb->coder == STRING_UTF16) {
        sb_utf16(sb)[index] = unit;
    } else if (unit <= 0xFF) {
        sb_latin1(sb)[index] = (uint8_t)unit;
        sb->ascii &= unit < 0x80;
    } else {
        sb_splice_units(sb, index, index + 1, &unit, 1);
    }
}

void spacebound_sb_repeat(void *v, int code_point, int count) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (count < 0) {
        char buf[64];
        snprintf(buf, sizeof(buf), "count is negative: %d", count);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    if (count == 0) {
        return;
    }
    if (code_point < 0 || code_point > 0x10FFFF) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Not a valid Unicode code point: 0x%X", (unsigned)code_point);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    sb_t *sb = v;
    uint16_t units[2];
    int width = 1;
    if (code_point >= 0x10000) {
        units[0] = (uint16_t)(0xD800 + ((code_point - 0x10000) >> 10));
        units[1] = (uint16_t)(0xDC00 + ((code_point - 0x10000) & 0x3FF));
        width = 2;
    } else {
        units[0] = (uint16_t)code_point;
    }
    if ((int64_t)sb->count + (int64_t)count * width > 2147483647) {
        spacebound_throw_builtin(
            "java/lang/OutOfMemoryError", "Required length exceeds implementation limit");
        return;
    }
    sb_reserve_coder(sb, count * width, code_point > 0xFF ? STRING_UTF16 : STRING_LATIN1);
    for (int i = 0; i < count; i++) {
        sb_put_utf16(sb, units, width);
    }
}

// Adds units `start` to `end` (in range) of builder `src`, which can be `dst`.
static void sb_append_builder_range(sb_t *dst, sb_t *src, int start, int end) {
    int n = end - start;
    if (n <= 0) {
        return;
    }
    if (src == dst) {
        // Growing can replace the buffer that the units come from.
        sb_reserve_coder(dst, n, dst->coder);
    }
    if (src->coder == STRING_LATIN1) {
        sb_put_latin1(dst, sb_latin1(src) + start, n, src->ascii);
    } else {
        sb_put_utf16(dst, sb_utf16(src) + start, n);
    }
}

void spacebound_sb_append_subsequence(void *sb, void *cs, int start, int end) {
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_class_t *dst_meta = *(spacebound_class_t **)sb;
    if (!spacebound_is_builder_class(dst_meta)) {
        sb_reject_charsequence(sb);
        return;
    }
    cs = cs ? sb_cs_text(cs) : LITERAL("null");
    if (!cs) {
        return;
    }
    int n = spacebound_cs_length(cs);
    if (start < 0 || start > end || end > n) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", start, end, n);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        sb_put_string_range(sb, cs, start, end - start);
    } else {
        sb_append_builder_range(sb, cs, start, end);
    }
}

static void sb_append_builder(sb_t *dst, sb_t *src) {
    if (src) {
        sb_append_builder_range(dst, src, 0, src->count);
    }
}

void spacebound_sb_append_charsequence(void *v, void *cs) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_class_t *dst_meta = *(spacebound_class_t **)v;
    if (!spacebound_is_builder_class(dst_meta)) {
        sb_reject_charsequence(v);
        return;
    }
    if (!cs) {
        sb_put_ascii(v, "null", 4);
        return;
    }
    cs = sb_cs_text(cs);
    if (!cs) {
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)cs;
    if (meta == &spacebound_String_class) {
        spacebound_sb_append_string(v, cs);
        return;
    }
    sb_append_builder(v, cs);
}

void spacebound_sb_append_appendable_char(void *v, int ch) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)v;
    if (!spacebound_is_builder_class(meta)) {
        sb_reject_charsequence(v);
        return;
    }
    spacebound_sb_append_char(v, ch);
}

void spacebound_sb_append_chars(void *sb, void *chars) {
    if (!sb || !chars) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            sb ? "Cannot read the array length because \"str\" is null" : NULL);
        return;
    }
    array_header_t *header = chars;
    spacebound_sb_append_chars_range(sb, chars, 0, header->length);
}

void spacebound_sb_append_chars_range(void *sb, void *chars, int offset, int len) {
    if (!sb || !chars) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            sb ? "Cannot read the array length because \"str\" is null" : NULL);
        return;
    }
    array_header_t *header = chars;
    int length = header->length;
    // iadd wraps. checkFromToIndex sees that wrapped end.
    int end = offset + len;
    if (offset < 0 || offset > end || end > length) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", offset, end, length);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return;
    }
    uint16_t *elems = (uint16_t *)ARRAY_DATA(chars);
    for (int i = offset; i < end; i++) {
        spacebound_sb_append_char(sb, elems[i]);
    }
}

void spacebound_sb_insert_string(void *v, int offset, void *text) {
    sb_t *sb = v;
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (offset < 0 || offset > sb->count) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", offset, sb->count, sb->count);
        spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
        return;
    }
    sb_splice_string(sb, offset, offset, text ? text : LITERAL("null"));
}

void spacebound_sb_delete_char(void *v, int index) {
    sb_t *sb = v;
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (index < 0 || index >= sb->count) {
        sb_throw_string_index(index, sb->count);
        return;
    }
    sb_splice_units(sb, index, index + 1, NULL, 0);
}

void spacebound_sb_reverse(void *v) {
    sb_t *sb = v;
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    int n = sb->count;
    if (sb->coder == STRING_LATIN1) {
        uint8_t *p = sb_latin1(sb);
        for (int i = 0, j = n - 1; i < j; i++, j--) {
            uint8_t t = p[i];
            p[i] = p[j];
            p[j] = t;
        }
        return;
    }
    uint16_t *cur = sb_utf16(sb);
    for (int i = 0, j = n - 1; i < j; i++, j--) {
        uint16_t t = cur[i];
        cur[i] = cur[j];
        cur[j] = t;
    }
    // A reversed pair is low then high; swap those back into high-low order.
    // JDK reverse keeps pairs as pairs.
    for (int i = 0; i < n - 1; i++) {
        if (cur[i] >= 0xDC00 && cur[i] <= 0xDFFF && cur[i + 1] >= 0xD800 && cur[i + 1] <= 0xDBFF) {
            uint16_t tmp = cur[i];
            cur[i] = cur[i + 1];
            cur[i + 1] = tmp;
            i++;
        }
    }
}

// Throws if the range is not one of the characters of the builder.
static int is_outside_builder(sb_t *sb, int begin, int end) {
    if (begin >= 0 && begin <= end && end <= sb->count) {
        return 0;
    }
    char buf[96];
    snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, sb->count);
    spacebound_throw_builtin("java/lang/StringIndexOutOfBoundsException", buf);
    return 1;
}

void *spacebound_sb_substring(void *v, int begin, int end) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    sb_t *sb = v;
    return is_outside_builder(sb, begin, end) ? NULL : spacebound_cs_subsequence(sb, begin, end);
}

int spacebound_sb_indexof(void *v, void *part) {
    if (!v || !part) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            v ? "Cannot invoke \"String.length()\" because \"tgtStr\" is null" : NULL);
        return -1;
    }
    void *text = spacebound_sb_tostring(v);
    return spacebound_string_indexof_str(text, part, 0);
}

void spacebound_sb_delete(void *v, int begin, int end) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    sb_t *sb = v;
    if (end > sb->count) {
        end = sb->count;
    }
    if (is_outside_builder(sb, begin, end) || begin == end) {
        return;
    }
    sb_splice_units(sb, begin, end, NULL, 0);
}

void spacebound_sb_replace(void *v, int begin, int end, void *text) {
    spacebound_sb_delete(v, begin, end);
    if (spacebound_pending) {
        return;
    }
    spacebound_sb_insert_string(v, begin, text);
}

void spacebound_sb_insert_int(void *v, int offset, int value) {
    void *text = spacebound_string_valueof_int(value);
    spacebound_sb_insert_string(v, offset, text);
}

int spacebound_sb_capacity(void *v) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    sb_t *sb = v;
    return sb->ccap;
}

int spacebound_sb_last_indexof(void *sb, void *part) {
    if (!sb || !part) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            sb ? "Cannot read field \"value\" because \"tgtStr\" is null" : NULL);
        return -1;
    }
    return spacebound_string_last_indexof_str(spacebound_sb_tostring(sb), part);
}

int spacebound_sb_indexof_from(void *sb, void *part, int from) {
    if (!sb || !part) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            sb ? "Cannot invoke \"String.length()\" because \"tgtStr\" is null" : NULL);
        return -1;
    }
    return spacebound_string_indexof_str(spacebound_sb_tostring(sb), part, from);
}

int spacebound_sb_compare(void *sb, void *other) {
    if (!other) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read field \"value\" because \"another\" is null");
        return 0;
    }
    if (!spacebound_is_builder_class(*(spacebound_class_t **)other)) {
        spacebound_check_cast(other, "java/lang/StringBuilder");
        if (spacebound_pending) {
            return 0;
        }
    }
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_compare(spacebound_sb_tostring(sb), spacebound_sb_tostring(other));
}

void spacebound_sb_insert_char(void *sb, int offset, int ch) {
    void *text = spacebound_string_valueof_char(ch);
    spacebound_sb_insert_string(sb, offset, text);
}

void spacebound_sb_append_code_point(void *sb, int cp) {
    if (cp < 0 || cp > 0x10FFFF) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Not a valid Unicode code point: 0x%X", cp);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    if (cp < 0x10000) {
        spacebound_sb_append_char(sb, cp);
        return;
    }
    spacebound_sb_append_char(sb, 0xD800 + ((cp - 0x10000) >> 10));
    spacebound_sb_append_char(sb, 0xDC00 + ((cp - 0x10000) & 0x3FF));
}

void spacebound_sb_ensure_capacity(void *v, int minimum) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (minimum <= 0) {
        return;
    }
    sb_t *sb = v;
    if (minimum <= sb->ccap) {
        return;
    }
    int next = sb->ccap * 2 + 2;
    if (next < minimum) {
        next = minimum;
    }
    if (next < sb->ccap) {
        next = minimum;
    }
    sb->ccap = next;
    int room = next < 1 << 20 ? next : 1 << 20;
    if (room > sb->room) {
        sb_grow(sb, room);
    }
}

void spacebound_sb_trim(void *v) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    sb_t *sb = v;
    sb->ccap = sb->count;
}

void spacebound_sb_get_chars(void *v, int begin, int end, void *dst, int dst_begin) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    void *text = spacebound_sb_tostring(v);
    if (spacebound_pending) {
        return;
    }
    sb_string_get_chars_impl(text, begin, end, dst, dst_begin, 0);
}

void spacebound_sb_init_cs(void *sb, void *cs) {
    if (!sb) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (!cs) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    void *text = spacebound_cs_tostring(cs);
    if (spacebound_pending) {
        return;
    }
    spacebound_sb_init_string(sb, text);
}

void spacebound_sb_repeat_cs(void *v, void *cs, int count) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    if (count < 0) {
        char buf[48];
        snprintf(buf, sizeof(buf), "count is negative: %d", count);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    if (count == 0) {
        return;
    }
    void *text = cs ? spacebound_cs_tostring(cs) : spacebound_string_null();
    if (spacebound_pending) {
        return;
    }
    if (count == 1) {
        spacebound_sb_append_string(v, text);
        return;
    }
    string_t *s = text;
    if (sb_string_unit_len(s) == 0) {
        return;
    }
    for (int i = 0; i < count; i++) {
        spacebound_sb_append_string(v, text);
        if (spacebound_pending) {
            return;
        }
    }
}

int spacebound_sb_code_point_at(void *v, int index) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_code_point_at(spacebound_sb_tostring(v), index);
}

int spacebound_sb_code_point_before(void *v, int index) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_code_point_before(spacebound_sb_tostring(v), index);
}

int spacebound_sb_code_point_count(void *v, int begin, int end) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_code_point_count(spacebound_sb_tostring(v), begin, end);
}

int spacebound_sb_offset_by_cp(void *v, int index, int offset) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return spacebound_string_offset_by_cp(spacebound_sb_tostring(v), index, offset);
}

int spacebound_sb_last_indexof_from(void *v, void *part, int from) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    return spacebound_string_last_indexof_from(spacebound_sb_tostring(v), part, from);
}

void spacebound_sb_insert_text(void *v, int offset, void *text) {
    spacebound_sb_insert_string(v, offset, text ? text : spacebound_string_null());
}

void spacebound_sb_insert_chars(void *v, int offset, void *chars, int start, int len, int ranged) {
    if (v && is_outside_builder(v, offset, ((sb_t *)v)->count)) {
        return;
    }
    if (!chars) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"str\" is null");
        return;
    }
    if (ranged) {
        int length = ((array_header_t *)chars)->length;
        int end = (int)((unsigned)start + (unsigned)len);
        if (start < 0 || start > end || end > length) {
            sb_throw_range("java/lang/StringIndexOutOfBoundsException", start, end, length);
            return;
        }
    }
    void *text = ranged ? spacebound_string_valueof_chars_range(chars, start, len)
                        : spacebound_string_valueof_chars(chars);
    if (spacebound_pending) {
        return;
    }
    spacebound_sb_insert_string(v, offset, text);
}

void spacebound_sb_insert_cs_range(void *v, int offset, void *cs, int start, int end) {
    if (!cs) {
        cs = spacebound_string_null();
    }
    if (v && is_outside_builder(v, offset, ((sb_t *)v)->count)) {
        return;
    }
    int length = spacebound_cs_length(cs);
    if (spacebound_pending) {
        return;
    }
    if (start < 0 || start > end || end > length) {
        sb_throw_range("java/lang/IndexOutOfBoundsException", start, end, length);
        return;
    }
    void *text = spacebound_cs_subsequence(cs, start, end);
    if (spacebound_pending) {
        return;
    }
    spacebound_sb_insert_string(v, offset, text);
}
