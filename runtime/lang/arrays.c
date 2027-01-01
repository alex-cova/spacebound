// java.util.Arrays over primitive and object arrays.

#include "internal/common.h"
#include <ctype.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/core.h"

enum { CTS_MIN_MERGE = 32, CTS_MIN_GALLOP = 7, CTS_TMP = 256 };

typedef struct {
    void **a;
    int n;
    void **tmp;
    int tmp_len;
    int min_gallop;
    int stack_size;
    int run_base[49];
    int run_len[49];
} cts_t;
#include "internal/arrays.h"
#include "internal/gc.h"

static void append_bytes(char **buf, int *len, int *cap, const char *text, int n) {
    if (*len + n + 1 > *cap) {
        int next = (*cap ? *cap * 2 : 32);
        while (next < *len + n + 1) {
            next *= 2;
        }
        char *grown = realloc(*buf, (size_t)next);
        if (!grown) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        *buf = grown;
        *cap = next;
    }
    memcpy(*buf + *len, text, (size_t)n);
    *len += n;
    (*buf)[*len] = '\0';
}

void *spacebound_arrays_tostring(void *array) {
    if (!array) {
        return spacebound_string_null();
    }
    array_header_t *header = array;
    const char *name = header->cls && header->cls->name ? header->cls->name : "";
    char *buf = NULL;
    int len = 0;
    int cap = 0;
    append_bytes(&buf, &len, &cap, "[", 1);
    for (int i = 0; i < header->length; i++) {
        if (i) {
            append_bytes(&buf, &len, &cap, ", ", 2);
        }
        char tmp[64];
        int tn = 0;
        if (strcmp(name, "[I") == 0) {
            tn = snprintf(tmp, sizeof(tmp), "%d", sb_array_int(array, 'I', i));
        } else if (strcmp(name, "[J") == 0) {
            tn = snprintf(tmp, sizeof(tmp), "%lld", (long long)((int64_t *)ARRAY_DATA(array))[i]);
        } else if (strcmp(name, "[Z") == 0) {
            const char *t = sb_array_int(array, 'Z', i) ? "true" : "false";
            append_bytes(&buf, &len, &cap, t, (int)strlen(t));
            continue;
        } else if (strcmp(name, "[B") == 0 || strcmp(name, "[S") == 0) {
            tn = snprintf(tmp, sizeof(tmp), "%d", sb_array_int(array, name[1], i));
        } else if (strcmp(name, "[C") == 0) {
            char ch[4];
            int cn = sb_encode_code_point((uint32_t)sb_array_int(array, 'C', i), ch);
            append_bytes(&buf, &len, &cap, ch, cn);
            continue;
        } else if (strcmp(name, "[F") == 0) {
            unsigned bits = (unsigned)((int32_t *)ARRAY_DATA(array))[i];
            float value;
            memcpy(&value, &bits, sizeof(value));
            sb_format_fp(tmp, sizeof(tmp), (double)value, 1);
            tn = (int)strlen(tmp);
        } else if (strcmp(name, "[D") == 0) {
            unsigned long long bits = ((unsigned long long *)ARRAY_DATA(array))[i];
            double value;
            memcpy(&value, &bits, sizeof(value));
            sb_format_fp(tmp, sizeof(tmp), value, 0);
            tn = (int)strlen(tmp);
        } else if (name[0] == '[' && name[1] == 'L') {
            void *elt = ((void **)ARRAY_DATA(array))[i];
            string_t *text = elt ? spacebound_default_tostring(elt) : spacebound_string_null();
            append_bytes(&buf, &len, &cap, sb_string_utf8(text), sb_string_utf8_length(text));
            continue;
        } else {
            tn = snprintf(tmp, sizeof(tmp), "?");
        }
        append_bytes(&buf, &len, &cap, tmp, tn);
    }
    append_bytes(&buf, &len, &cap, "]", 1);
    void *out = sb_new_text(buf, len);
    free(buf);
    return out;
}

int spacebound_arrays_equals(void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
        return 0;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    if (ha->length != hb->length || !ha->cls || !hb->cls || strcmp(ha->cls->name, hb->cls->name) != 0) {
        return 0;
    }
    const char *name = ha->cls->name;
    if (strcmp(name, "[D") == 0) {
        return spacebound_arrays_equals_double(a, b);
    }
    if (strcmp(name, "[F") == 0) {
        unsigned *ea = (unsigned *)ARRAY_DATA(a);
        unsigned *eb = (unsigned *)ARRAY_DATA(b);
        for (int i = 0; i < ha->length; i++) {
            unsigned xa = ea[i];
            unsigned xb = eb[i];
            if ((xa & 0x7f800000u) == 0x7f800000u && (xa & 0x007fffffu) != 0) {
                xa = 0x7fc00000u;
            }
            if ((xb & 0x7f800000u) == 0x7f800000u && (xb & 0x007fffffu) != 0) {
                xb = 0x7fc00000u;
            }
            if (xa != xb) {
                return 0;
            }
        }
        return 1;
    }
    if (name[0] == '[' && name[1] != 'L' && name[1] != '[') {
        int width = sb_primitive_width(name[1]);
        return memcmp(ARRAY_DATA(a), ARRAY_DATA(b), (size_t)width * (size_t)ha->length) == 0;
    }
    void **ea = (void **)ARRAY_DATA(a);
    void **eb = (void **)ARRAY_DATA(b);
    for (int i = 0; i < ha->length; i++) {
        if (ea[i] == eb[i]) {
            continue;
        }
        if (!ea[i] || !eb[i] || !spacebound_virtual_equals(ea[i], eb[i])) {
            return 0;
        }
        if (spacebound_pending) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_arrays_copyof(void *array, int length) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (length < 0) {
        sb_throw_negative_array_size(length);
        return NULL;
    }
    array_header_t *header = array;
    const char *name = header->cls->name;
    void *out = NULL;
    if (name[0] == '[' && name[1] != 'L' && name[1] != '[') {
        out = spacebound_new_primitive_array((unsigned char)name[1], length);
        int width = sb_primitive_width(name[1]);
        int n = header->length < length ? header->length : length;
        memcpy(ARRAY_DATA(out), ARRAY_DATA(array), (size_t)width * (size_t)n);
    } else {
        // Element class is recovered from the array class name.
        out = spacebound_new_objarray(&spacebound_Object_class, length);
        ((array_header_t *)out)->cls = header->cls;
        sb_publish();
        int n = header->length < length ? header->length : length;
        memcpy(ARRAY_DATA(out), ARRAY_DATA(array), sizeof(void *) * (size_t)n);
    }
    return out;
}

void spacebound_arrays_fill_int(void *array, int value) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    for (int i = 0; i < header->length; i++) {
        slots[i] = value;
    }
}

