// The native methods of java.util.zip. Inflater and Deflater use the zlib of
// the system, which is opened at the first use.

#include "internal/object.h"
#include <dlfcn.h>

// java.util.zip.CRC32 and CRC32C

static uint32_t crc_step(uint32_t crc, uint8_t byte, uint32_t polynomial) {
    crc ^= byte;
    for (int bit = 0; bit < 8; bit++) {
        crc = crc >> 1 ^ (crc & 1 ? polynomial : 0);
    }
    return crc;
}

// What a byte does to the state when 0 to 7 more bytes follow it, so that eight
// bytes take eight look-ups.
typedef struct {
    uint32_t polynomial;
    pthread_once_t once;
    uint32_t after[8][256];
} crc_table;

static crc_table crc32_table = {0xedb88320u, PTHREAD_ONCE_INIT, {{0}}};
static crc_table crc32c_table = {0x82f63b78u, PTHREAD_ONCE_INIT, {{0}}};

static void fill_crc_table(crc_table *table) {
    for (int byte = 0; byte < 256; byte++) {
        uint32_t state = crc_step(0, (uint8_t)byte, table->polynomial);
        for (int more = 0; more < 8; more++) {
            table->after[more][byte] = state;
            state = crc_step(state, 0, table->polynomial);
        }
    }
}

static void fill_crc32_table(void) { fill_crc_table(&crc32_table); }
static void fill_crc32c_table(void) { fill_crc_table(&crc32c_table); }

static uint32_t crc_of(uint32_t state, const uint8_t *memory, int count, crc_table *table) {
    if (count < 16) {
        while (count-- > 0) {
            state = crc_step(state, *memory++, table->polynomial);
        }
        return state;
    }
    pthread_once(&table->once, table == &crc32_table ? fill_crc32_table : fill_crc32c_table);
    for (; count >= 8; count -= 8, memory += 8) {
        state ^= memory[0] | (uint32_t)memory[1] << 8 | (uint32_t)memory[2] << 16 | (uint32_t)memory[3] << 24;
        state = table->after[7][state & 0xff] ^ table->after[6][state >> 8 & 0xff]
            ^ table->after[5][state >> 16 & 0xff] ^ table->after[4][state >> 24]
            ^ table->after[3][memory[4]] ^ table->after[2][memory[5]]
            ^ table->after[1][memory[6]] ^ table->after[0][memory[7]];
    }
    while (count-- > 0) {
        state = state >> 8 ^ table->after[0][(state ^ *memory++) & 0xff];
    }
    return state;
}

int spacebound_crc32_byte(int crc, int byte) {
    return (int)~crc_step(~(uint32_t)crc, (uint8_t)byte, crc32_table.polynomial);
}

int spacebound_crc32_bytes(int crc, void *bytes, int from, int count) {
    return (int)~crc_of(~(uint32_t)crc, (const uint8_t *)ARRAY_DATA(bytes) + from, count, &crc32_table);
}

int spacebound_crc32_memory(int crc, long long address, int from, int count) {
    return (int)~crc_of(~(uint32_t)crc, (const uint8_t *)(intptr_t)address + from, count, &crc32_table);
}

static int adler32_of(int adler, const uint8_t *memory, int count) {
    uint32_t low = (uint32_t)adler & 0xffff, high = (uint32_t)adler >> 16;
    while (count > 0) {
        // So many bytes can be added before the sums reach 32 bits.
        int part = count < 5552 ? count : 5552;
        count -= part;
        while (part-- > 0) {
            low += *memory++;
            high += low;
        }
        low %= 65521;
        high %= 65521;
    }
    return (int)(high << 16 | low);
}

int spacebound_adler32_bytes(int adler, void *bytes, int from, int count) {
    return adler32_of(adler, (const uint8_t *)ARRAY_DATA(bytes) + from, count);
}

int spacebound_adler32_memory(int adler, long long address, int from, int count) {
    return adler32_of(adler, (const uint8_t *)(intptr_t)address + from, count);
}

int spacebound_adler32_byte(int adler, int byte) {
    uint8_t one = (uint8_t)byte;
    return adler32_of(adler, &one, 1);
}

// Unlike those of CRC32, these take the state itself, and an end.
int spacebound_crc32c_bytes(int crc, void *bytes, int from, int end) {
    return (int)crc_of((uint32_t)crc, (const uint8_t *)ARRAY_DATA(bytes) + from, end - from, &crc32c_table);
}

