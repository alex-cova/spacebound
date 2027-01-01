// The charsets that the runtime converts itself.

#include "internal/common.h"
#include <ctype.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/core.h"

void *spacebound_string_get_bytes(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = sv;
    if (!string_is_ascii(s)) {
        // UTF-8 as the JDK writes it: a lone surrogate becomes '?'.
        return spacebound_string_get_bytes_charset(sv, sb_string_of("UTF-8"));
    }
    void *array = spacebound_new_primitive_array('B', string_length(s));
    if (!array || spacebound_pending) {
        return NULL;
    }
    memcpy(ARRAY_DATA(array), string_latin1(s), (size_t)string_length(s));
    return array;
}

static int charset_eq(const uint16_t *u, int n, const char *name) {
    int i = 0;
    for (; i < n && name[i]; i++) {
        int c = u[i];
        if (c >= 'A' && c <= 'Z') {
            c = c - 'A' + 'a';
        }
        if (c != name[i]) {
            return 0;
        }
    }
    return i == n && name[i] == 0;
}

static void *(*encode_with)(void *, void *);
static void *(*decode_with)(void *, int, int, void *);
static void *(*find_with)(void *);

void spacebound_register_charsets(void *(*encode)(void *, void *), void *(*decode)(void *, int, int, void *),
                                  void *(*find)(void *)) {
    encode_with = encode;
    decode_with = decode;
    find_with = find;
}

// A charset that is not in java.base, or null.
void *spacebound_other_charset(void *name) {
    return find_with ? find_with(name) : NULL;
}

// 1 UTF-8, 2 ISO-8859-1, 3 US-ASCII, 4 UTF-16, 5 UTF-16BE, 6 UTF-16LE, 0 other.
static int charset_kind(string_t *cs) {
    int cn = 0;
    uint16_t *cu = sb_string_copy_units(cs, &cn);
    int kind = 0;
    if (charset_eq(cu, cn, "utf-8") || charset_eq(cu, cn, "utf8")) {
        kind = 1;
    } else if (charset_eq(cu, cn, "iso-8859-1") || charset_eq(cu, cn, "iso8859-1")
        || charset_eq(cu, cn, "iso8859_1") || charset_eq(cu, cn, "latin1")) {
        kind = 2;
    } else if (charset_eq(cu, cn, "us-ascii") || charset_eq(cu, cn, "ascii")) {
        kind = 3;
    } else if (charset_eq(cu, cn, "utf-16") || charset_eq(cu, cn, "utf_16")
        || charset_eq(cu, cn, "unicode")) {
        kind = 4;
    } else if (charset_eq(cu, cn, "utf-16be") || charset_eq(cu, cn, "utf_16be")
        || charset_eq(cu, cn, "unicodebigunmarked")) {
        kind = 5;
    } else if (charset_eq(cu, cn, "utf-16le") || charset_eq(cu, cn, "utf_16le")
        || charset_eq(cu, cn, "unicodelittleunmarked")) {
        kind = 6;
    }
    free(cu);
    return kind;
}

void *spacebound_string_get_bytes_charset(void *sv, void *charset) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (!charset) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *cs = charset;
    int kind = charset_kind(cs);
    if (!kind) {
        if (encode_with) {
            return encode_with(sv, charset);
        }
        spacebound_throw_builtin("java/io/UnsupportedEncodingException", sb_string_utf8(cs));
        return NULL;
    }
    string_t *s = sv;
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    unsigned char *buf = NULL;
    int len = 0;
    int cap = 0;
    if (kind == 4 && n) {
        sb_bytes_add(&buf, &len, &cap, 0xfe);
        sb_bytes_add(&buf, &len, &cap, 0xff);
    }
    for (int i = 0; i < n; i++) {
        uint32_t cp = units[i];
        int pair = 0;
        if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < n && units[i + 1] >= 0xdc00 && units[i + 1] <= 0xdfff) {
            cp = 0x10000 + ((cp - 0xd800) << 10) + (units[i + 1] - 0xdc00);
            pair = 1;
        }
        if (kind == 1) {
            if (!pair && cp >= 0xd800 && cp <= 0xdfff) {
                sb_bytes_add(&buf, &len, &cap, '?');
            } else {
                char tmp[4];
                int k = sb_encode_code_point(cp, tmp);
                for (int b = 0; b < k; b++) {
                    sb_bytes_add(&buf, &len, &cap, (unsigned char)tmp[b]);
                }
            }
        } else if (kind == 2) {
            sb_bytes_add(&buf, &len, &cap, (!pair && cp <= 0xff) ? (int)cp : '?');
            if (pair) {
                // supplementary characters are unmappable in Latin-1
            }
        } else if (kind == 3) {
            sb_bytes_add(&buf, &len, &cap, (!pair && cp <= 0x7f) ? (int)cp : '?');
        } else {
            if (!pair && cp >= 0xd800 && cp <= 0xdfff) {
                cp = 0xfffd;
            }
            uint16_t hi = pair ? (uint16_t)(0xd800 + ((cp - 0x10000) >> 10)) : (uint16_t)cp;
            uint16_t lo = pair ? (uint16_t)(0xdc00 + ((cp - 0x10000) & 0x3ff)) : 0;
            int units_out = pair ? 2 : 1;
            for (int u = 0; u < units_out; u++) {
                uint16_t unit = u == 0 ? hi : lo;
                if (kind == 6) {
                    sb_bytes_add(&buf, &len, &cap, unit & 0xff);
                    sb_bytes_add(&buf, &len, &cap, unit >> 8);
                } else {
                    sb_bytes_add(&buf, &len, &cap, unit >> 8);
                    sb_bytes_add(&buf, &len, &cap, unit & 0xff);
                }
            }
        }
        if (pair) {
            i++;
        }
    }
    free(units);
    void *array = spacebound_new_primitive_array('B', len);
    if (!array || spacebound_pending) {
        free(buf);
        return NULL;
    }
    int8_t *slots = (int8_t *)ARRAY_DATA(array);
    for (int i = 0; i < len; i++) {
        slots[i] = buf ? (signed char)buf[i] : 0;
    }
    free(buf);
    return array;
}