void spacebound_arrays_fill_range_int(void *array, int from, int to, int value) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    if (!sb_arrays_range_check(header->length, from, to)) {
        return;
    }
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    for (int i = from; i < to; i++) {
        slots[i] = value;
    }
}

static int cmp_int(const void *a, const void *b) {
    int32_t x = *(const int32_t *)a;
    int32_t y = *(const int32_t *)b;
    return (x > y) - (x < y);
}

void spacebound_arrays_sort_int(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    qsort(ARRAY_DATA(array), (size_t)header->length, sizeof(int32_t), cmp_int);
}

int spacebound_arrays_binary_search_int(void *array, int key) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    array_header_t *header = array;
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    int lo = 0;
    int hi = header->length - 1;
    while (lo <= hi) {
        int mid = (int)(((unsigned)lo + (unsigned)hi) >> 1);
        int v = slots[mid];
        if (v < key) {
            lo = mid + 1;
        } else if (v > key) {
            hi = mid - 1;
        } else {
            return mid;
        }
    }
    return -lo - 1;
}

static int cmp_long(const void *a, const void *b) {
    int64_t x = *(const int64_t *)a;
    int64_t y = *(const int64_t *)b;
    return (x > y) - (x < y);
}

void spacebound_arrays_sort_long(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    qsort(ARRAY_DATA(array), (size_t)((array_header_t *)array)->length, sizeof(int64_t), cmp_long);
}

int spacebound_arrays_equals_double(void *a, void *b) {
    if (a == b) return 1;
    if (!a || !b) return 0;
    array_header_t *ha = a;
    array_header_t *hb = b;
    if (ha->length != hb->length) return 0;
    unsigned long long *ea = (unsigned long long *)ARRAY_DATA(a);
    unsigned long long *eb = (unsigned long long *)ARRAY_DATA(b);
    for (int i = 0; i < ha->length; i++) {
        if (sb_double_to_long_bits(ea[i]) != sb_double_to_long_bits(eb[i])) {
            return 0;
        }
    }
    return 1;
}

void *spacebound_arrays_copy_range_int(void *array, int from, int to) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    array_header_t *header = array;
    if (from > to) {
        char buf[64];
        snprintf(buf, sizeof(buf), "%d > %d", from, to);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return NULL;
    }
    if (from < 0 || to > header->length) {
        char buf[96];
        int bad = from < 0 ? from : to;
        snprintf(buf, sizeof(buf), "arraycopy: source index %d out of bounds for int[%d]", bad, header->length);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
        return NULL;
    }
    int n = to - from;
    void *out = spacebound_new_primitive_array('I', n);
    memcpy(ARRAY_DATA(out), (int32_t *)ARRAY_DATA(array) + from, sizeof(int32_t) * (size_t)n);
    return out;
}

int spacebound_arrays_hash_int(void *array) {
    if (!array) {
        return 0;
    }
    array_header_t *header = array;
    int32_t *slots = (int32_t *)ARRAY_DATA(array);
    unsigned result = 1;
    for (int i = 0; i < header->length; i++) {
        result = 31u * result + (unsigned)slots[i];
    }
    return (int)result;
}

int spacebound_arrays_hash(void *array) {
    if (!array) {
        return 0;
    }
    array_header_t *header = array;
    const char *name = header->cls ? header->cls->name : "";
    unsigned result = 1;
    if (strcmp(name, "[Z") == 0) {
        int8_t *slots = (int8_t *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (slots[i] ? 1231u : 1237u);
        }
    } else if (strcmp(name, "[B") == 0 || strcmp(name, "[S") == 0 || strcmp(name, "[C") == 0
        || strcmp(name, "[I") == 0) {
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (unsigned)sb_array_int(array, name[1], i);
        }
    } else if (strcmp(name, "[J") == 0) {
        long long *slots = (long long *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            unsigned long long v = (unsigned long long)slots[i];
            result = 31u * result + (unsigned)(v ^ (v >> 32));
        }
    } else if (strcmp(name, "[F") == 0) {
        unsigned *slots = (unsigned *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (unsigned)spacebound_float_to_int_bits(slots[i]);
        }
    } else if (strcmp(name, "[D") == 0) {
        unsigned long long *slots = (unsigned long long *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            unsigned long long v = sb_double_to_long_bits(slots[i]);
            result = 31u * result + (unsigned)(v ^ (v >> 32));
        }
    } else {
        void **slots = (void **)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            result = 31u * result + (unsigned)spacebound_objects_hash(slots[i]);
        }
    }
    return (int)result;
}