int spacebound_crc32c_memory(int crc, long long address, int from, int end) {
    return (int)crc_of((uint32_t)crc, (const uint8_t *)(intptr_t)address + from, end - from, &crc32c_table);
}

// zlib's own header is not on every system. This is its z_stream, whose layout
// the version that a stream is made with stands for.
typedef struct {
    const unsigned char *next_in;
    unsigned avail_in;
    unsigned long total_in;
    unsigned char *next_out;
    unsigned avail_out;
    unsigned long total_out;
    const char *msg;
    void *state;
    void *(*zalloc)(void *, unsigned, unsigned);
    void (*zfree)(void *, void *);
    void *opaque;
    int data_type;
    unsigned long adler;
    unsigned long reserved;
} zip_stream_t;

enum { ZIP_OK = 0, ZIP_STREAM_END = 1, ZIP_NEED_DICT = 2, ZIP_STREAM_ERROR = -2, ZIP_DATA_ERROR = -3, ZIP_MEM_ERROR = -4, ZIP_BUF_ERROR = -5 };
enum { ZIP_NO_FLUSH = 0, ZIP_PARTIAL_FLUSH = 1, ZIP_FINISH = 4, ZIP_DEFLATED = 8, ZIP_WINDOW = 15, ZIP_MEMORY = 8 };

#define ZIP_FUNCTIONS(F)                                                                                             \
    F(int, inflateInit2_, (zip_stream_t *, int, const char *, int))                                                  \
    F(int, inflate, (zip_stream_t *, int))                                                                           \
    F(int, inflateSetDictionary, (zip_stream_t *, const unsigned char *, unsigned))                                  \
    F(int, inflateReset, (zip_stream_t *))                                                                           \
    F(int, inflateEnd, (zip_stream_t *))                                                                             \
    F(int, deflateInit2_, (zip_stream_t *, int, int, int, int, int, const char *, int))                              \
    F(int, deflate, (zip_stream_t *, int))                                                                           \
    F(int, deflateParams, (zip_stream_t *, int, int))                                                                \
    F(int, deflateSetDictionary, (zip_stream_t *, const unsigned char *, unsigned))                                  \
    F(int, deflateReset, (zip_stream_t *))                                                                           \
    F(int, deflateEnd, (zip_stream_t *))                                                                             \
    F(const char *, zlibVersion, (void))

static struct {
#define ZIP_MEMBER(result, name, parameters) result(*name) parameters;
    ZIP_FUNCTIONS(ZIP_MEMBER)
#undef ZIP_MEMBER
    int found;
} zip_library;

static void zip_find_library(void) {
#ifdef __APPLE__
    void *library = dlopen("/usr/lib/libz.1.dylib", RTLD_LAZY);
#else
    void *library = dlopen("libz.so.1", RTLD_LAZY | RTLD_LOCAL);
#endif
    if (!library) {
        return;
    }
#define ZIP_FIND(result, name, parameters)                                                                           \
    if (!(zip_library.name = (result(*) parameters)dlsym(library, #name))) {                                         \
        return;                                                                                                      \
    }
    ZIP_FUNCTIONS(ZIP_FIND)
#undef ZIP_FIND
    zip_library.found = 1;
}

static zip_stream_t *zip_new_stream(void) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, zip_find_library);
    if (!zip_library.found) {
        spacebound_throw_builtin("java/lang/InternalError", "the zlib library of the system (libz) was not found");
        return NULL;
    }
    zip_stream_t *stream = calloc(1, sizeof *stream);
    if (!stream) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL);
    }
    return stream;
}

static long long zip_made(zip_stream_t *stream, int result) {
    if (result == ZIP_OK) {
        return (long long)(intptr_t)stream;
    }
    if (result == ZIP_STREAM_ERROR) {
        spacebound_throw_builtin("java/lang/IllegalArgumentException", NULL);
        free(stream);
        return 0;
    }
    spacebound_throw_builtin(
        result == ZIP_MEM_ERROR ? "java/lang/OutOfMemoryError" : "java/lang/InternalError", stream->msg);
    free(stream);
    return 0;
}

long long spacebound_inflater_init(int nowrap) {
    zip_stream_t *stream = zip_new_stream();
    return stream ? zip_made(stream, zip_library.inflateInit2_(
                                         stream, nowrap ? -ZIP_WINDOW : ZIP_WINDOW, zip_library.zlibVersion(),
                                         (int)sizeof *stream))
                  : 0;
}