// The charsets the runtime converts itself, by the class of their object. NULL
// for one that `StringCharsets` converts.
static const char *charset_object_name(void *charset) {
    static const char *const names[][2] = {
        {"sun/nio/cs/UTF_8", "UTF-8"}, {"sun/nio/cs/ISO_8859_1", "ISO-8859-1"},
        {"sun/nio/cs/US_ASCII", "US-ASCII"}, {"sun/nio/cs/UTF_16", "UTF-16"},
        {"sun/nio/cs/UTF_16BE", "UTF-16BE"}, {"sun/nio/cs/UTF_16LE", "UTF-16LE"},
    };
    const char *cls = (*(spacebound_class_t **)charset)->name;
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (strcmp(cls, names[i][0]) == 0) {
            return names[i][1];
        }
    }
    if (encode_with) {
        return NULL;
    }
    fprintf(stderr, "spacebound: String conversion with charset %s is not supported\n", cls);
    abort();
}

void *spacebound_string_get_bytes_cs(void *sv, void *charset) {
    if (!sv) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.getBytes(java.nio.charset.Charset)\" because \"null\" is null");
        return NULL;
    }
    if (!charset) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *name = charset_object_name(charset);
    return name ? spacebound_string_get_bytes_charset(sv, sb_string_of(name)) : encode_with(sv, charset);
}

void *spacebound_string_decode(void *bytes) {
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"bytes\" is null");
        return NULL;
    }
    return sb_decode_bytes(bytes, 0, bytes ? ((array_header_t *)bytes)->length : 0, 1);
}

void *spacebound_string_decode_range(void *bytes, int from, int count) {
    return sb_decode_bytes(bytes, from, count, 1);
}

static void *decode_object(void *bytes, int from, int count, void *charset) {
    const char *name = charset_object_name(charset);
    if (name || !bytes) {
        return sb_decode_bytes(bytes, from, count, name ? charset_kind(sb_string_of(name)) : 1);
    }
    return decode_with(bytes, from, count, charset);
}

void *spacebound_string_decode_cs(void *bytes, void *charset) {
    if (!charset) {
        spacebound_throw_builtin("java/lang/NullPointerException", "charset");
        return NULL;
    }
    return decode_object(bytes, 0, bytes ? ((array_header_t *)bytes)->length : 0, charset);
}

void *spacebound_string_decode_range_cs(void *bytes, int from, int count, void *charset) {
    if (!charset) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    return decode_object(bytes, from, count, charset);
}

void *spacebound_string_decode_range_named(void *bytes, int from, int count, void *name) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", "charsetName");
        return NULL;
    }
    int kind = charset_kind(name);
    if (!kind) {
        if (decode_with && bytes) {
            return decode_with(bytes, from, count, name);
        }
        spacebound_throw_builtin("java/io/UnsupportedEncodingException", sb_string_utf8((string_t *)name));
        return NULL;
    }
    return sb_decode_bytes(bytes, from, count, kind);
}

void *spacebound_string_decode_named(void *bytes, void *name) {
    return spacebound_string_decode_range_named(
        bytes, 0, bytes ? ((array_header_t *)bytes)->length : 0, name);
}