void spacebound_arrays_sort_byte(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    int8_t *slots = (int8_t *)ARRAY_DATA(array);
    int counts[256] = {0};
    for (int i = 0; i < ((array_header_t *)array)->length; i++) {
        counts[slots[i] + 128]++;
    }
    for (int value = 0; value < 256; value++) {
        memset(slots, value - 128, (size_t)counts[value]);
        slots += counts[value];
    }
}

int spacebound_arrays_binary_search_long(void *array, long long key) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    array_header_t *header = array;
    long long *slots = (long long *)ARRAY_DATA(array);
    int lo = 0;
    int hi = header->length - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        long long v = slots[mid];
        if (v < key) lo = mid + 1;
        else if (v > key) hi = mid - 1;
        else return mid;
    }
    return -lo - 1;
}

int spacebound_arrays_mismatch(void *a, void *b) {
    if (!a) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return 0;
    }
    if (!b) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"b\" is null");
        return 0;
    }
    if (a == b) {
        return -1;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    const char *name = ha->cls && ha->cls->name ? ha->cls->name : "";
    int n = ha->length < hb->length ? ha->length : hb->length;
    if (strcmp(name, "[J") == 0) {
        int64_t *ea = (int64_t *)ARRAY_DATA(a);
        int64_t *eb = (int64_t *)ARRAY_DATA(b);
        for (int i = 0; i < n; i++) {
            if (ea[i] != eb[i]) {
                return i;
            }
        }
    } else if (strcmp(name, "[D") == 0) {
        unsigned long long *ea = (unsigned long long *)ARRAY_DATA(a);
        unsigned long long *eb = (unsigned long long *)ARRAY_DATA(b);
        for (int i = 0; i < n; i++) {
            if (spacebound_double_compare(ea[i], eb[i]) != 0) {
                return i;
            }
        }
    } else if (strcmp(name, "[F") == 0) {
        int32_t *ea = (int32_t *)ARRAY_DATA(a);
        int32_t *eb = (int32_t *)ARRAY_DATA(b);
        for (int i = 0; i < n; i++) {
            if (spacebound_float_compare((unsigned)ea[i], (unsigned)eb[i]) != 0) {
                return i;
            }
        }
    } else {
        for (int i = 0; i < n; i++) {
            if (sb_array_int(a, name[1], i) != sb_array_int(b, name[1], i)) {
                return i;
            }
        }
    }
    return ha->length == hb->length ? -1 : n;
}

int spacebound_arrays_mismatch_int(void *a, void *b) {
    return spacebound_arrays_mismatch(a, b);
}

