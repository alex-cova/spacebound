// java.net.URI and the paths of file URLs.

#include "internal/common.h"
#include <ctype.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/core.h"

static void sb_put_escaped(void *sb, const char *bytes, int n) {
    for (int i = 0; i < n; i++) {
        char text[4];
        snprintf(text, sizeof(text), "%%%02X", (unsigned char)bytes[i]);
        sb_put(sb, text, 3);
    }
}

// URI.quote: percent-encode the ASCII outside the mask and, where the mask
// admits escapes, the spaces and controls beyond ASCII.
void *spacebound_uri_quote(void *text, long long low, long long high) {
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = text;
    void *sb = spacebound_sb_new();
    for (int i = 0; i < sb_string_utf8_length(s);) {
        int k = sb_seq_len_at(sb_string_utf8(s) + i, sb_string_utf8_length(s) - i);
        uint32_t cp = sb_decode_seq(sb_string_utf8(s) + i, k);
        int plain;
        if (cp < 0x80) {
            unsigned long long mask = (unsigned long long)(cp < 64 ? low : high);
            plain = cp != 0 && (mask >> (cp & 63) & 1);
        } else {
            // The JVM tests UTF-16 units, and no surrogate is a space.
            plain = !(low & 1) || cp > 0xFFFF
                || !(spacebound_character_is_space_char((int)cp) || spacebound_character_is_iso_control((int)cp));
        }
        if (plain) {
            sb_put(sb, sb_string_utf8(s) + i, k);
        } else {
            sb_put_escaped(sb, sb_string_utf8(s) + i, k);
        }
        i += k;
    }
    return spacebound_sb_tostring(sb);
}

// Length of the UTF-8 sequence at p, or minus the number of bytes the JDK's
// decoder replaces with one U+FFFD.
static int utf8_decode_step(const unsigned char *p, int left) {
    unsigned b1 = p[0];
    if (b1 < 0x80) {
        return 1;
    }
    if (b1 >= 0xC2 && b1 <= 0xDF) {
        return left < 2 || (p[1] & 0xC0) != 0x80 ? -1 : 2;
    }
    if ((b1 & 0xF0) == 0xE0) {
        if (left > 1 && ((b1 == 0xE0 && (p[1] & 0xE0) == 0x80) || (p[1] & 0xC0) != 0x80)) {
            return -1;
        }
        if (left < 3) {
            return -left;
        }
        if ((p[2] & 0xC0) != 0x80) {
            return -2;
        }
        // An encoded surrogate.
        return b1 == 0xED && p[1] >= 0xA0 ? -3 : 3;
    }
    if ((b1 & 0xF8) == 0xF0) {
        if (left > 1
            && (b1 > 0xF4 || (b1 == 0xF0 && p[1] < 0x90) || (b1 == 0xF4 && p[1] > 0x8F)
                || (p[1] & 0xC0) != 0x80)) {
            return -1;
        }
        if (left > 2 && (p[2] & 0xC0) != 0x80) {
            return -2;
        }
        if (left < 4) {
            return -left;
        }
        return (p[3] & 0xC0) != 0x80 ? -3 : 4;
    }
    return -1;
}

static void sb_put_decoded(void *sb, const unsigned char *p, int n) {
    for (int i = 0; i < n;) {
        int k = utf8_decode_step(p + i, n - i);
        if (k > 0) {
            sb_put(sb, (const char *)p + i, k);
        } else {
            sb_put(sb, "\xEF\xBF\xBD", 3);
            k = -k;
        }
        i += k;
    }
}

// URI.decode: each run of escapes is one UTF-8 text. The parser has checked
// that two hex digits follow every percent sign.
void *spacebound_uri_decode(void *text, int keep_in_brackets) {
    if (!text) {
        return NULL;
    }
    string_t *s = text;
    if (!memchr(sb_string_utf8(s), '%', (size_t)sb_string_utf8_length(s))) {
        return s;
    }
    void *sb = spacebound_sb_new();
    unsigned char *run = malloc((size_t)sb_string_utf8_length(s));
    if (!run) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int in_brackets = 0;
    for (int i = 0; i < sb_string_utf8_length(s);) {
        // Text that stays goes in whole runs, as a character has several bytes.
        int from = i;
        for (; i < sb_string_utf8_length(s); i++) {
            char c = sb_string_utf8(s)[i];
            in_brackets = c == '[' || (in_brackets && c != ']');
            if (c == '%' && !(in_brackets && keep_in_brackets)) {
                break;
            }
        }
        sb_put(sb, sb_string_utf8(s) + from, i - from);
        if (i >= sb_string_utf8_length(s)) {
            break;
        }
        int n = 0;
        for (; i + 2 < sb_string_utf8_length(s) && sb_string_utf8(s)[i] == '%'; i += 3) {
            run[n++] = (unsigned char)(spacebound_character_digit((unsigned char)sb_string_utf8(s)[i + 1], 16) << 4
                | spacebound_character_digit((unsigned char)sb_string_utf8(s)[i + 2], 16));
        }
        sb_put_decoded(sb, run, n);
        if (n == 0) {
            break;
        }
    }
    free(run);
    return spacebound_sb_tostring(sb);
}

// ParseUtil.decode, for the path of a file URL. Unlike URI.decode it meets
// text no parser has checked, and it rejects escapes that are not UTF-8.
void *spacebound_url_decode(void *text) {
    if (!text) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    string_t *s = text;
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    void *sb = spacebound_sb_new();
    unsigned char *run = malloc((size_t)n + 1);
    if (!run) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    for (int i = 0; i < n && !spacebound_pending;) {
        if (units[i] != '%') {
            spacebound_sb_append_char(sb, units[i++]);
            continue;
        }
        int count = 0;
        for (; i < n && units[i] == '%'; i += 3) {
            if (i + 3 > n) {
                char buf[96];
                snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", i + 1, i + 3, n);
                spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
                break;
            }
            // parseInt reads the two characters, so a sign counts as one.
            int first = units[i + 1];
            int high = first == '+' || first == '-' ? 0 : spacebound_character_digit(first, 16);
            int low = spacebound_character_digit(units[i + 2], 16);
            if (high < 0 || low < 0) {
                spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
                break;
            }
            int value = high << 4 | low;
            run[count++] = (unsigned char)(first == '-' ? -value : value);
        }
        for (int k = 0; k < count && !spacebound_pending;) {
            int step = utf8_decode_step(run + k, count - k);
            if (step < 0) {
                spacebound_throw_builtin(
                    "java/lang/IllegalArgumentException", "Error decoding percent encoded characters");
                break;
            }
            sb_put(sb, (const char *)run + k, step);
            k += step;
        }
    }
    free(run);
    free(units);
    return spacebound_pending ? NULL : spacebound_sb_tostring(sb);
}
