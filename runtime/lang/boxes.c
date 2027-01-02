// The boxed numbers: Integer, Long and the others.

#include "internal/common.h"
#include <ctype.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/core.h"
#include <locale.h>
#ifdef __APPLE__
#include <xlocale.h>
#endif

extern spacebound_class_t spacebound_Boolean_class;
extern spacebound_class_t spacebound_Byte_class;
extern spacebound_class_t spacebound_Double_class;
extern spacebound_class_t spacebound_Float_class;
extern spacebound_class_t spacebound_Long_class;
extern spacebound_class_t spacebound_Short_class;

// A method reference took a boxed argument where its target takes a primitive.
static int unboxable(void *obj, const char *box) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    // Only the name of Integer has an I there.
    if (*(spacebound_class_t **)obj == &spacebound_Integer_class && box[sizeof("java/lang/") - 1] == 'I') {
        return 1;
    }
    spacebound_check_cast(obj, box);
    return !spacebound_pending;
}

int spacebound_unbox_i32(void *obj, const char *box) {
    return unboxable(obj, box) ? sb_box_i32(obj) : 0;
}

long long spacebound_unbox_i64(void *obj, const char *box) {
    return unboxable(obj, box) ? sb_box_i64(obj) : 0;
}

void *spacebound_integer_valueof(int value) {
    if (value >= -128 && value <= 127) {
        static _Atomic(void *) cache[256];
        return sb_cached_box_slot(&cache[value + 128], &spacebound_Integer_class, (int32_t)value);
    }
    return sb_alloc_number_box(&spacebound_Integer_class, (int32_t)value);
}

int spacebound_integer_intvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return (int)((int32_t *)((uint8_t *)obj + 8))[0];
}

int spacebound_integer_equals(void *recv, void *other) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!other) {
        return 0;
    }
    spacebound_class_t *meta = *(spacebound_class_t **)other;
    if (meta != &spacebound_Integer_class) {
        return 0;
    }
    return spacebound_integer_intvalue(recv) == spacebound_integer_intvalue(other);
}

void *spacebound_long_valueof(long long value) {
    if (value >= -128 && value <= 127) {
        static _Atomic(void *) cache[256];
        return sb_cached_box_slot(&cache[(int)value + 128], &spacebound_Long_class, value);
    }
    return sb_alloc_number_box(&spacebound_Long_class, value);
}

long long spacebound_long_longvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int64_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_byte_valueof(int value) {
    value = (int)(int8_t)value;
    static _Atomic(void *) cache[256];
    return sb_cached_box_slot(&cache[value + 128], &spacebound_Byte_class, (int8_t)value);
}

int spacebound_byte_bytevalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return (int)(int8_t)(int32_t)((int32_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_short_valueof(int value) {
    value = (int)(int16_t)value;
    if (value >= -128 && value <= 127) {
        static _Atomic(void *) cache[256];
        return sb_cached_box_slot(&cache[value + 128], &spacebound_Short_class, (int16_t)value);
    }
    return sb_alloc_number_box(&spacebound_Short_class, (int16_t)value);
}

int spacebound_short_shortvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return (int)(int16_t)(int32_t)((int32_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_float_valueof(int ieee_bits) {
    return sb_alloc_number_box(&spacebound_Float_class, (int32_t)ieee_bits);
}

int spacebound_float_floatvalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int32_t *)((uint8_t *)obj + 8))[0];
}

void *spacebound_double_valueof(long long ieee_bits) {
    return sb_alloc_number_box(&spacebound_Double_class, ieee_bits);
}

long long spacebound_double_doublevalue(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int64_t *)((uint8_t *)obj + 8))[0];
}

static void *boolean_boxed(int value) {
    void *o = sb_alloc_immortal(16);
    if (!o) {
        return NULL;
    }
    *(spacebound_class_t **)o = &spacebound_Boolean_class;
    ((int32_t *)((uint8_t *)o + 8))[0] = value ? 1 : 0;
    return o;
}

static void *boolean_singleton(int value) {
    static _Atomic(void *) true_box;
    static _Atomic(void *) false_box;
    _Atomic(void *) *slot = value ? &true_box : &false_box;
    void *box = atomic_load_explicit(slot, memory_order_acquire);
    if (box) return box;
    void *fresh = boolean_boxed(value ? 1 : 0);
    void *expected = NULL;
    if (!atomic_compare_exchange_strong_explicit(
            slot, &expected, fresh, memory_order_release, memory_order_acquire)) {
        return expected;
    }
    return fresh;
}

int spacebound_boolean_boolean_value(void *obj) {
    if (!obj) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    return ((int32_t *)((uint8_t *)obj + 8))[0] != 0 ? 1 : 0;
}

void *spacebound_boolean_valueof(int v) {
    return boolean_singleton(v != 0);
}