long long spacebound_deflater_init(int level, int strategy, int nowrap) {
    zip_stream_t *stream = zip_new_stream();
    return stream ? zip_made(stream, zip_library.deflateInit2_(
                                         stream, level, ZIP_DEFLATED, nowrap ? -ZIP_WINDOW : ZIP_WINDOW, ZIP_MEMORY,
                                         strategy, zip_library.zlibVersion(), (int)sizeof *stream))
                  : 0;
}

#define ZIP_STREAM(address) ((zip_stream_t *)(intptr_t)(address))

// One side of a call: memory, or a part of a byte[].
typedef struct {
    unsigned char *bytes;
    int count;
} zip_side_t;

static zip_side_t zip_memory(long long address, int count) {
    return (zip_side_t){(unsigned char *)(intptr_t)address, count};
}

static zip_side_t zip_array(void *array, int from, int count) {
    return (zip_side_t){(unsigned char *)ARRAY_DATA(array) + from, count};
}

typedef struct {
    int result;
    int used;
    int made;
} zip_step_t;

static zip_step_t zip_step(
    zip_stream_t *stream, zip_side_t in, zip_side_t out, int (*run)(zip_stream_t *, int, int), int flush, int params) {
    stream->next_in = in.bytes;
    stream->avail_in = (unsigned)in.count;
    stream->next_out = out.bytes;
    stream->avail_out = (unsigned)out.count;
    int result = run(stream, flush, params);
    zip_step_t step = {result, in.count - (int)stream->avail_in, out.count - (int)stream->avail_out};
    return step;
}

static long long zip_answer(zip_step_t step, int finished, int other) {
    return (long long)((uint64_t)step.used | (uint64_t)step.made << 31 | (uint64_t)finished << 62
                       | (uint64_t)other << 63);
}

static int zip_run_inflate(zip_stream_t *stream, int flush, int params) {
    (void)params;
    return zip_library.inflate(stream, flush);
}

// `used` and `made` are the fields inputConsumed and outputConsumed, which the
// caller reads after an exception.
static long long zip_inflate(int32_t *used, int32_t *made, long long address, zip_side_t in, zip_side_t out) {
    zip_stream_t *stream = ZIP_STREAM(address);
    zip_step_t step = zip_step(stream, in, out, zip_run_inflate, ZIP_PARTIAL_FLUSH, 0);
    switch (step.result) {
    case ZIP_OK:
    case ZIP_BUF_ERROR: return zip_answer(step, 0, 0);
    case ZIP_STREAM_END: return zip_answer(step, 1, 0);
    case ZIP_NEED_DICT: return zip_answer(step, 0, 1);
    case ZIP_DATA_ERROR:
        *used = step.used;
        *made = step.made;
        spacebound_throw_builtin("java/util/zip/DataFormatException", stream->msg);
        return 0;
    case ZIP_MEM_ERROR: spacebound_throw_builtin("java/lang/OutOfMemoryError", NULL); return 0;
    default: spacebound_throw_builtin("java/lang/InternalError", stream->msg); return 0;
    }
}

long long spacebound_inflate_bytes_bytes(
    int32_t *used, int32_t *made, long long stream, void *in, int in_from, int in_count, void *out, int out_from,
    int out_count) {
    return zip_inflate(used, made, stream, zip_array(in, in_from, in_count), zip_array(out, out_from, out_count));
}

long long spacebound_inflate_bytes_buffer(
    int32_t *used, int32_t *made, long long stream, void *in, int in_from, int in_count, long long out, int out_count) {
    return zip_inflate(used, made, stream, zip_array(in, in_from, in_count), zip_memory(out, out_count));
}

long long spacebound_inflate_buffer_bytes(
    int32_t *used, int32_t *made, long long stream, long long in, int in_count, void *out, int out_from, int out_count) {
    return zip_inflate(used, made, stream, zip_memory(in, in_count), zip_array(out, out_from, out_count));
}

long long spacebound_inflate_buffer_buffer(
    int32_t *used, int32_t *made, long long stream, long long in, int in_count, long long out, int out_count) {
    return zip_inflate(used, made, stream, zip_memory(in, in_count), zip_memory(out, out_count));
}

// The lowest bit of `params` says that the level and the strategy change.
static int zip_run_deflate(zip_stream_t *stream, int flush, int params) {
    return params & 1 ? zip_library.deflateParams(stream, params >> 3, params >> 1 & 3)
                      : zip_library.deflate(stream, flush);
}