int spacebound_arrays_compare(void *a, void *b) {
    if (a == b) {
        return 0;
    }
    if (!a || !b) {
        return a == NULL ? -1 : 1;
    }
    int i = spacebound_arrays_mismatch(a, b);
    if (spacebound_pending) {
        return 0;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    const char *name = ha->cls && ha->cls->name ? ha->cls->name : "";
    int n = ha->length < hb->length ? ha->length : hb->length;
    if (i >= 0 && i < n) {
        if (strcmp(name, "[B") == 0) {
            int x = (signed char)((int8_t *)ARRAY_DATA(a))[i];
            int y = (signed char)((int8_t *)ARRAY_DATA(b))[i];
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[S") == 0) {
            int x = (int16_t)((int16_t *)ARRAY_DATA(a))[i];
            int y = (int16_t)((int16_t *)ARRAY_DATA(b))[i];
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[C") == 0) {
            unsigned x = (unsigned)((uint16_t *)ARRAY_DATA(a))[i] & 0xffffu;
            unsigned y = (unsigned)((uint16_t *)ARRAY_DATA(b))[i] & 0xffffu;
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[J") == 0) {
            int64_t x = ((int64_t *)ARRAY_DATA(a))[i];
            int64_t y = ((int64_t *)ARRAY_DATA(b))[i];
            return (x > y) - (x < y);
        }
        if (strcmp(name, "[F") == 0) {
            return spacebound_float_compare((unsigned)((int32_t *)ARRAY_DATA(a))[i],
                                            (unsigned)((int32_t *)ARRAY_DATA(b))[i]);
        }
        if (strcmp(name, "[D") == 0) {
            return spacebound_double_compare(((unsigned long long *)ARRAY_DATA(a))[i],
                                             ((unsigned long long *)ARRAY_DATA(b))[i]);
        }
        int32_t x = sb_array_int(a, name[1], i);
        int32_t y = sb_array_int(b, name[1], i);
        return (x > y) - (x < y);
    }
    return ha->length - hb->length;
}

int spacebound_arrays_compare_int(void *a, void *b) {
    return spacebound_arrays_compare(a, b);
}

int spacebound_arrays_deep_equals(void *a, void *b) {
    if (a == b) {
        return 1;
    }
    if (!a || !b) {
        return 0;
    }
    if (!sb_arrays_recursion_ok()) {
        return 0;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    if (ha->length != hb->length) {
        return 0;
    }
    void **ea = (void **)ARRAY_DATA(a);
    void **eb = (void **)ARRAY_DATA(b);
    for (int i = 0; i < ha->length; i++) {
        if (ea[i] == eb[i]) {
            continue;
        }
        if (!ea[i]) {
            return 0;
        }
        int equal = sb_arrays_deep_equals0(ea[i], eb[i]);
        if (spacebound_pending) {
            return 0;
        }
        if (!equal) {
            return 0;
        }
    }
    return 1;
}

int spacebound_arrays_deep_hash(void *a) {
    if (!a) {
        return 0;
    }
    if (!sb_arrays_recursion_ok()) {
        return 0;
    }
    array_header_t *header = a;
    unsigned result = 1;
    void **slots = (void **)ARRAY_DATA(a);
    for (int i = 0; i < header->length; i++) {
        void *element = slots[i];
        int element_hash = 0;
        if (!element) {
            element_hash = 0;
        } else if (sb_array_is_object_array(element)) {
            element_hash = spacebound_arrays_deep_hash(element);
            if (spacebound_pending) {
                return 0;
            }
        } else if (sb_array_is_primitive_array(element)) {
            element_hash = spacebound_arrays_hash(element);
        } else {
            element_hash = spacebound_objects_hash(element);
        }
        result = 31u * result + (unsigned)element_hash;
    }
    return (int)result;
}

static void deep_append_string(char **buf, int *len, int *cap, void *text) {
    string_t *s = text ? text : spacebound_string_null();
    append_bytes(buf, len, cap, sb_string_utf8(s), sb_string_utf8_length(s));
}

void *spacebound_arrays_deep_tostring(void *a) {
    if (!a) {
        return LITERAL("null");
    }
    if (!sb_arrays_recursion_ok()) {
        return NULL;
    }
    char *buf = NULL;
    int len = 0;
    int cap = 0;
    void *seen[64];
    int seen_n = 0;
    sb_arrays_deep_tostring_rec(a, &buf, &len, &cap, seen, &seen_n, 64);
    if (spacebound_pending) {
        free(buf);
        return NULL;
    }
    void *out = sb_new_text(buf ? buf : "", len);
    free(buf);
    return out;
}

void sb_arrays_deep_tostring_rec(void *a, char **buf, int *len, int *cap, void **seen, int *seen_n, int seen_cap) {
    if (!a) {
        append_bytes(buf, len, cap, "null", 4);
        return;
    }
    if (!sb_arrays_recursion_ok()) {
        return;
    }
    array_header_t *header = a;
    if (header->length == 0) {
        append_bytes(buf, len, cap, "[]", 2);
        return;
    }
    if (*seen_n < seen_cap) {
        seen[(*seen_n)++] = a;
    }
    append_bytes(buf, len, cap, "[", 1);
    void **slots = (void **)ARRAY_DATA(a);
    for (int i = 0; i < header->length; i++) {
        if (i) {
            append_bytes(buf, len, cap, ", ", 2);
        }
        void *element = slots[i];
        if (!element) {
            append_bytes(buf, len, cap, "null", 4);
        } else if (sb_array_is_primitive_array(element)) {
            deep_append_string(buf, len, cap, spacebound_arrays_tostring(element));
        } else if (sb_array_is_object_array(element)) {
            int cyclic = 0;
            for (int s = 0; s < *seen_n; s++) {
                if (seen[s] == element) {
                    cyclic = 1;
                    break;
                }
            }
            if (cyclic) {
                append_bytes(buf, len, cap, "[...]", 5);
            } else {
                sb_arrays_deep_tostring_rec(element, buf, len, cap, seen, seen_n, seen_cap);
                if (spacebound_pending) {
                    return;
                }
            }
        } else {
            deep_append_string(buf, len, cap, spacebound_default_tostring(element));
        }
    }
    append_bytes(buf, len, cap, "]", 1);
    if (*seen_n > 0 && seen[*seen_n - 1] == a) {
        (*seen_n)--;
    }
}

static int cmp_short(const void *a, const void *b) {
    int x = *(const int16_t *)a;
    int y = *(const int16_t *)b;
    return (x > y) - (x < y);
}

static int cmp_char(const void *a, const void *b) {
    unsigned x = *(const uint16_t *)a;
    unsigned y = *(const uint16_t *)b;
    return (x > y) - (x < y);
}

static int cmp_float_slot(const void *a, const void *b) {
    return sb_float_compare_bits((unsigned)*(const int32_t *)a, (unsigned)*(const int32_t *)b);
}

static int cmp_double_slot(const void *a, const void *b) {
    return sb_double_compare_bits(*(const unsigned long long *)a, *(const unsigned long long *)b);
}

static void cts_copy(void **dst, void **src, int n) {
    if (n > 0) {
        memmove(dst, src, sizeof(void *) * (size_t)n);
        sb_gc_touch_range(dst, sizeof(void *) * (size_t)n);
    }
}

static inline void cts_put(void **slot, void *value) {
    *slot = value;
    sb_gc_touch(slot);
}

static int cts_gallop_left(void *key, void **a, int base, int len, int hint) {
    int last = 0;
    int ofs = 1;
    int cmp = sb_natural_compare(key, a[base + hint], "key");
    if (spacebound_pending) {
        return 0;
    }
    if (cmp > 0) {
        int max = len - hint;
        while (ofs < max) {
            cmp = sb_natural_compare(key, a[base + hint + ofs], "key");
            if (spacebound_pending || cmp <= 0) {
                break;
            }
            last = ofs;
            ofs = (int)(((unsigned)ofs << 1) + 1u);
            if (ofs <= 0) {
                ofs = max;
            }
        }
        if (spacebound_pending) {
            return 0;
        }
        if (ofs > max) {
            ofs = max;
        }
        last += hint;
        ofs += hint;
    } else {
        int max = hint + 1;
        while (ofs < max) {
            cmp = sb_natural_compare(key, a[base + hint - ofs], "key");
            if (spacebound_pending || cmp > 0) {
                break;
            }
            last = ofs;
            ofs = (int)(((unsigned)ofs << 1) + 1u);
            if (ofs <= 0) {
                ofs = max;
            }
        }
        if (spacebound_pending) {
            return 0;
        }
        if (ofs > max) {
            ofs = max;
        }
        int tmp = last;
        last = hint - ofs;
        ofs = hint - tmp;
    }
    last++;
    while (last < ofs) {
        int m = last + ((ofs - last) >> 1);
        cmp = sb_natural_compare(key, a[base + m], "key");
        if (spacebound_pending) {
            return 0;
        }
        if (cmp > 0) {
            last = m + 1;
        } else {
            ofs = m;
        }
    }
    return ofs;
}

static int cts_gallop_right(void *key, void **a, int base, int len, int hint) {
    int ofs = 1;
    int last = 0;
    int cmp = sb_natural_compare(key, a[base + hint], "key");
    if (spacebound_pending) {
        return 0;
    }
    if (cmp < 0) {
        int max = hint + 1;
        while (ofs < max) {
            cmp = sb_natural_compare(key, a[base + hint - ofs], "key");
            if (spacebound_pending || cmp >= 0) {
                break;
            }
            last = ofs;
            ofs = (int)(((unsigned)ofs << 1) + 1u);
            if (ofs <= 0) {
                ofs = max;
            }
        }
        if (spacebound_pending) {
            return 0;
        }
        if (ofs > max) {
            ofs = max;
        }
        int tmp = last;
        last = hint - ofs;
        ofs = hint - tmp;
    } else {
        int max = len - hint;
        while (ofs < max) {
            cmp = sb_natural_compare(key, a[base + hint + ofs], "key");
            if (spacebound_pending || cmp < 0) {
                break;
            }
            last = ofs;
            ofs = (int)(((unsigned)ofs << 1) + 1u);
            if (ofs <= 0) {
                ofs = max;
            }
        }
        if (spacebound_pending) {
            return 0;
        }
        if (ofs > max) {
            ofs = max;
        }
        last += hint;
        ofs += hint;
    }
    last++;
    while (last < ofs) {
        int m = last + ((ofs - last) >> 1);
        cmp = sb_natural_compare(key, a[base + m], "key");
        if (spacebound_pending) {
            return 0;
        }
        if (cmp < 0) {
            ofs = m;
        } else {
            last = m + 1;
        }
    }
    return ofs;
}

static void cts_binary_sort(void **a, int lo, int hi, int start) {
    if (start == lo) {
        start++;
    }
    for (; start < hi; start++) {
        void *pivot = a[start];
        int left = lo;
        int right = start;
        while (left < right) {
            int mid = (int)(((unsigned)left + (unsigned)right) >> 1);
            int cmp = sb_natural_compare(pivot, a[mid], "pivot");
            if (spacebound_pending) {
                return;
            }
            if (cmp < 0) {
                right = mid;
            } else {
                left = mid + 1;
            }
        }
        int n = start - left;
        if (n > 0) {
            cts_copy(a + left + 1, a + left, n);
        }
        cts_put(&a[left], pivot);
    }
}

static void cts_reverse(void **a, int lo, int hi) {
    hi--;
    while (lo < hi) {
        void *t = a[lo];
        cts_put(&a[lo++], a[hi]);
        cts_put(&a[hi--], t);
    }
}

static int cts_count_run(void **a, int lo, int hi) {
    int run_hi = lo + 1;
    if (run_hi == hi) {
        return 1;
    }
    int cmp = sb_natural_compare(a[run_hi++], a[lo], "a[runHi]");
    if (spacebound_pending) {
        return 0;
    }
    if (cmp < 0) {
        while (run_hi < hi) {
            cmp = sb_natural_compare(a[run_hi], a[run_hi - 1], "a[runHi]");
            if (spacebound_pending || cmp >= 0) {
                break;
            }
            run_hi++;
        }
        if (spacebound_pending) {
            return 0;
        }
        cts_reverse(a, lo, run_hi);
    } else {
        while (run_hi < hi) {
            cmp = sb_natural_compare(a[run_hi], a[run_hi - 1], "a[runHi]");
            if (spacebound_pending || cmp < 0) {
                break;
            }
            run_hi++;
        }
        if (spacebound_pending) {
            return 0;
        }
    }
    return run_hi - lo;
}

static int cts_min_run(int n) {
    int r = 0;
    while (n >= CTS_MIN_MERGE) {
        r |= n & 1;
        n >>= 1;
    }
    return n + r;
}

static void cts_ensure(cts_t *ts, int min_cap) {
    if (ts->tmp_len >= min_cap) {
        return;
    }
    unsigned bits = (unsigned)min_cap;
    int shift = bits == 0 ? 32 : __builtin_clz(bits);
    int grown = (int)(0xffffffffu >> shift) + 1;
    if (grown < 0) {
        grown = min_cap;
    } else if (grown > ts->n / 2) {
        grown = ts->n / 2;
    }
    ts->tmp = sb_alloc_refs((size_t)grown);
    ts->tmp_len = grown;
}

static void cts_merge_lo(cts_t *ts, int base1, int len1, int base2, int len2) {
    void **a = ts->a;
    cts_ensure(ts, len1);
    void **tmp = ts->tmp;
    cts_copy(tmp, a + base1, len1);
    int cursor1 = 0;
    int cursor2 = base2;
    int dest = base1;
    cts_put(&a[dest++], a[cursor2++]);
    if (--len2 == 0) {
        cts_copy(a + dest, tmp + cursor1, len1);
        return;
    }
    if (len1 == 1) {
        cts_copy(a + dest, a + cursor2, len2);
        cts_put(&a[dest + len2], tmp[cursor1]);
        return;
    }
    int min_gallop = ts->min_gallop;
    for (;;) {
        int count1 = 0;
        int count2 = 0;
        do {
            int cmp = sb_natural_compare(a[cursor2], tmp[cursor1], "a[cursor2]");
            if (spacebound_pending) {
                return;
            }
            if (cmp < 0) {
                cts_put(&a[dest++], a[cursor2++]);
                count2++;
                count1 = 0;
                if (--len2 == 0) {
                    goto done;
                }
            } else {
                cts_put(&a[dest++], tmp[cursor1++]);
                count1++;
                count2 = 0;
                if (--len1 == 1) {
                    goto done;
                }
            }
        } while ((count1 | count2) < min_gallop);
        do {
            count1 = cts_gallop_right(a[cursor2], tmp, cursor1, len1, 0);
            if (spacebound_pending) {
                return;
            }
            if (count1 != 0) {
                cts_copy(a + dest, tmp + cursor1, count1);
                dest += count1;
                cursor1 += count1;
                len1 -= count1;
                if (len1 <= 1) {
                    goto done;
                }
            }
            cts_put(&a[dest++], a[cursor2++]);
            if (--len2 == 0) {
                goto done;
            }
            count2 = cts_gallop_left(tmp[cursor1], a, cursor2, len2, 0);
            if (spacebound_pending) {
                return;
            }
            if (count2 != 0) {
                cts_copy(a + dest, a + cursor2, count2);
                dest += count2;
                cursor2 += count2;
                len2 -= count2;
                if (len2 == 0) {
                    goto done;
                }
            }
            cts_put(&a[dest++], tmp[cursor1++]);
            if (--len1 == 1) {
                goto done;
            }
            min_gallop--;
        } while (count1 >= CTS_MIN_GALLOP || count2 >= CTS_MIN_GALLOP);
        if (min_gallop < 0) {
            min_gallop = 0;
        }
        min_gallop += 2;
    }
done:
    ts->min_gallop = min_gallop < 1 ? 1 : min_gallop;
    if (len1 == 1) {
        cts_copy(a + dest, a + cursor2, len2);
        cts_put(&a[dest + len2], tmp[cursor1]);
    } else if (len1 == 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException",
            "Comparison method violates its general contract!");
    } else {
        cts_copy(a + dest, tmp + cursor1, len1);
    }
}

static void cts_merge_hi(cts_t *ts, int base1, int len1, int base2, int len2) {
    void **a = ts->a;
    cts_ensure(ts, len2);
    void **tmp = ts->tmp;
    cts_copy(tmp, a + base2, len2);
    int cursor1 = base1 + len1 - 1;
    int cursor2 = len2 - 1;
    int dest = base2 + len2 - 1;
    cts_put(&a[dest--], a[cursor1--]);
    if (--len1 == 0) {
        cts_copy(a + dest - (len2 - 1), tmp, len2);
        return;
    }
    if (len2 == 1) {
        dest -= len1;
        cursor1 -= len1;
        cts_copy(a + dest + 1, a + cursor1 + 1, len1);
        cts_put(&a[dest], tmp[cursor2]);
        return;
    }
    int min_gallop = ts->min_gallop;
    for (;;) {
        int count1 = 0;
        int count2 = 0;
        do {
            int cmp = sb_natural_compare(tmp[cursor2], a[cursor1], "tmp[cursor2]");
            if (spacebound_pending) {
                return;
            }
            if (cmp < 0) {
                cts_put(&a[dest--], a[cursor1--]);
                count1++;
                count2 = 0;
                if (--len1 == 0) {
                    goto done;
                }
            } else {
                cts_put(&a[dest--], tmp[cursor2--]);
                count2++;
                count1 = 0;
                if (--len2 == 1) {
                    goto done;
                }
            }
        } while ((count1 | count2) < min_gallop);
        do {
            count1 = len1 - cts_gallop_right(tmp[cursor2], a, base1, len1, len1 - 1);
            if (spacebound_pending) {
                return;
            }
            if (count1 != 0) {
                dest -= count1;
                cursor1 -= count1;
                len1 -= count1;
                cts_copy(a + dest + 1, a + cursor1 + 1, count1);
                if (len1 == 0) {
                    goto done;
                }
            }
            cts_put(&a[dest--], tmp[cursor2--]);
            if (--len2 == 1) {
                goto done;
            }
            count2 = len2 - cts_gallop_left(a[cursor1], tmp, 0, len2, len2 - 1);
            if (spacebound_pending) {
                return;
            }
            if (count2 != 0) {
                dest -= count2;
                cursor2 -= count2;
                len2 -= count2;
                cts_copy(a + dest + 1, tmp + cursor2 + 1, count2);
                if (len2 <= 1) {
                    goto done;
                }
            }
            cts_put(&a[dest--], a[cursor1--]);
            if (--len1 == 0) {
                goto done;
            }
            min_gallop--;
        } while (count1 >= CTS_MIN_GALLOP || count2 >= CTS_MIN_GALLOP);
        if (min_gallop < 0) {
            min_gallop = 0;
        }
        min_gallop += 2;
    }
done:
    ts->min_gallop = min_gallop < 1 ? 1 : min_gallop;
    if (len2 == 1) {
        dest -= len1;
        cursor1 -= len1;
        cts_copy(a + dest + 1, a + cursor1 + 1, len1);
        cts_put(&a[dest], tmp[cursor2]);
    } else if (len2 == 0) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException",
            "Comparison method violates its general contract!");
    } else {
        cts_copy(a + dest - (len2 - 1), tmp, len2);
    }
}

static void cts_merge_at(cts_t *ts, int i) {
    int base1 = ts->run_base[i];
    int len1 = ts->run_len[i];
    int base2 = ts->run_base[i + 1];
    int len2 = ts->run_len[i + 1];
    ts->run_len[i] = len1 + len2;
    if (i == ts->stack_size - 3) {
        ts->run_base[i + 1] = ts->run_base[i + 2];
        ts->run_len[i + 1] = ts->run_len[i + 2];
    }
    ts->stack_size--;
    int k = cts_gallop_right(ts->a[base2], ts->a, base1, len1, 0);
    if (spacebound_pending) {
        return;
    }
    base1 += k;
    len1 -= k;
    if (len1 == 0) {
        return;
    }
    len2 = cts_gallop_left(ts->a[base1 + len1 - 1], ts->a, base2, len2, len2 - 1);
    if (spacebound_pending || len2 == 0) {
        return;
    }
    if (len1 <= len2) {
        cts_merge_lo(ts, base1, len1, base2, len2);
    } else {
        cts_merge_hi(ts, base1, len1, base2, len2);
    }
}

static void cts_merge_collapse(cts_t *ts) {
    while (ts->stack_size > 1) {
        int n = ts->stack_size - 2;
        if ((n > 0 && ts->run_len[n - 1] <= ts->run_len[n] + ts->run_len[n + 1])
            || (n > 1 && ts->run_len[n - 2] <= ts->run_len[n] + ts->run_len[n - 1])) {
            if (ts->run_len[n - 1] < ts->run_len[n + 1]) {
                n--;
            }
        } else if (n < 0 || ts->run_len[n] > ts->run_len[n + 1]) {
            break;
        }
        cts_merge_at(ts, n);
        if (spacebound_pending) {
            return;
        }
    }
}

static void cts_merge_force(cts_t *ts) {
    while (ts->stack_size > 1) {
        int n = ts->stack_size - 2;
        if (n > 0 && ts->run_len[n - 1] < ts->run_len[n + 1]) {
            n--;
        }
        cts_merge_at(ts, n);
        if (spacebound_pending) {
            return;
        }
    }
}

static void comparable_timsort(void **a, int n) {
    if (n < 2) {
        return;
    }
    if (n < CTS_MIN_MERGE) {
        int init = cts_count_run(a, 0, n);
        if (!spacebound_pending) {
            cts_binary_sort(a, 0, n, init);
        }
        return;
    }
    cts_t ts;
    memset(&ts, 0, sizeof(ts));
    ts.a = a;
    ts.n = n;
    ts.min_gallop = CTS_MIN_GALLOP;
    ts.tmp_len = n < 2 * CTS_TMP ? n / 2 : CTS_TMP;
    ts.tmp = sb_alloc_refs((size_t)ts.tmp_len);
    int min_run = cts_min_run(n);
    int lo = 0;
    int remain = n;
    do {
        int run = cts_count_run(a, lo, n);
        if (spacebound_pending) {
            break;
        }
        if (run < min_run) {
            int force = remain <= min_run ? remain : min_run;
            cts_binary_sort(a, lo, lo + force, lo + run);
            if (spacebound_pending) {
                break;
            }
            run = force;
        }
        ts.run_base[ts.stack_size] = lo;
        ts.run_len[ts.stack_size] = run;
        ts.stack_size++;
        cts_merge_collapse(&ts);
        if (spacebound_pending) {
            break;
        }
        lo += run;
        remain -= run;
    } while (remain != 0);
    if (!spacebound_pending) {
        cts_merge_force(&ts);
    }
}

void spacebound_arrays_sort(void *array) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return;
    }
    array_header_t *header = array;
    const char *name = header->cls->name;
    if (strcmp(name, "[S") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 2, cmp_short);
    } else if (strcmp(name, "[C") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 2, cmp_char);
    } else if (strcmp(name, "[F") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 4, cmp_float_slot);
    } else if (strcmp(name, "[D") == 0) {
        qsort(ARRAY_DATA(array), (size_t)header->length, 8, cmp_double_slot);
    } else if (name[0] == '[' && (name[1] == 'L' || name[1] == '[')) {
        comparable_timsort((void **)ARRAY_DATA(array), header->length);
    }
}