void *spacebound_boolean_constant(const char *field_name) {
    if (!field_name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (strcmp(field_name, "TRUE") == 0) {
        return boolean_singleton(1);
    }
    if (strcmp(field_name, "FALSE") == 0) {
        return boolean_singleton(0);
    }
    spacebound_throw_builtin("java/lang/NoSuchFieldError", NULL);
    return NULL;
}

static void throw_parse_range(string_t *text, int at) {
    size_t size = (size_t)sb_string_utf8_length(text) + 48;
    char *message = malloc(size);
    if (!message) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(message, size, "Error at index %d in: \"%s\"", at, sb_string_utf8(text));
    spacebound_throw_builtin("java/lang/NumberFormatException", message);
    free(message);
}

// Long.parseLong(CharSequence, int, int, int)
long long spacebound_long_parse_range(void *chars, int from, int to, int radix) {
    if (!chars) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    void *text = spacebound_cs_tostring(chars);
    if (spacebound_pending) {
        return 0;
    }
    int whole = spacebound_string_length(text);
    if (from < 0 || from > to || to > whole) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", from, to, whole);
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    if (radix < 2 || radix > 36) {
        return spacebound_integer_parse_radix(text, radix);
    }
    if (from == to) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "");
        return 0;
    }
    text = spacebound_string_substring(text, from, to);
    int length = to - from;
    int first = spacebound_string_charat(text, 0);
    int at = first == '-' || first == '+' ? 1 : 0;
    long long limit = first == '-' ? INT64_MIN : -INT64_MAX;
    long long value = 0;
    if (at == length) {
        throw_parse_range(text, at);
        return 0;
    }
    for (; at < length; at++) {
        int digit = spacebound_character_digit(spacebound_string_charat(text, at), radix);
        if (digit < 0 || value < limit / radix || value * radix < limit + digit) {
            throw_parse_range(text, at);
            return 0;
        }
        value = value * radix - digit;
    }
    return first == '-' ? value : -value;
}

int spacebound_byte_compare(int a, int b) {
    return a - b;
}

static void throw_for_input(string_t *s, int radix) {
    int n = s ? sb_string_utf8_length(s) : 0;
    const char *data = s ? sb_string_utf8(s) : "";
    size_t cap = (size_t)n + 64;
    char *buf = malloc(cap);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    if (radix == 10) {
        snprintf(buf, cap, "For input string: \"%.*s\"", n, data);
    } else {
        snprintf(buf, cap, "For input string: \"%.*s\" under radix %d", n, data, radix);
    }
    spacebound_throw_builtin("java/lang/NumberFormatException", buf);
    free(buf);
}