static long long zip_deflate(long long address, zip_side_t in, zip_side_t out, int flush, int params) {
    zip_stream_t *stream = ZIP_STREAM(address);
    zip_step_t step = zip_step(stream, in, out, zip_run_deflate, flush, params);
    switch (step.result) {
    case ZIP_OK: return zip_answer(step, 0, 0);
    // The change still has to be made.
    case ZIP_BUF_ERROR: return zip_answer(step, 0, params & 1);
    case ZIP_STREAM_END: return zip_answer(step, 1, 0);
    default: spacebound_throw_builtin("java/lang/InternalError", stream->msg); return 0;
    }
}

long long spacebound_deflate_bytes_bytes(
    void *receiver, long long stream, void *in, int in_from, int in_count, void *out, int out_from, int out_count,
    int flush, int params) {
    (void)receiver;
    return zip_deflate(
        stream, zip_array(in, in_from, in_count), zip_array(out, out_from, out_count), flush, params);
}

long long spacebound_deflate_bytes_buffer(
    void *receiver, long long stream, void *in, int in_from, int in_count, long long out, int out_count, int flush,
    int params) {
    (void)receiver;
    return zip_deflate(stream, zip_array(in, in_from, in_count), zip_memory(out, out_count), flush, params);
}

long long spacebound_deflate_buffer_bytes(
    void *receiver, long long stream, long long in, int in_count, void *out, int out_from, int out_count, int flush,
    int params) {
    (void)receiver;
    return zip_deflate(stream, zip_memory(in, in_count), zip_array(out, out_from, out_count), flush, params);
}

long long spacebound_deflate_buffer_buffer(
    void *receiver, long long stream, long long in, int in_count, long long out, int out_count, int flush, int params) {
    (void)receiver;
    return zip_deflate(stream, zip_memory(in, in_count), zip_memory(out, out_count), flush, params);
}

static void zip_check(zip_stream_t *stream, int result) {
    if (result != ZIP_OK) {
        spacebound_throw_builtin(
            result == ZIP_DATA_ERROR || result == -2 ? "java/lang/IllegalArgumentException" : "java/lang/InternalError",
            stream->msg);
    }
}

void spacebound_inflater_dictionary(long long stream, void *bytes, int from, int count) {
    zip_side_t side = zip_array(bytes, from, count);
    zip_check(ZIP_STREAM(stream), zip_library.inflateSetDictionary(ZIP_STREAM(stream), side.bytes, (unsigned)count));
}

void spacebound_inflater_dictionary_memory(long long stream, long long address, int count) {
    zip_check(
        ZIP_STREAM(stream),
        zip_library.inflateSetDictionary(ZIP_STREAM(stream), zip_memory(address, count).bytes, (unsigned)count));
}

void spacebound_deflater_dictionary(long long stream, void *bytes, int from, int count) {
    zip_side_t side = zip_array(bytes, from, count);
    zip_check(ZIP_STREAM(stream), zip_library.deflateSetDictionary(ZIP_STREAM(stream), side.bytes, (unsigned)count));
}

void spacebound_deflater_dictionary_memory(long long stream, long long address, int count) {
    zip_check(
        ZIP_STREAM(stream),
        zip_library.deflateSetDictionary(ZIP_STREAM(stream), zip_memory(address, count).bytes, (unsigned)count));
}

int spacebound_zip_adler(long long stream) { return (int)ZIP_STREAM(stream)->adler; }

static void zip_expect(int result) {
    if (result != ZIP_OK) {
        spacebound_throw_builtin("java/lang/InternalError", NULL);
    }
}

void spacebound_inflater_reset(long long stream) { zip_expect(zip_library.inflateReset(ZIP_STREAM(stream))); }
void spacebound_deflater_reset(long long stream) { zip_expect(zip_library.deflateReset(ZIP_STREAM(stream))); }

void spacebound_inflater_end(long long stream) {
    zip_expect(zip_library.inflateEnd(ZIP_STREAM(stream)) == -2 ? -2 : ZIP_OK);
    free(ZIP_STREAM(stream));
}

// A stream that ends in the middle gives a data error here.
void spacebound_deflater_end(long long stream) {
    zip_expect(zip_library.deflateEnd(ZIP_STREAM(stream)) == -2 ? -2 : ZIP_OK);
    free(ZIP_STREAM(stream));
}