void spacebound_arrays_sort_range_int(void *array, int from, int to) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    array_header_t *header = array;
    if (from > to) {
        char buf[64];
        snprintf(buf, sizeof(buf), "fromIndex(%d) > toIndex(%d)", from, to);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return;
    }
    if (from < 0 || to > header->length) {
        char buf[80];
        snprintf(buf, sizeof(buf), "Array index out of range: %d", from < 0 ? from : to);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
        return;
    }
    qsort((int32_t *)ARRAY_DATA(array) + from, (size_t)(to - from), 4, cmp_int);
}

int spacebound_arrays_binary_search(void *array, long long key, int kind) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return -1;
    }
    array_header_t *header = array;
    int lo = 0;
    int hi = header->length - 1;
    while (lo <= hi) {
        int mid = (int)(((unsigned)lo + (unsigned)hi) >> 1);
        int cmp = 0;
        if (kind == 'S' || kind == 'C') {
            int v = sb_array_int(array, kind, mid);
            if (kind == 'C') {
                unsigned uv = (unsigned)v & 0xffffu;
                unsigned uk = (unsigned)key & 0xffffu;
                cmp = (uv > uk) - (uv < uk);
            } else {
                cmp = (v > (int)key) - (v < (int)key);
            }
        } else if (kind == 'F') {
            cmp = sb_float_compare_bits((unsigned)((int32_t *)ARRAY_DATA(array))[mid], (unsigned)key);
        } else if (kind == 'D') {
            cmp = sb_double_compare_bits(((unsigned long long *)ARRAY_DATA(array))[mid], (unsigned long long)key);
        }
        if (cmp < 0) lo = mid + 1;
        else if (cmp > 0) hi = mid - 1;
        else return mid;
    }
    return -lo - 1;
}