static int parse_signed(void *v, int bits, long long *out) {
    if (!v) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = v;
    if (s->cls != &spacebound_String_class || string_is_empty(s)) {
        throw_for_input(s, 10);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int i = 0;
    int neg = 0;
    if (n > 0 && (units[0] == '+' || units[0] == '-')) {
        neg = units[0] == '-';
        i = 1;
    }
    if (i >= n) {
        free(units);
        throw_for_input(s, 10);
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = bits == 32 ? (neg ? 2147483648ull : 2147483647ull)
                                          : (neg ? 9223372036854775808ull : 9223372036854775807ull);
    for (; i < n; i++) {
        int digit = spacebound_character_digit(units[i], 10);
        if (digit < 0) {
            free(units);
            throw_for_input(s, 10);
            return 0;
        }
        if (acc > (limit - (unsigned)digit) / 10ull) {
            free(units);
            throw_for_input(s, 10);
            return 0;
        }
        acc = acc * 10ull + (unsigned)digit;
    }
    free(units);
    long long value = neg ? -(long long)acc : (long long)acc;
    if (neg && acc == 9223372036854775808ull) {
        value = (-9223372036854775807LL - 1);
    }
    *out = value;
    return 1;
}

int spacebound_integer_parse(void *s) {
    long long v = 0;
    if (!parse_signed(s, 32, &v)) {
        return 0;
    }
    return (int)v;
}

long long spacebound_long_parse(void *s) {
    long long v = 0;
    if (!parse_signed(s, 64, &v)) {
        return 0;
    }
    return v;
}

void *spacebound_integer_tostring(int v) {
    return spacebound_string_valueof_int(v);
}

void *spacebound_integer_tohex(int v) {
    char buf[16];
    snprintf(buf, sizeof(buf), "%x", (unsigned)v);
    return sb_new_text(buf, (int)strlen(buf));
}

int spacebound_boolean_parse(void *v) {
    if (!v) {
        return 0;
    }
    string_t *s = v;
    if (s->cls != &spacebound_String_class || sb_string_utf8_length(s) != 4) {
        return 0;
    }
    const char *t = "true";
    for (int i = 0; i < 4; i++) {
        char c = sb_string_utf8(s)[i];
        if (c >= 'A' && c <= 'Z') {
            c = (char)(c - 'A' + 'a');
        }
        if (c != t[i]) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_integer_valueof_str(void *s) {
    int v = spacebound_integer_parse(s);
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_integer_valueof(v);
}

void *spacebound_long_tostring(long long v) {
    return spacebound_string_valueof_long(v);
}

static int fp_digit(char c) {
    return c >= '0' && c <= '9';
}

static int fp_hex_digit(char c) {
    return fp_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

static void throw_fp_input(const char *text, int n) {
    const char *prefix = "For input string: \"";
    int prefix_len = (int)strlen(prefix);
    int total = prefix_len + n + 1;
    char *buf = malloc((size_t)total + 1);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    memcpy(buf, prefix, (size_t)prefix_len);
    if (n > 0) {
        memcpy(buf + prefix_len, text, (size_t)n);
    }
    buf[prefix_len + n] = '"';
    buf[total] = '\0';
    sb_spacebound_throw_builtin_len("java/lang/NumberFormatException", buf, total);
    free(buf);
}

// JDK hex floating syntax, including the optional f/d suffix.
static int fp_hex_ok(const char *p, int n) {
    int i = 0;
    if (i < n && (p[i] == '+' || p[i] == '-')) {
        i++;
    }
    if (i + 1 >= n || p[i] != '0' || (p[i + 1] != 'x' && p[i + 1] != 'X')) {
        return 0;
    }
    i += 2;
    int whole = 0;
    while (i < n && fp_hex_digit(p[i])) {
        whole++;
        i++;
    }
    if (i < n && p[i] == '.') {
        i++;
        int frac = 0;
        while (i < n && fp_hex_digit(p[i])) {
            frac++;
            i++;
        }
        if (whole == 0 && frac == 0) {
            return 0;
        }
    } else if (whole == 0) {
        return 0;
    }
    if (i >= n || (p[i] != 'p' && p[i] != 'P')) {
        return 0;
    }
    i++;
    if (i < n && (p[i] == '+' || p[i] == '-')) {
        i++;
    }
    int exp = 0;
    while (i < n && fp_digit(p[i])) {
        exp++;
        i++;
    }
    if (exp == 0) {
        return 0;
    }
    if (i < n && (p[i] == 'f' || p[i] == 'F' || p[i] == 'd' || p[i] == 'D')) {
        i++;
    }
    return i == n;
}

// Validate the trimmed Java decimal syntax. Returns 1 on success, 0 on a
// generic format error, and 2 when a second decimal point is present.
static int fp_decimal_ok(const char *p, int n) {
    int i = 0;
    if (i < n && (p[i] == '+' || p[i] == '-')) {
        i++;
    }
    int digits = 0;
    int dot = 0;
    while (i < n) {
        char c = p[i];
        if (fp_digit(c)) {
            digits = 1;
            i++;
        } else if (c == '.') {
            if (dot) {
                return 2;
            }
            dot = 1;
            i++;
        } else {
            break;
        }
    }
    if (!digits) {
        return 0;
    }
    if (i < n && (p[i] == 'e' || p[i] == 'E')) {
        i++;
        if (i < n && (p[i] == '+' || p[i] == '-')) {
            i++;
        }
        int exp = 0;
        while (i < n && fp_digit(p[i])) {
            exp++;
            i++;
        }
        if (exp == 0) {
            return 0;
        }
    }
    if (i < n && (p[i] == 'f' || p[i] == 'F' || p[i] == 'd' || p[i] == 'D')) {
        i++;
    }
    return i == n ? 1 : 0;
}

static locale_t fp_c_locale(void) {
    static locale_t loc;
    if (!loc) {
        loc = newlocale(LC_ALL_MASK, "C", NULL);
    }
    return loc;
}

// Parse one Java floating literal. `as_float` selects float rounding.
static int parse_fp(void *sv, double *out_d, float *out_f, int as_float) {
    if (!sv) {
        spacebound_throw_builtin(
            "java/lang/NullPointerException",
            "Cannot invoke \"String.trim()\" because \"in\" is null");
        return 0;
    }
    string_t *s = sv;
    int begin = 0;
    int end = sb_string_utf8_length(s);
    while (begin < end && (unsigned char)sb_string_utf8(s)[begin] <= 0x20) {
        begin++;
    }
    while (end > begin && (unsigned char)sb_string_utf8(s)[end - 1] <= 0x20) {
        end--;
    }
    const char *p = sb_string_utf8(s) + begin;
    int n = end - begin;
    // What the message of a bad number quotes.
    const char *shown = sb_java_release.number_message_keeps_blanks ? sb_string_utf8(s) : p;
    int shown_n = sb_java_release.number_message_keeps_blanks ? sb_string_utf8_length(s) : n;
    if (n == 0) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "empty String");
        return 0;
    }
    int i = 0;
    int negative = 0;
    if (p[i] == '-' || p[i] == '+') {
        negative = p[i] == '-';
        i++;
    }
    if (i < n && p[i] == 'N') {
        if (n - i == 3 && p[i + 1] == 'a' && p[i + 2] == 'N') {
            if (as_float) {
                *out_f = nanf("");
            } else {
                *out_d = nan("");
            }
            return 1;
        }
        throw_fp_input(shown, shown_n);
        return 0;
    }
    if (i < n && p[i] == 'I') {
        if (n - i == 8 && memcmp(p + i, "Infinity", 8) == 0) {
            if (as_float) {
                *out_f = negative ? -INFINITY : INFINITY;
            } else {
                *out_d = negative ? -INFINITY : INFINITY;
            }
            return 1;
        }
        throw_fp_input(shown, shown_n);
        return 0;
    }
    int hex = i + 1 < n && p[i] == '0' && (p[i + 1] == 'x' || p[i + 1] == 'X');
    if (hex) {
        if (!fp_hex_ok(p, n)) {
            throw_fp_input(shown, shown_n);
            return 0;
        }
    } else {
        int ok = fp_decimal_ok(p, n);
        if (ok == 2) {
            spacebound_throw_builtin("java/lang/NumberFormatException", "multiple points");
            return 0;
        }
        if (ok != 1) {
            throw_fp_input(shown, shown_n);
            return 0;
        }
    }
    char stack[128];
    char *buf = stack;
    if (n + 1 > (int)sizeof(stack)) {
        buf = malloc((size_t)n + 1);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
    }
    memcpy(buf, p, (size_t)n);
    buf[n] = '\0';
    int conv = n;
    char last = buf[conv - 1];
    if (last == 'f' || last == 'F' || last == 'd' || last == 'D') {
        buf[conv - 1] = '\0';
    }
    locale_t loc = fp_c_locale();
    if (as_float) {
        *out_f = loc ? strtof_l(buf, NULL, loc) : strtof(buf, NULL);
    } else {
        *out_d = loc ? strtod_l(buf, NULL, loc) : strtod(buf, NULL);
    }
    if (buf != stack) {
        free(buf);
    }
    return 1;
}

double spacebound_double_parse(void *s) {
    double v = 0;
    if (!parse_fp(s, &v, NULL, 0)) {
        return 0;
    }
    return v;
}

float spacebound_float_parse(void *s) {
    float v = 0;
    if (!parse_fp(s, NULL, &v, 1)) {
        return 0;
    }
    return v;
}

void *spacebound_boolean_tostring(int v) {
    return spacebound_string_valueof_bool(v != 0);
}

// NumberFormatException.forCharSequence.
static void throw_for_range(void *text, int index) {
    string_t *s = text;
    size_t cap = (size_t)sb_string_utf8_length(s) + 64;
    char *buf = malloc(cap);
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(buf, cap, "Error at index %d in: \"%.*s\"", index, sb_string_utf8_length(s), sb_string_utf8(s));
    spacebound_throw_builtin("java/lang/NumberFormatException", buf);
    free(buf);
}

// Integer.parseInt(CharSequence, int, int, int).
int spacebound_integer_parse_range(void *cs, int begin, int end, int radix) {
    void *all = spacebound_cs_tostring(cs);
    if (spacebound_pending) {
        return 0;
    }
    if (begin < 0 || begin > end || end > string_length(all)) {
        char buf[96];
        snprintf(buf, sizeof(buf), "Range [%d, %d) out of bounds for length %d", begin, end, string_length(all));
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", buf);
        return 0;
    }
    if (radix < 2 || radix > 36) {
        return spacebound_integer_parse_radix(all, radix);
    }
    if (begin == end) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "For input string: \"\"");
        return 0;
    }
    void *text = spacebound_string_substring(all, begin, end);
    int n = end - begin;
    int first = spacebound_string_charat(text, 0);
    int neg = first == '-';
    int i = neg || first == '+';
    long long limit = neg ? 2147483648ll : 2147483647ll;
    long long acc = 0;
    if (i == n) {
        throw_for_range(text, i);
        return 0;
    }
    for (; i < n; i++) {
        int d = spacebound_character_digit(spacebound_string_charat(text, i), radix);
        if (d < 0 || acc * radix + d > limit) {
            throw_for_range(text, i);
            return 0;
        }
        acc = acc * radix + d;
    }
    return (int)(neg ? -acc : acc);
}

int spacebound_integer_parse_radix(void *sv, int radix) {
    if (radix < 2) {
        char buf[64];
        snprintf(buf, sizeof(buf), "radix %d less than Character.MIN_RADIX", radix);
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    if (radix > 36) {
        char buf[64];
        snprintf(buf, sizeof(buf), "radix %d greater than Character.MAX_RADIX", radix);
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        throw_for_input(s, radix);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int i = 0;
    int neg = 0;
    if (n > 0 && (units[0] == '+' || units[0] == '-')) {
        neg = units[0] == '-';
        i = 1;
    }
    if (i >= n) {
        free(units);
        throw_for_input(s, radix);
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = neg ? 2147483648ull : 2147483647ull;
    for (; i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        if (acc > (limit - (unsigned)d) / (unsigned)radix) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    free(units);
    int value = neg ? -(int)acc : (int)acc;
    if (neg && acc == 2147483648ull) {
        value = -2147483647 - 1;
    }
    return value;
}

// Integer.getInteger: null if the property is not set or has no number.
void *spacebound_integer_property(void *name) {
    void *text = name && sb_string_utf8_length((string_t *)name) > 0 ? spacebound_system_get_property0(name) : NULL;
    if (!text) {
        return NULL;
    }
    int value = spacebound_integer_decode(text);
    if (spacebound_pending) {
        sb_spacebound_clear_pending();
        return NULL;
    }
    return spacebound_integer_valueof(value);
}

void *spacebound_integer_property_or(void *name, int fallback) {
    void *value = spacebound_integer_property(name);
    return value ? value : spacebound_integer_valueof(fallback);
}

long long spacebound_long_parse_radix(void *sv, int radix) {
    // Reuse the int parser's validation by parsing into 64 bits here.
    if (radix < 2 || radix > 36 || !sv) {
        int ignored = spacebound_integer_parse_radix(sv, radix);
        (void)ignored;
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        throw_for_input(s, radix);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int i = 0;
    int neg = 0;
    if (n > 0 && (units[0] == '+' || units[0] == '-')) {
        neg = units[0] == '-';
        i = 1;
    }
    if (i >= n) {
        free(units);
        throw_for_input(s, radix);
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = neg ? 9223372036854775808ull : 9223372036854775807ull;
    for (; i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        if (acc > (limit - (unsigned)d) / (unsigned)radix) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    free(units);
    if (neg && acc == 9223372036854775808ull) {
        return (-9223372036854775807LL - 1);
    }
    long long value = (long long)acc;
    return neg ? -value : value;
}

void *spacebound_integer_to_radix(int v, int radix) {
    if (radix < 2 || radix > 36) {
        radix = 10;
    }
    if (radix == 10) {
        return spacebound_string_valueof_int(v);
    }
    char buf[40];
    char tmp[40];
    unsigned u = v < 0 ? 0u - (unsigned)v : (unsigned)v;
    int n = 0;
    if (u == 0) {
        tmp[n++] = '0';
    }
    while (u) {
        int d = (int)(u % (unsigned)radix);
        tmp[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        u /= (unsigned)radix;
    }
    if (v < 0) {
        tmp[n++] = '-';
    }
    for (int i = 0; i < n; i++) {
        buf[i] = tmp[n - 1 - i];
    }
    return sb_new_text(buf, n);
}

int spacebound_integer_nlz(int v) {
    return v == 0 ? 32 : __builtin_clz((unsigned)v);
}

void *spacebound_double_tostring(unsigned long long bits) {
    return spacebound_string_valueof_double(bits);
}

void *spacebound_float_tostring(unsigned bits) {
    return spacebound_string_valueof_float(bits);
}

int spacebound_boolean_logic(int a, int b, int op) {
    a = a != 0;
    b = b != 0;
    if (op == 1) return a && b;
    if (op == 2) return a || b;
    return a != b;
}

void *spacebound_long_to_hex(long long v) {
    char buf[20];
    int n = snprintf(buf, sizeof(buf), "%llx", (unsigned long long)v);
    return sb_new_text(buf, n);
}

void *spacebound_boolean_valueof_str(void *s) {
    int v = spacebound_boolean_parse(s);
    return spacebound_boolean_valueof(v);
}

int spacebound_integer_parse_unsigned(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "For input string: \"\"");
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)sb_string_utf8_length(s) + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", sb_string_utf8_length(s), sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        free(buf);
        return 0;
    }
    int i = (n > 0 && units[0] == '+') ? 1 : 0;
    if (i >= n) {
        free(units);
        throw_for_input(s, 10);
        return 0;
    }
    unsigned long long acc = 0;
    for (; i < n; i++) {
        int digit = spacebound_character_digit(units[i], 10);
        if (digit < 0) {
            free(units);
            throw_for_input(s, 10);
            return 0;
        }
        if (acc > (4294967295ull - (unsigned)digit) / 10ull) {
            free(units);
            size_t cap = (size_t)sb_string_utf8_length(s) + 80;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", sb_string_utf8_length(s), sb_string_utf8(s));
            spacebound_throw_builtin("java/lang/NumberFormatException", buf);
            free(buf);
            return 0;
        }
        acc = acc * 10ull + (unsigned)digit;
    }
    free(units);
    return (int)acc;
}

static void *unsigned_text(unsigned long long v, int radix, int bits) {
    char buf[72];
    char tmp[72];
    int n = 0;
    if (radix < 2 || radix > 36) {
        radix = 10;
    }
    unsigned long long mask = bits == 32 ? 0xffffffffull : ~0ull;
    v &= mask;
    if (v == 0) {
        tmp[n++] = '0';
    }
    while (v) {
        int d = (int)(v % (unsigned)radix);
        tmp[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        v /= (unsigned)radix;
    }
    for (int i = 0; i < n; i++) {
        buf[i] = tmp[n - 1 - i];
    }
    return sb_new_text(buf, n);
}

void *spacebound_integer_to_unsigned(int v, int radix) {
    return unsigned_text((unsigned)v, radix, 32);
}

void *spacebound_long_to_unsigned(long long v, int radix) {
    return unsigned_text((unsigned long long)v, radix, 64);
}

long long spacebound_integer_to_unsigned_long(int v) {
    return (long long)(unsigned)v;
}

int spacebound_integer_div_unsigned(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    return (int)((unsigned)a / (unsigned)b);
}

int spacebound_integer_rem_unsigned(int a, int b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    return (int)((unsigned)a % (unsigned)b);
}

static void throw_decode_input(const uint16_t *units, int begin, int end, int neg, int radix) {
    // Integer.decode retries Integer.valueOf on the digit tail, with a leading
    // minus when the original text was negative. The thrown message is that retry.
    int tail = end > begin ? end - begin : 0;
    int n = tail + (neg ? 1 : 0);
    uint16_t *buf = malloc(((size_t)n + 1) * sizeof(uint16_t));
    if (!buf) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    int w = 0;
    if (neg) {
        buf[w++] = '-';
    }
    for (int i = begin; i < end; i++) {
        buf[w++] = units[i];
    }
    string_t *text = sb_string_from_units(buf, w);
    free(buf);
    throw_for_input(text, radix);
}

int spacebound_integer_decode(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.isEmpty()\" because \"nm\" is null");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Zero length string");
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int index = 0;
    int neg = 0;
    if (units[0] == '-' || units[0] == '+') {
        neg = units[0] == '-';
        index = 1;
    }
    int radix = 10;
    if (index + 1 < n && units[index] == '0' && (units[index + 1] == 'x' || units[index + 1] == 'X')) {
        radix = 16;
        index += 2;
    } else if (index < n && units[index] == '#') {
        radix = 16;
        index += 1;
    } else if (index < n && units[index] == '0' && n > index + 1) {
        radix = 8;
        index += 1;
    }
    if (index < n && (units[index] == '-' || units[index] == '+')) {
        free(units);
        spacebound_throw_builtin("java/lang/NumberFormatException", "Sign character in wrong position");
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = neg ? 2147483648ull : 2147483647ull;
    int ok = index < n;
    for (int i = index; ok && i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0 || acc > (limit - (unsigned)d) / (unsigned)radix) {
            ok = 0;
            break;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    if (!ok) {
        throw_decode_input(units, index, n, neg, radix);
        free(units);
        return 0;
    }
    free(units);
    if (neg && acc == 2147483648ull) {
        return INT_MIN;
    }
    int value = (int)acc;
    return neg ? -value : value;
}

int spacebound_integer_parse_unsigned_radix(void *sv, int radix) {
    if (radix < 2 || radix > 36) {
        return spacebound_integer_parse_radix(sv, radix);
    }
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        throw_for_input(s, radix);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)sb_string_utf8_length(s) + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", sb_string_utf8_length(s), sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        free(buf);
        return 0;
    }
    int i = (n > 0 && units[0] == '+') ? 1 : 0;
    if (i >= n) {
        free(units);
        throw_for_input(s, radix);
        return 0;
    }
    unsigned long long acc = 0;
    for (; i < n; i++) {
        int digit = spacebound_character_digit(units[i], radix);
        if (digit < 0) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        if (acc > (4294967295ull - (unsigned)digit) / (unsigned)radix) {
            free(units);
            size_t cap = (size_t)sb_string_utf8_length(s) + 96;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            if (radix == 10) {
                snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", sb_string_utf8_length(s), sb_string_utf8(s));
            } else {
                snprintf(buf, cap, "String value %.*s exceeds range of unsigned int.", sb_string_utf8_length(s), sb_string_utf8(s));
            }
            spacebound_throw_builtin("java/lang/NumberFormatException", buf);
            free(buf);
            return 0;
        }
        acc = acc * (unsigned)radix + (unsigned)digit;
    }
    free(units);
    return (int)acc;
}

long long spacebound_long_parse_unsigned(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        throw_for_input(s, 10);
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)sb_string_utf8_length(s) + 64;
        char *buf = malloc(cap);
        if (!buf) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", sb_string_utf8_length(s), sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        free(buf);
        return 0;
    }
    int i = (n > 0 && units[0] == '+') ? 1 : 0;
    if (i >= n) {
        free(units);
        throw_for_input(s, 10);
        return 0;
    }
    unsigned long long acc = 0;
    for (; i < n; i++) {
        int digit = spacebound_character_digit(units[i], 10);
        if (digit < 0) {
            free(units);
            throw_for_input(s, 10);
            return 0;
        }
        if (acc > (ULLONG_MAX - (unsigned)digit) / 10ull) {
            free(units);
            size_t cap = (size_t)sb_string_utf8_length(s) + 96;
            char *buf = malloc(cap);
            if (!buf) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            snprintf(buf, cap, "String value %.*s exceeds range of unsigned long.", sb_string_utf8_length(s), sb_string_utf8(s));
            spacebound_throw_builtin("java/lang/NumberFormatException", buf);
            free(buf);
            return 0;
        }
        acc = acc * 10ull + (unsigned)digit;
    }
    free(units);
    return (long long)acc;
}

int spacebound_boolean_compare(int a, int b) {
    int x = a != 0;
    int y = b != 0;
    return x == y ? 0 : (x ? 1 : -1);
}

void *spacebound_long_to_radix(long long v, int radix) {
    if (radix < 2 || radix > 36) {
        radix = 10;
    }
    if (radix == 10) {
        return spacebound_string_valueof_long(v);
    }
    char buf[72];
    char tmp[72];
    unsigned long long u = v < 0 ? 0ull - (unsigned long long)v : (unsigned long long)v;
    int n = 0;
    if (u == 0) {
        tmp[n++] = '0';
    }
    while (u) {
        int d = (int)(u % (unsigned)radix);
        tmp[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
        u /= (unsigned)radix;
    }
    if (v < 0) {
        tmp[n++] = '-';
    }
    for (int i = 0; i < n; i++) {
        buf[i] = tmp[n - 1 - i];
    }
    return sb_new_text(buf, n);
}

long long spacebound_long_parse_unsigned_radix(void *sv, int radix) {
    if (radix < 2 || radix > 36) {
        char buf[64];
        if (radix < 2) {
            snprintf(buf, sizeof(buf), "radix %d less than Character.MIN_RADIX", radix);
        } else {
            snprintf(buf, sizeof(buf), "radix %d greater than Character.MAX_RADIX", radix);
        }
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    if (!sv) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Cannot parse null string");
        return 0;
    }
    string_t *s = sv;
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    if (n > 0 && units[0] == '-') {
        free(units);
        size_t cap = (size_t)sb_string_utf8_length(s) + 64;
        char *buf = malloc(cap);
        snprintf(buf, cap, "Illegal leading minus sign on unsigned string %.*s.", sb_string_utf8_length(s), sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        free(buf);
        return 0;
    }
    int i = (n > 0 && units[0] == '+') ? 1 : 0;
    if (i >= n) {
        free(units);
        throw_for_input(s, radix);
        return 0;
    }
    unsigned long long acc = 0;
    for (; i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0 || acc > (ULLONG_MAX - (unsigned)d) / (unsigned)radix) {
            free(units);
            throw_for_input(s, radix);
            return 0;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    free(units);
    return (long long)acc;
}

void *spacebound_long_valueof_str(void *s, int radix, int has_radix) {
    long long v = has_radix ? spacebound_long_parse_radix(s, radix) : spacebound_long_parse(s);
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_long_valueof(v);
}

long long spacebound_long_decode(void *sv) {
    if (!sv) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot invoke \"String.isEmpty()\" because \"nm\" is null");
        return 0;
    }
    string_t *s = sv;
    if (string_is_empty(s)) {
        spacebound_throw_builtin("java/lang/NumberFormatException", "Zero length string");
        return 0;
    }
    int n = 0;
    uint16_t *units = sb_string_copy_units(s, &n);
    int index = 0;
    int neg = 0;
    if (units[0] == '-' || units[0] == '+') {
        neg = units[0] == '-';
        index = 1;
    }
    int radix = 10;
    if (index + 1 < n && units[index] == '0' && (units[index + 1] == 'x' || units[index + 1] == 'X')) {
        radix = 16;
        index += 2;
    } else if (index < n && units[index] == '#') {
        radix = 16;
        index += 1;
    } else if (index < n && units[index] == '0' && n > index + 1) {
        radix = 8;
        index += 1;
    }
    if (index < n && (units[index] == '-' || units[index] == '+')) {
        free(units);
        spacebound_throw_builtin("java/lang/NumberFormatException", "Sign character in wrong position");
        return 0;
    }
    unsigned long long acc = 0;
    unsigned long long limit = neg ? 9223372036854775808ull : 9223372036854775807ull;
    int ok = index < n;
    for (int i = index; ok && i < n; i++) {
        int d = spacebound_character_digit(units[i], radix);
        if (d < 0 || acc > (limit - (unsigned)d) / (unsigned)radix) {
            ok = 0;
            break;
        }
        acc = acc * (unsigned)radix + (unsigned)d;
    }
    if (!ok) {
        throw_decode_input(units, index, n, neg, radix);
        free(units);
        return 0;
    }
    free(units);
    if (neg && acc == 9223372036854775808ull) {
        return LLONG_MIN;
    }
    long long value = (long long)acc;
    return neg ? -value : value;
}

int spacebound_long_nlz(long long v) {
    return v == 0 ? 64 : __builtin_clzll((unsigned long long)v);
}

int spacebound_long_ntz(long long v) {
    return v == 0 ? 64 : __builtin_ctzll((unsigned long long)v);
}

long long spacebound_long_div_unsigned(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    return (long long)((unsigned long long)a / (unsigned long long)b);
}

long long spacebound_long_rem_unsigned(long long a, long long b) {
    if (b == 0) {
        spacebound_throw_builtin("java/lang/ArithmeticException", "/ by zero");
        return 0;
    }
    return (long long)((unsigned long long)a % (unsigned long long)b);
}

int spacebound_long_hash(long long v) {
    return (int)(v ^ (v >> 32));
}

int spacebound_integer_ntz(int v) {
    return v == 0 ? 32 : __builtin_ctz((unsigned)v);
}

void *spacebound_integer_valueof_radix(void *s, int radix) {
    int v = spacebound_integer_parse_radix(s, radix);
    if (spacebound_pending) {
        return NULL;
    }
    return spacebound_integer_valueof(v);
}

int spacebound_integer_compare_to(void *recv, void *other) {
    if (!recv) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (!other) {
        sb_throw_field_npe("value", "anotherInteger");
        return 0;
    }
    spacebound_check_cast(other, "java/lang/Integer");
    if (spacebound_pending) {
        return 0;
    }
    return spacebound_integer_compare(spacebound_integer_intvalue(recv), spacebound_integer_intvalue(other));
}

static int decode_narrow(void *text, int least, int most) {
    int value = spacebound_integer_decode(text);
    if (!spacebound_pending && (value < least || value > most)) {
        string_t *s = text;
        size_t size = (size_t)sb_string_utf8_length(s) + 64;
        char *message = malloc(size);
        if (!message) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        snprintf(message, size, "Value %d out of range from input %s", value, sb_string_utf8(s));
        spacebound_throw_builtin("java/lang/NumberFormatException", message);
        free(message);
    }
    return value;
}

// `toString` of a number object.
void *spacebound_box_text(void *box) {
    return spacebound_object_tostring(box);
}

void *spacebound_byte_decode(void *text) {
    int value = decode_narrow(text, -128, 127);
    return spacebound_pending ? NULL : spacebound_byte_valueof(value);
}

void *spacebound_short_decode(void *text) {
    int value = decode_narrow(text, -32768, 32767);
    return spacebound_pending ? NULL : spacebound_short_valueof(value);
}

void *spacebound_byte_of_text(void *text) {
    int value = spacebound_byte_parse(text);
    return spacebound_pending ? NULL : spacebound_byte_valueof(value);
}

void *spacebound_short_of_text(void *text) {
    int value = spacebound_short_parse(text);
    return spacebound_pending ? NULL : spacebound_short_valueof(value);
}

int spacebound_byte_parse(void *s) {
    int v = spacebound_integer_parse(s);
    if (spacebound_pending) {
        return 0;
    }
    if (v < -128 || v > 127) {
        string_t *text = s;
        char buf[96];
        snprintf(buf, sizeof(buf), "Value out of range. Value:\"%.*s\" Radix:10", sb_string_utf8_length(text), sb_string_utf8(text));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    return v;
}

int spacebound_short_parse(void *s) {
    int v = spacebound_integer_parse(s);
    if (spacebound_pending) {
        return 0;
    }
    if (v < -32768 || v > 32767) {
        string_t *text = s;
        char buf[96];
        snprintf(buf, sizeof(buf), "Value out of range. Value:\"%.*s\" Radix:10", sb_string_utf8_length(text), sb_string_utf8(text));
        spacebound_throw_builtin("java/lang/NumberFormatException", buf);
        return 0;
    }
    return v;
}

int spacebound_boolean_get(void *name) {
    void *prop = spacebound_system_get_property0(name);
    if (spacebound_pending) {
        spacebound_pending = 0;
        return 0;
    }
    return spacebound_boolean_parse(prop);
}

void *spacebound_double_to_hex(int64_t bits) {
    double value = 0;
    memcpy(&value, &bits, sizeof(value));
    const char *sign = bits < 0 ? "-" : "";
    char text[40];
    uint64_t mantissa = (uint64_t)bits & 0xFFFFFFFFFFFFFULL;
    int exponent = (int)((uint64_t)bits >> 52) & 0x7FF;
    if (value != value) {
        snprintf(text, sizeof(text), "NaN");
    } else if (exponent == 0x7FF) {
        snprintf(text, sizeof(text), "%sInfinity", sign);
    } else if (exponent == 0 && mantissa == 0) {
        snprintf(text, sizeof(text), "%s0x0.0p0", sign);
    } else {
        char digits[14];
        snprintf(digits, sizeof(digits), "%013llx", (unsigned long long)mantissa);
        for (int i = 12; i > 0 && digits[i] == '0'; i--) {
            digits[i] = 0;
        }
        snprintf(text, sizeof(text), "%s0x%d.%sp%d", sign, exponent != 0, digits,
            exponent == 0 ? -1022 : exponent - 1023);
    }
    return sb_new_text(text, (int)strlen(text));
}

void *spacebound_float_valueof_string(void *text) {
    float value = spacebound_float_parse(text);
    int bits;
    memcpy(&bits, &value, sizeof(bits));
    return spacebound_pending ? NULL : spacebound_float_valueof(bits);
}

void *spacebound_double_valueof_string(void *text) {
    double value = spacebound_double_parse(text);
    int64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return spacebound_pending ? NULL : spacebound_double_valueof(bits);
}

// Constructors of the box classes fill the box that `new` allocated.
// All boxes keep their value at offset 8; Float bits sit in the low half.
void spacebound_box_init_text(void *box, void *text, int kind) {
    if (!box) {
        return;
    }
    void *value = NULL;
    switch (kind) {
    case 0: value = spacebound_byte_of_text(text); break;
    case 1: value = spacebound_short_of_text(text); break;
    case 2: value = spacebound_integer_valueof_str(text); break;
    case 3: value = spacebound_long_valueof_str(text, 10, 0); break;
    case 4: value = spacebound_float_valueof_string(text); break;
    case 5: value = spacebound_double_valueof_string(text); break;
    default: return;
    }
    if (!spacebound_pending && value) {
        ((int64_t *)((uint8_t *)box + 8))[0] = ((int64_t *)((uint8_t *)value + 8))[0];
        sb_publish();
    }
}

void spacebound_box_init_float_double(void *box, long long double_bits) {
    if (!box) {
        return;
    }
    double value;
    memcpy(&value, &double_bits, sizeof(value));
    float narrowed = (float)value;
    int32_t bits;
    memcpy(&bits, &narrowed, sizeof(bits));
    ((int64_t *)((uint8_t *)box + 8))[0] = (int64_t)(int32_t)bits;
    sb_publish();
}
