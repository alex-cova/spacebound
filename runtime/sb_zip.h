// The native methods of java.util.zip. Inflater and Deflater use the zlib of
// the system, which is opened at the first use. Included by
// spacebound_runtime.c.

int spacebound_adler32_bytes(int adler, void *bytes, int from, int count) {
    const int32_t *slots = (const int32_t *)ARRAY_DATA(bytes) + from;
    uint32_t low = (uint32_t)adler & 0xffff, high = (uint32_t)adler >> 16;
    for (int i = 0; i < count; i++) {
        low = (low + (uint8_t)slots[i]) % 65521;
        high = (high + low) % 65521;
    }
    return (int)(high << 16 | low);
}

int spacebound_adler32_memory(int adler, long long address, int from, int count) {
    const uint8_t *memory = (const uint8_t *)(intptr_t)address + from;
    uint32_t low = (uint32_t)adler & 0xffff, high = (uint32_t)adler >> 16;
    for (int i = 0; i < count; i++) {
        low = (low + memory[i]) % 65521;
        high = (high + low) % 65521;
    }
    return (int)(high << 16 | low);
}

int spacebound_adler32_byte(int adler, int byte) {
    uint8_t one = (uint8_t)byte;
    return spacebound_adler32_memory(adler, (long long)(intptr_t)&one, 0, 1);
}

static uint32_t crc32c_step(uint32_t crc, uint8_t byte) {
    crc ^= byte;
    for (int bit = 0; bit < 8; bit++) {
        crc = crc >> 1 ^ (crc & 1 ? 0x82f63b78u : 0);
    }
    return crc;
}

// Unlike those of CRC32, these take the state itself, and an end.
int spacebound_crc32c_bytes(int crc, void *bytes, int from, int end) {
    const int32_t *slots = (const int32_t *)ARRAY_DATA(bytes);
    for (int i = from; i < end; i++) {
        crc = (int)crc32c_step((uint32_t)crc, (uint8_t)slots[i]);
    }
    return crc;
}

int spacebound_crc32c_memory(int crc, long long address, int from, int end) {
    const uint8_t *memory = (const uint8_t *)(intptr_t)address;
    for (int i = from; i < end; i++) {
        crc = (int)crc32c_step((uint32_t)crc, memory[i]);
    }
    return crc;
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

enum { ZIP_OK = 0, ZIP_STREAM_END = 1, ZIP_NEED_DICT = 2, ZIP_DATA_ERROR = -3, ZIP_MEM_ERROR = -4, ZIP_BUF_ERROR = -5 };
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

// One side of a call: memory, or a part of a byte[]. Elements of that are 32
// bits wide, so its bytes move through a buffer.
typedef struct {
    unsigned char *bytes;
    int count;
    int32_t *slots;
} zip_side_t;

static zip_side_t zip_memory(long long address, int count) {
    return (zip_side_t){(unsigned char *)(intptr_t)address, count, NULL};
}

static zip_side_t zip_array(void *array, int from, int count) {
    zip_side_t side = {malloc((size_t)count + 1), count, (int32_t *)ARRAY_DATA(array) + from};
    if (!side.bytes) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    return side;
}

static zip_side_t zip_array_in(void *array, int from, int count) {
    zip_side_t side = zip_array(array, from, count);
    for (int i = 0; i < count; i++) {
        side.bytes[i] = (unsigned char)side.slots[i];
    }
    return side;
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
    if (out.slots) {
        for (int i = 0; i < step.made; i++) {
            out.slots[i] = (signed char)out.bytes[i];
        }
        free(out.bytes);
    }
    if (in.slots) {
        free(in.bytes);
    }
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
    return zip_inflate(used, made, stream, zip_array_in(in, in_from, in_count), zip_array(out, out_from, out_count));
}

long long spacebound_inflate_bytes_buffer(
    int32_t *used, int32_t *made, long long stream, void *in, int in_from, int in_count, long long out, int out_count) {
    return zip_inflate(used, made, stream, zip_array_in(in, in_from, in_count), zip_memory(out, out_count));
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
        stream, zip_array_in(in, in_from, in_count), zip_array(out, out_from, out_count), flush, params);
}

long long spacebound_deflate_bytes_buffer(
    void *receiver, long long stream, void *in, int in_from, int in_count, long long out, int out_count, int flush,
    int params) {
    (void)receiver;
    return zip_deflate(stream, zip_array_in(in, in_from, in_count), zip_memory(out, out_count), flush, params);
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
    zip_side_t side = zip_array_in(bytes, from, count);
    zip_check(ZIP_STREAM(stream), zip_library.inflateSetDictionary(ZIP_STREAM(stream), side.bytes, (unsigned)count));
    free(side.bytes);
}

void spacebound_inflater_dictionary_memory(long long stream, long long address, int count) {
    zip_check(
        ZIP_STREAM(stream),
        zip_library.inflateSetDictionary(ZIP_STREAM(stream), zip_memory(address, count).bytes, (unsigned)count));
}

void spacebound_deflater_dictionary(long long stream, void *bytes, int from, int count) {
    zip_side_t side = zip_array_in(bytes, from, count);
    zip_check(ZIP_STREAM(stream), zip_library.deflateSetDictionary(ZIP_STREAM(stream), side.bytes, (unsigned)count));
    free(side.bytes);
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