int spacebound_arrays_binary_search_obj(void *array, void *key) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return -1;
    }
    array_header_t *header = array;
    void **slots = (void **)ARRAY_DATA(array);
    int lo = 0;
    int hi = header->length - 1;
    while (lo <= hi) {
        int mid = (int)(((unsigned)lo + (unsigned)hi) >> 1);
        int cmp = sb_natural_compare(slots[mid], key, "midVal");
        if (spacebound_pending) {
            return -1;
        }
        if (cmp < 0) lo = mid + 1;
        else if (cmp > 0) hi = mid - 1;
        else return mid;
    }
    return -lo - 1;
}

void *spacebound_arrays_copy_range(void *array, int from, int to) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    if (from > to) {
        char buf[48];
        snprintf(buf, sizeof(buf), "%d > %d", from, to);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return NULL;
    }
    array_header_t *header = array;
    if (from < 0 || from > header->length) {
        char buf[96];
        snprintf(buf, sizeof(buf), "arraycopy: source index %d out of bounds for array length %d", from, header->length);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
        return NULL;
    }
    int n = to - from;
    const char *name = header->cls->name;
    void *out = NULL;
    if (name[0] == '[' && name[1] != 'L' && name[1] != '[') {
        out = spacebound_new_primitive_array((unsigned char)name[1], n);
        int width = sb_primitive_width(name[1]);
        int avail = header->length - from;
        int copy = avail < n ? avail : n;
        if (copy > 0) {
            memcpy(ARRAY_DATA(out), (char *)ARRAY_DATA(array) + (size_t)from * (size_t)width,
                   (size_t)copy * (size_t)width);
        }
    } else {
        out = spacebound_new_objarray(&spacebound_Object_class, n);
        ((array_header_t *)out)->cls = header->cls;
        sb_publish();
        int avail = header->length - from;
        int copy = avail < n ? avail : n;
        if (copy > 0) {
            memcpy(ARRAY_DATA(out), (void **)ARRAY_DATA(array) + from, sizeof(void *) * (size_t)copy);
        }
    }
    return out;
}

