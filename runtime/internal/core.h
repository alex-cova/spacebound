// What the core of the runtime (spacebound_runtime.c) offers to other units.
#ifndef SB_INTERNAL_CORE_H
#define SB_INTERNAL_CORE_H

#include "common.h"
#include "strings.h"

#pragma GCC visibility push(hidden)

typedef struct {
    const char *pkg;
    const char *module;
    unsigned char loader; // 0 bootstrap, 1 platform, 2 app
} jdk_pkg_t;

// The String of a C literal, found once for each place in the code.
#define LITERAL(text)                                                                              \
    ({                                                                                             \
        static void *literal_slot;                                                                 \
        void *known = __atomic_load_n(&literal_slot, __ATOMIC_ACQUIRE);                            \
        known ? known : spacebound_literal(&literal_slot, "" text, (int)sizeof(text) - 1);         \
    })

void *sb_new_text(const char *utf8, int len);
extern const jdk_pkg_t *sb_jdk_pkgs;
extern int sb_jdk_pkg_count;

typedef struct {
    const char *cls;
    const char *method;
    const char *file;
    int line; // -1 if not known, -2 for a native method
} call_place_t;

// A call in a trace: the address that it returns to, or a place for Thread.run
// and for what the program made up.
typedef struct {
    uintptr_t address;
    const call_place_t *given;
} trace_entry_t;

void *sb_string_of(const char *cstr);
int sb_lookup_exception_trace(void *obj, const trace_entry_t **trace, size_t *count);
void sb_remember_exception_trace(void *obj, const trace_entry_t *trace, size_t count);
void sb_set_private_ref(spacebound_class_t *cls, void *object, const char *name, void *value);
void sb_set_private_long(spacebound_class_t *cls, void *object, const char *name, long long value);
spacebound_class_t *sb_lookup_class(const char *name);

double sb_bits_d(unsigned long long bits);

int sb_double_compare_bits(unsigned long long ab, unsigned long long bb);

unsigned long long sb_double_to_long_bits(unsigned long long bits);

int sb_float_compare_bits(unsigned ab, unsigned bb);

void sb_format_fp(char *buf, size_t buflen, double value, int is_float);

void *sb_alloc_atomic(int64_t size);

void sb_bytes_add(unsigned char **buf, int *len, int *cap, int b);

void *sb_decode_bytes(void *bytes, int from, int count, int kind);

// A builder holds UTF-16 units as AbstractStringBuilder does: one byte per
// unit (Latin-1) until a unit above 0xFF arrives, then two. `count` is the
// Java length; `room` how many units the buffer has space for.
typedef struct {
    spacebound_class_t *cls;
    int count;
    int room;
    char *buf; // a cell of the heap that only this builder points to
    int coder; // STRING_LATIN1 or STRING_UTF16
    int ascii; // Latin-1 with every unit below 0x80
    int ccap; // Java capacity, in UTF-16 units
    int spare;
} sb_t;

void sb_put(sb_t *sb, const char *bytes, int n);

void *sb_cs_text(void *cs);

int sb_put_decimal(char out[20], long long value);

void sb_reject_charsequence(void *obj);

string_t *sb_slice(const sb_t *sb, int begin, int end);

void sb_string_get_chars_impl(void *sv, int begin, int end, void *dst,
                                  int dst_begin, int string_destination);

int sb_string_unit_len(string_t *s);

void sb_throw_range(const char *cls, int begin, int end, int length);

void *sb_alloc_number_box(spacebound_class_t *meta, int64_t bits);

void *sb_cached_box_slot(_Atomic(void *) *slot, spacebound_class_t *meta, int64_t bits);

int sb_unit_is_java_whitespace(int u);

void **sb_alloc_refs(size_t count);

int32_t sb_array_int(const void *array, int code, int index);

int sb_array_is_object_array(void *array);

int sb_array_is_primitive_array(void *array);

void sb_array_set_int(void *array, int code, int index, int32_t value);

int sb_arrays_deep_equals0(void *e1, void *e2);

int sb_arrays_recursion_ok(void);

int sb_natural_compare(void *left, void *right, const char *who);

int sb_primitive_width(int code);

void sb_throw_negative_array_size(int length);

void *sb_alloc_immortal(size_t size);

int32_t sb_box_i32(void *obj);

int64_t sb_box_i64(void *obj);

void sb_spacebound_clear_pending(void);

void sb_spacebound_throw_builtin_len(const char *class_name, const char *message, int len);

void sb_throw_field_npe(const char *field, const char *who);

extern spacebound_java_release_t sb_java_release;

#pragma GCC visibility pop

#endif