void spacebound_arrays_fill(void *array, long long bits, void *ref, int is_ref) {
    if (!array) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return;
    }
    array_header_t *header = array;
    const char *name = header->cls->name;
    if (is_ref) {
        spacebound_check_astore(array, ref);
        if (spacebound_pending) {
            return;
        }
        void **slots = (void **)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            slots[i] = ref;
        }
        sb_gc_touch_range(slots, sizeof(void *) * (size_t)header->length);
        return;
    }
    if (strcmp(name, "[J") == 0 || strcmp(name, "[D") == 0) {
        long long *slots = (long long *)ARRAY_DATA(array);
        for (int i = 0; i < header->length; i++) {
            slots[i] = bits;
        }
        return;
    }
    int value = (int)bits;
    if (name[1] == 'Z') {
        value = value ? 1 : 0;
    }
    if (sb_primitive_width(name[1]) == 1) {
        memset(ARRAY_DATA(array), value, (size_t)header->length);
        return;
    }
    for (int i = 0; i < header->length; i++) {
        sb_array_set_int(array, name[1], i, value);
    }
}

int sb_arrays_range_check(int length, int from, int to) {
    if (from > to) {
        char buf[80];
        snprintf(buf, sizeof(buf), "fromIndex(%d) > toIndex(%d)", from, to);
        spacebound_throw_builtin("java/lang/IllegalArgumentException", buf);
        return 0;
    }
    if (from < 0 || to > length) {
        char buf[64];
        snprintf(buf, sizeof(buf), "Array index out of range: %d", from < 0 ? from : to);
        spacebound_throw_builtin("java/lang/ArrayIndexOutOfBoundsException", buf);
        return 0;
    }
    return 1;
}

int spacebound_arrays_equals_range_int(void *a, int a0, int a1, void *b, int b0, int b1) {
    if (!a) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"a\" is null");
        return 0;
    }
    if (!b) {
        spacebound_throw_builtin("java/lang/NullPointerException",
            "Cannot read the array length because \"b\" is null");
        return 0;
    }
    array_header_t *ha = a;
    array_header_t *hb = b;
    if (!sb_arrays_range_check(ha->length, a0, a1) || !sb_arrays_range_check(hb->length, b0, b1)) {
        return 0;
    }
    if (a1 - a0 != b1 - b0) {
        return 0;
    }
    int32_t *ea = (int32_t *)ARRAY_DATA(a);
    int32_t *eb = (int32_t *)ARRAY_DATA(b);
    for (int i = 0; i < a1 - a0; i++) {
        if (ea[a0 + i] != eb[b0 + i]) {
            return 0;
        }
    }
    return 1;
}
