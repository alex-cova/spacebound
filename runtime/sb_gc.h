// Spacebound garbage collector core: a stop-the-world, non-moving
// mark-and-sweep heap. Included once by spacebound_runtime.c, and by the
// unit test in Tests/RuntimeTests, so it depends on nothing but POSIX.
//
// Heap. 256 KiB aligned chunks each hold cells of one size and one kind.
// Objects above SB_GC_SMALL_MAX get a mapping of their own that starts with
// the same chunk header. Mark and allocation bits live in the header, so
// object layouts are untouched. A two-level page map answers "which object,
// if any, does this word point into" for arbitrary words.
//
// Allocation. Each thread allocates from cells that it alone owns, so most
// allocations take no lock and touch no shared memory: they advance a pointer
// through a run of free, zeroed cells. A thread takes ranges of cells from
// the shared chunks under a lock, 8 KiB at first and up to 64 KiB as it goes
// on. A collection takes back all that threads have not used.
//
// Threads stop themselves. A thread is either running Java or runtime code,
// or stopped: parked at a poll, or inside a safe region around a blocking
// call. The collector runs once every registered thread but itself is
// stopped. Rules for runtime code:
//   - never allocate, poll, or call Java code while holding a mutex that
//     another running thread can wait for;
//   - wrap calls that can block in sb_gc_enter_safe / sb_gc_leave_safe, and
//     touch no Java object in between;
//   - release mutexes before sb_gc_leave_safe, which can block.
//
// Generations. Objects never move, so the mark bit is also the age: what a
// collection leaves is old, and keeps its mark. A young collection starts from
// the roots, stops at old objects, and frees only what was allocated since the
// last one. It has to find the old objects that got a new reference:
//   - compiled code and sb_gc_touch note the place of a store in a card;
//   - an object that a stack or register has pointed to since it was new is
//     scanned once more. The frame that made it can still fill it in, without
//     cards;
//   - buffers and structs of the runtime are always scanned.
// A full collection forgets all marks first. It runs when the old objects have
// doubled, and when the program asks.
//
// Stacks and registers are scanned conservatively, interior pointers
// included, so C locals and compiled frames need no registration. Memory
// from malloc is never scanned.
#ifndef SB_GC_H
#define SB_GC_H

#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>

#ifndef MAP_ANONYMOUS
#define MAP_ANONYMOUS MAP_ANON
#endif

#define SB_GC_CHUNK_SHIFT 18
#define SB_GC_CHUNK_SIZE ((size_t)1 << SB_GC_CHUNK_SHIFT)
#define SB_GC_HEADER_SIZE 8192
#define SB_GC_SMALL_MAX 32768
#define SB_GC_MIN_CELL 16
#define SB_GC_MAX_CELLS ((SB_GC_CHUNK_SIZE - SB_GC_HEADER_SIZE) / SB_GC_MIN_CELL)
#define SB_GC_WORDS ((SB_GC_MAX_CELLS + 63) / 64)
#define SB_GC_ADDRESS_BITS 48
#define SB_GC_MAP_BITS ((SB_GC_ADDRESS_BITS - SB_GC_CHUNK_SHIFT + 1) / 2)
#define SB_GC_MAP_LEVEL ((size_t)1 << SB_GC_MAP_BITS)

typedef enum {
    SB_GC_OBJECT, // class pointer first; the scan hook decides what to visit
    SB_GC_ATOMIC, // holds no references; never scanned
    SB_GC_NATIVE, // like OBJECT, and the release hook runs before it is freed
    SB_GC_REFS, // raw reference buffer: every word is scanned
    SB_GC_STRUCT, // like OBJECT, for structs that the runtime writes without cards
    SB_GC_KINDS
} sb_gc_kind_t;

typedef struct sb_gc_chunk {
    struct sb_gc_chunk *next; // all chunks
    struct sb_gc_chunk *next_free; // empty chunks awaiting reuse
    size_t cell;
    size_t ncells;
    size_t mapped; // bytes to unmap; 0 for a small-object chunk
    size_t cursor; // cells from here on belong to no thread
    size_t fresh; // cells from here on have never belonged to one, and are zero
    size_t live; // cells that the last collection left
    int kind;
    int size_class; // -1 for a large object
    int touched; // cells were handed out since the last collection
    uint64_t used[SB_GC_WORDS];
    uint64_t mark[SB_GC_WORDS]; // reached, now or in an earlier collection
    uint64_t *checked; // the marks of a young collection while a full one checks it
} sb_gc_chunk_t;

_Static_assert(sizeof(sb_gc_chunk_t) <= SB_GC_HEADER_SIZE, "chunk header must fit");

// A run of cells that a thread hands out next. They are zeroed, and their
// `used` bits are set. Runs never cross a word of `used`.
typedef struct {
    char *next;
    char *end;
} sb_gc_run_t;

// The cells of one chunk that a thread owns and has not made a run of yet.
typedef struct {
    sb_gc_chunk_t *chunk;
    uint32_t cell; // the next one
    uint32_t limit;
    uint32_t fresh; // cells from here on are still zero
    uint32_t quantum; // bytes that the last range covered
} sb_gc_range_t;

#define SB_GC_MIN_QUANTUM 8192
#define SB_GC_MAX_QUANTUM 65536
#define SB_GC_RUN_BYTES 8192 // zeroed at once, so that it stays in the cache

#define SB_GC_REGISTERS 32
#define SB_GC_THREAD_ROOTS 8

typedef struct sb_gc_thread {
    struct sb_gc_thread *next;
    char *stack_base; // highest address; NULL until the thread runs
    void *stack_top; // saved when the thread stops
    int stopped;
    int safe_depth;
    void *object; // the Thread object, a root while registered
    void **roots[SB_GC_THREAD_ROOTS]; // addresses of thread-local references
    int nroots;
    uintptr_t registers[SB_GC_REGISTERS];
    struct sb_gc_cache *cache; // what it allocates from
    // For traces, and to stop the thread. See spacebound_enter_slow.
    void **runs;
    uintptr_t frame; // where it stopped
    const char *stack_limit;
    _Atomic(const char *) *stack_check;
} sb_gc_thread_t;

// Provided by the including file. All run while the world is stopped.
static void sb_gc_scan_object(void *obj, size_t cell); // visit an OBJECT/NATIVE/STRUCT cell
// Visit what an OBJECT cell has in [from, to), or more of it.
static void sb_gc_scan_part(void *obj, size_t cell, const char *from, const char *to);
static const char *sb_gc_name(void *obj); // for messages
static void sb_gc_mark_roots(void); // process-wide roots
static int sb_gc_mark_weak(void); // mark values whose keys are live; 1 if any was new
static void sb_gc_clear_weak(void); // drop table entries whose keys are dead
static void sb_gc_release(void *obj); // free native resources of a dead NATIVE object

// Read by compiled code at loop back edges. Nonzero asks threads to stop.
_Atomic int spacebound_gc_stop = 0;

// One byte for each KiB of memory. Set when a reference is stored there.
// Places 2 GiB apart share one, which costs time and no correctness.
#define SB_GC_CARD_SHIFT 10
#define SB_GC_CARD_SIZE ((size_t)1 << SB_GC_CARD_SHIFT)
#define SB_GC_CARDS ((size_t)1 << 21)
unsigned char spacebound_gc_cards[SB_GC_CARDS];

static inline unsigned char *sb_gc_card(const void *p) {
    return &spacebound_gc_cards[((uintptr_t)p >> SB_GC_CARD_SHIFT) & (SB_GC_CARDS - 1)];
}

// After storing a reference in an object that this function did not make. The
// test keeps threads from writing the same cache line all the time.
static inline void sb_gc_touch(const void *slot) {
    unsigned char *card = sb_gc_card(slot);
    if (!__atomic_load_n(card, __ATOMIC_RELAXED)) {
        __atomic_store_n(card, 1, __ATOMIC_RELAXED);
    }
}

static inline void sb_gc_touch_range(const void *from, size_t bytes) {
    for (size_t at = 0; at < bytes; at += SB_GC_CARD_SIZE) {
        sb_gc_touch((const char *)from + at);
    }
    if (bytes) {
        sb_gc_touch((const char *)from + bytes - 1);
    }
}

static sb_gc_chunk_t **sb_gc_map[SB_GC_MAP_LEVEL];
static sb_gc_chunk_t *sb_gc_chunks = NULL;
static sb_gc_chunk_t *sb_gc_free_chunks = NULL;

static const uint16_t sb_gc_sizes[] = {
    16, 32, 48, 64, 80, 96, 112, 128, 144, 160, 176, 192, 208, 224, 240, 256, 288, 320, 352, 384,
    416, 448, 480, 512, 576, 640, 704, 768, 832, 896, 960, 1024, 1152, 1280, 1408, 1536, 1664, 1792,
    1920, 2048, 2304, 2560, 2816, 3072, 3328, 3584, 3840, 4096, 5120, 6144, 7168, 8192, 10240,
    12288, 14336, 16384, 20480, 24576, 28672, 32768,
};
#define SB_GC_NSIZES ((int)(sizeof(sb_gc_sizes) / sizeof(sb_gc_sizes[0])))

// What a thread allocates from. A finished thread leaves it to the next one.
typedef struct sb_gc_cache {
    sb_gc_run_t runs[SB_GC_KINDS][SB_GC_NSIZES];
    sb_gc_range_t ranges[SB_GC_KINDS][SB_GC_NSIZES];
    struct sb_gc_cache *next; // all caches
    struct sb_gc_cache *next_idle;
} sb_gc_cache_t;

// For code that runs on no registered thread. Guarded by sb_gc_heap_mu.
static sb_gc_cache_t sb_gc_shared_cache;
static sb_gc_cache_t *sb_gc_caches = &sb_gc_shared_cache; // guarded by sb_gc_world_mu
static sb_gc_cache_t *sb_gc_idle_caches = NULL; // guarded by sb_gc_world_mu
static _Thread_local sb_gc_cache_t *sb_gc_own_cache = NULL;

static sb_gc_chunk_t *sb_gc_current[SB_GC_KINDS][SB_GC_NSIZES];
// Chunks of each size and kind that the last sweep left with free cells.
static sb_gc_chunk_t *sb_gc_partial[SB_GC_KINDS][SB_GC_NSIZES];

static pthread_mutex_t sb_gc_heap_mu = PTHREAD_MUTEX_INITIALIZER;
// Guards the thread list, stop state, and the whole of a collection.
static pthread_mutex_t sb_gc_world_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t sb_gc_world_cv = PTHREAD_COND_INITIALIZER;
static sb_gc_thread_t *sb_gc_threads = NULL;
static int sb_gc_running = 0; // registered threads that are not stopped
static _Atomic int sb_gc_multi = 0; // registered threads; heap lock needed above 1
static _Thread_local sb_gc_thread_t *sb_gc_self = NULL;

static int sb_gc_enabled = 0;
static int sb_gc_collecting = 0;
static int sb_gc_log = 0;
static long sb_gc_stress = 0; // collect every N allocations; poisons freed cells
static long sb_gc_stress_count = 0;
static size_t sb_gc_min_threshold = (size_t)32 << 20;
static size_t sb_gc_threshold = (size_t)32 << 20; // allocate this much between two
// Bytes given to threads since the last collection, used by them or not.
static _Atomic size_t sb_gc_since = 0;
static size_t sb_gc_live = 0; // bytes that survived the last collection
static size_t sb_gc_old_limit = (size_t)32 << 20; // a full collection comes when more than this is live
static _Atomic size_t sb_gc_external = 0; // malloc memory noted since the last full one
static _Atomic int sb_gc_want_full = 0;
static int sb_gc_young = 0; // the running collection is a young one
static int sb_gc_verify = 0; // check each young collection against a full one
static int sb_gc_checking = 0; // that check is running
static void *sb_gc_scanning = NULL; // for the message of the check
static size_t sb_gc_cycles = 0;

typedef struct {
    void **items;
    size_t count;
    size_t capacity;
} sb_gc_list_t;

static sb_gc_list_t sb_gc_gray; // objects marked but not yet scanned
// Objects that stacks and registers point to: in this collection, and in the
// last one.
static sb_gc_list_t sb_gc_held;
static sb_gc_list_t sb_gc_held_before;

// ---------------------------------------------------------------------------
// Chunks and the page map.
// ---------------------------------------------------------------------------

static inline char *sb_gc_data(sb_gc_chunk_t *c) {
    return (char *)c + SB_GC_HEADER_SIZE;
}

static inline sb_gc_chunk_t *sb_gc_chunk_of(uintptr_t p) {
    if (p >> SB_GC_ADDRESS_BITS) {
        return NULL;
    }
    size_t page = p >> SB_GC_CHUNK_SHIFT;
    sb_gc_chunk_t **leaf = sb_gc_map[page >> SB_GC_MAP_BITS];
    return leaf ? leaf[page & (SB_GC_MAP_LEVEL - 1)] : NULL;
}

static int sb_gc_map_set(void *start, size_t bytes, sb_gc_chunk_t *value) {
    size_t first = (uintptr_t)start >> SB_GC_CHUNK_SHIFT;
    size_t last = ((uintptr_t)start + bytes - 1) >> SB_GC_CHUNK_SHIFT;
    if (((uintptr_t)start + bytes - 1) >> SB_GC_ADDRESS_BITS) {
        return 0;
    }
    for (size_t page = first; page <= last; page++) {
        sb_gc_chunk_t ***slot = &sb_gc_map[page >> SB_GC_MAP_BITS];
        if (!*slot) {
            *slot = calloc(SB_GC_MAP_LEVEL, sizeof(sb_gc_chunk_t *));
            if (!*slot) {
                return 0;
            }
        }
        (*slot)[page & (SB_GC_MAP_LEVEL - 1)] = value;
    }
    return 1;
}

// Zeroed memory aligned to the chunk size, or NULL.
static void *sb_gc_map_aligned(size_t bytes) {
    size_t span = bytes + SB_GC_CHUNK_SIZE;
    char *raw = mmap(NULL, span, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (raw == MAP_FAILED) {
        return NULL;
    }
    char *start = (char *)(((uintptr_t)raw + SB_GC_CHUNK_SIZE - 1) & ~(uintptr_t)(SB_GC_CHUNK_SIZE - 1));
    if (start > raw) {
        munmap(raw, (size_t)(start - raw));
    }
    char *end = start + bytes;
    if (raw + span > end) {
        munmap(end, (size_t)(raw + span - end));
    }
    return start;
}

static sb_gc_chunk_t *sb_gc_new_chunk(int kind, int size_class) {
    sb_gc_chunk_t *c = sb_gc_free_chunks;
    if (c) {
        // A chunk that held cells before is dirty throughout, so allocation
        // clears each cell. One that never did (ncells 0) is still zero.
        int dirty = c->ncells != 0;
        sb_gc_free_chunks = c->next_free;
        c->next_free = NULL;
        c->cell = sb_gc_sizes[size_class];
        c->ncells = (SB_GC_CHUNK_SIZE - SB_GC_HEADER_SIZE) / c->cell;
        c->fresh = dirty ? c->ncells : 0;
        memset(c->used, 0, sizeof(c->used));
        memset(c->mark, 0, sizeof(c->mark));
    } else {
        // Map several at once; each is its own aligned chunk.
        const size_t batch = 8;
        char *mem = sb_gc_map_aligned(batch * SB_GC_CHUNK_SIZE);
        if (!mem) {
            return NULL;
        }
        for (size_t i = batch; i-- > 0;) {
            c = (sb_gc_chunk_t *)(mem + i * SB_GC_CHUNK_SIZE);
            if (!sb_gc_map_set(c, SB_GC_CHUNK_SIZE, c)) {
                return NULL;
            }
            c->next = sb_gc_chunks;
            sb_gc_chunks = c;
            if (i > 0) {
                // Untouched: ncells 0 marks it as never used.
                c->size_class = 0;
                c->next_free = sb_gc_free_chunks;
                sb_gc_free_chunks = c;
            }
        }
        c->cell = sb_gc_sizes[size_class];
        c->ncells = (SB_GC_CHUNK_SIZE - SB_GC_HEADER_SIZE) / c->cell;
        c->fresh = 0;
    }
    c->kind = kind;
    c->size_class = size_class;
    c->cursor = 0;
    c->live = 0;
    return c;
}

static uint8_t sb_gc_classes[SB_GC_SMALL_MAX / SB_GC_MIN_CELL + 1];

static void sb_gc_fill_classes(void) {
    int k = 0;
    for (size_t i = 0; i <= SB_GC_SMALL_MAX / SB_GC_MIN_CELL; i++) {
        while (sb_gc_sizes[k] < i * SB_GC_MIN_CELL) {
            k++;
        }
        sb_gc_classes[i] = (uint8_t)k;
    }
}

static inline int sb_gc_class_for(size_t size) {
    return sb_gc_classes[(size + SB_GC_MIN_CELL - 1) / SB_GC_MIN_CELL];
}

// Free cells among [from, to) of a chunk.
static size_t sb_gc_count_free(sb_gc_chunk_t *c, size_t from, size_t to) {
    size_t used = 0;
    for (size_t i = from; i < to;) {
        size_t bit = i & 63;
        size_t n = 64 - bit < to - i ? 64 - bit : to - i;
        uint64_t mask = (n == 64 ? ~(uint64_t)0 : ((uint64_t)1 << n) - 1) << bit;
        used += (size_t)__builtin_popcountll(__atomic_load_n(&c->used[i / 64], __ATOMIC_RELAXED) & mask);
        i += n;
    }
    return to - from - used;
}

// Give the caller cells of a shared chunk, at least one of them free. The
// caller holds the heap lock. 0 when the system is out of memory.
static int sb_gc_claim(sb_gc_range_t *range, int kind, int k) {
    size_t quantum = range->quantum ? (size_t)range->quantum * 2 : SB_GC_MIN_QUANTUM;
    if (quantum > SB_GC_MAX_QUANTUM) {
        quantum = SB_GC_MAX_QUANTUM;
    }
    size_t want = quantum / sb_gc_sizes[k];
    if (want == 0) {
        want = 1;
    }
    for (;;) {
        sb_gc_chunk_t *c = sb_gc_current[kind][k];
        while (c && c->cursor < c->ncells) {
            size_t from = c->cursor;
            size_t to = from + want;
            if (want >= 64) {
                to = (to + 63) & ~(size_t)63; // share no word with another thread
            }
            if (to > c->ncells) {
                to = c->ncells;
            }
            c->cursor = to;
            c->touched = 1;
            size_t open = sb_gc_count_free(c, from, to);
            if (open == 0) {
                continue;
            }
            *range = (sb_gc_range_t){
                .chunk = c,
                .cell = (uint32_t)from,
                .limit = (uint32_t)to,
                .fresh = (uint32_t)c->fresh,
                .quantum = (uint32_t)quantum,
            };
            if (c->fresh < to) {
                c->fresh = to;
            }
            atomic_fetch_add_explicit(&sb_gc_since, open * c->cell, memory_order_relaxed);
            return 1;
        }
        c = sb_gc_partial[kind][k];
        if (c) {
            sb_gc_partial[kind][k] = c->next_free;
            c->next_free = NULL;
        } else {
            c = sb_gc_new_chunk(kind, k);
            if (!c) {
                return 0;
            }
        }
        sb_gc_current[kind][k] = c;
    }
}

// Make a run of the next free cells of a range and return the first one.
// NULL when the range has none left.
static void *sb_gc_next_run(sb_gc_range_t *range, sb_gc_run_t *run) {
    sb_gc_chunk_t *c = range->chunk;
    while (range->cell < range->limit) {
        size_t w = range->cell / 64;
        // Another thread can own cells of the same word.
        uint64_t open = ~__atomic_load_n(&c->used[w], __ATOMIC_RELAXED) & (~(uint64_t)0 << (range->cell & 63));
        if (range->limit < (w + 1) * 64) {
            open &= ((uint64_t)1 << (range->limit & 63)) - 1;
        }
        if (!open) {
            range->cell = (uint32_t)((w + 1) * 64);
            continue;
        }
        size_t first = (size_t)__builtin_ctzll(open);
        uint64_t rest = ~(open >> first);
        size_t n = rest ? (size_t)__builtin_ctzll(rest) : 64;
        // In stress mode every allocation comes here and may collect.
        size_t most = sb_gc_stress ? 1 : SB_GC_RUN_BYTES / c->cell;
        if (n > most) {
            n = most ? most : 1;
        }
        uint64_t mask = (n == 64 ? ~(uint64_t)0 : ((uint64_t)1 << n) - 1) << first;
        __atomic_fetch_or(&c->used[w], mask, __ATOMIC_RELAXED);
        size_t index = w * 64 + first;
        range->cell = (uint32_t)(index + n);
        char *p = sb_gc_data(c) + index * c->cell;
        if (index < range->fresh) {
            memset(p, 0, n * c->cell); // otherwise straight from mmap
        }
        run->next = p + c->cell;
        run->end = p + n * c->cell;
        return p;
    }
    return NULL;
}

static void *sb_gc_alloc_small(sb_gc_cache_t *cache, size_t size, int kind) {
    int k = sb_gc_class_for(size);
    sb_gc_run_t *run = &cache->runs[kind][k];
    if (run->next != run->end) {
        void *p = run->next;
        run->next += sb_gc_sizes[k];
        return p;
    }
    sb_gc_range_t *range = &cache->ranges[kind][k];
    void *p = sb_gc_next_run(range, run);
    if (p) {
        return p;
    }
    // Only a running thread can start another, so a lone thread cannot
    // become one of two during this call.
    int locked = cache != &sb_gc_shared_cache && atomic_load(&sb_gc_multi) > 1;
    if (locked) {
        pthread_mutex_lock(&sb_gc_heap_mu);
    }
    int claimed = sb_gc_claim(range, kind, k);
    if (locked) {
        pthread_mutex_unlock(&sb_gc_heap_mu);
    }
    return claimed ? sb_gc_next_run(range, run) : NULL;
}

// Take back the cells that threads own and have not handed out. The world is
// stopped, and marking has not begun: these cells hold no objects.
static void sb_gc_empty_caches(void) {
    for (sb_gc_cache_t *cache = sb_gc_caches; cache; cache = cache->next) {
        sb_gc_run_t *run = &cache->runs[0][0];
        for (size_t i = 0; i < SB_GC_KINDS * SB_GC_NSIZES; i++, run++) {
            if (run->next == run->end) {
                continue;
            }
            sb_gc_chunk_t *c = (sb_gc_chunk_t *)((uintptr_t)run->next & ~(uintptr_t)(SB_GC_CHUNK_SIZE - 1));
            size_t index = (size_t)(run->next - sb_gc_data(c)) / c->cell;
            size_t n = (size_t)(run->end - run->next) / c->cell; // below 64
            c->used[index / 64] &= ~((((uint64_t)1 << n) - 1) << (index & 63));
        }
        memset(cache->runs, 0, sizeof(cache->runs));
        memset(cache->ranges, 0, sizeof(cache->ranges));
    }
}

static void *sb_gc_alloc_large(size_t size, int kind) {
    const size_t page = 16384; // a multiple of every supported page size
    size_t bytes = (SB_GC_HEADER_SIZE + size + page - 1) & ~(page - 1);
    sb_gc_chunk_t *c = sb_gc_map_aligned(bytes);
    if (!c) {
        return NULL;
    }
    if (!sb_gc_map_set(c, bytes, c)) {
        munmap(c, bytes);
        return NULL;
    }
    c->cell = size;
    c->ncells = 1;
    c->mapped = bytes;
    c->fresh = 1;
    c->kind = kind;
    c->size_class = -1;
    c->used[0] = 1;
    c->touched = 1;
    c->next = sb_gc_chunks;
    sb_gc_chunks = c;
    return sb_gc_data(c);
}

// ---------------------------------------------------------------------------
// Marking.
// ---------------------------------------------------------------------------

// Start of the live cell `p` points into, or NULL.
static inline void *sb_gc_find(uintptr_t p, sb_gc_chunk_t **chunk, size_t *index) {
    sb_gc_chunk_t *c = sb_gc_chunk_of(p);
    if (!c || c->ncells == 0) {
        return NULL;
    }
    uintptr_t data = (uintptr_t)sb_gc_data(c);
    if (p < data) {
        return NULL;
    }
    size_t i = (p - data) / c->cell;
    if (i >= c->ncells || !(c->used[i / 64] >> (i & 63) & 1)) {
        return NULL;
    }
    *chunk = c;
    *index = i;
    return (void *)(data + i * c->cell);
}

static void sb_gc_append(sb_gc_list_t *list, void *obj) {
    if (list->count == list->capacity) {
        size_t capacity = list->capacity ? list->capacity * 2 : 4096;
        void **grown = realloc(list->items, capacity * sizeof(void *));
        if (!grown) {
            fprintf(stderr, "spacebound: out of memory while collecting\n");
            exit(1);
        }
        list->items = grown;
        list->capacity = capacity;
    }
    list->items[list->count++] = obj;
}

// The young collection left out an object that a full one reaches: a store
// without a card.
__attribute__((noinline)) static void sb_gc_missed(void *obj) {
    fprintf(stderr, "spacebound: gc: a young collection missed %s at %p", sb_gc_name(obj), obj);
    if (sb_gc_scanning) {
        fprintf(stderr, ", which %s at %p refers to", sb_gc_name(sb_gc_scanning), sb_gc_scanning);
    } else {
        fprintf(stderr, ", which a root refers to");
    }
    fprintf(stderr, "\n");
    abort();
}

static inline void sb_gc_mark_cell(sb_gc_chunk_t *c, size_t i, void *obj) {
    uint64_t bit = (uint64_t)1 << (i & 63);
    if (c->mark[i / 64] & bit) {
        return;
    }
    if (__builtin_expect(sb_gc_checking, 0) && !(c->checked[i / 64] & bit)) {
        sb_gc_missed(obj);
    }
    c->mark[i / 64] |= bit;
    if (c->kind != SB_GC_ATOMIC) {
        sb_gc_append(&sb_gc_gray, obj);
    }
}

// Mark the object `word` points into, if it points into one.
static inline void sb_gc_mark(uintptr_t word) {
    sb_gc_chunk_t *c;
    size_t i;
    void *obj = sb_gc_find(word, &c, &i);
    if (obj) {
        sb_gc_mark_cell(c, i, obj);
    }
}

static int sb_gc_compare(const void *a, const void *b) {
    uintptr_t x = (uintptr_t) * (void *const *)a, y = (uintptr_t) * (void *const *)b;
    return (x > y) - (x < y);
}

static int sb_gc_was_held(void *obj) {
    return sb_gc_held_before.count
        && bsearch(&obj, sb_gc_held_before.items, sb_gc_held_before.count, sizeof(void *), sb_gc_compare) != NULL;
}

// The same for a word of a thread, which can go on to fill in the object.
static inline void sb_gc_mark_held(uintptr_t word) {
    sb_gc_chunk_t *c;
    size_t i;
    void *obj = sb_gc_find(word, &c, &i);
    if (!obj) {
        return;
    }
    if (c->kind == SB_GC_OBJECT && !sb_gc_checking
        && (sb_gc_held.count == 0 || sb_gc_held.items[sb_gc_held.count - 1] != obj)
        && (!(c->mark[i / 64] >> (i & 63) & 1) || sb_gc_was_held(obj))) {
        sb_gc_append(&sb_gc_held, obj);
    }
    sb_gc_mark_cell(c, i, obj);
}

// True for a marked object and for anything outside the heap, such as class
// metadata and static singletons, which live as long as the process.
static inline int sb_gc_is_live(void *obj) {
    sb_gc_chunk_t *c = sb_gc_chunk_of((uintptr_t)obj);
    if (!c) {
        return 1;
    }
    size_t i;
    if (!sb_gc_find((uintptr_t)obj, &c, &i)) {
        return 0;
    }
    return (int)(c->mark[i / 64] >> (i & 63) & 1);
}

__attribute__((no_sanitize("address"))) static void sb_gc_mark_range(const void *from, const void *to) {
    uintptr_t p = ((uintptr_t)from + sizeof(void *) - 1) & ~(uintptr_t)(sizeof(void *) - 1);
    for (; p + sizeof(void *) <= (uintptr_t)to; p += sizeof(void *)) {
        sb_gc_mark(*(const uintptr_t *)p);
    }
}

__attribute__((no_sanitize("address"))) static void sb_gc_mark_held_range(const void *from, const void *to) {
    uintptr_t p = ((uintptr_t)from + sizeof(void *) - 1) & ~(uintptr_t)(sizeof(void *) - 1);
    for (; p + sizeof(void *) <= (uintptr_t)to; p += sizeof(void *)) {
        sb_gc_mark_held(*(const uintptr_t *)p);
    }
}

static inline void sb_gc_scan(void *obj, sb_gc_chunk_t *c) {
    sb_gc_scanning = obj;
    if (c->kind == SB_GC_REFS) {
        sb_gc_mark_range(obj, (char *)obj + c->cell);
    } else {
        sb_gc_scan_object(obj, c->cell);
    }
    sb_gc_scanning = NULL;
}

static void sb_gc_drain(void) {
    while (sb_gc_gray.count > 0) {
        void *obj = sb_gc_gray.items[--sb_gc_gray.count];
        sb_gc_scan(obj, sb_gc_chunk_of((uintptr_t)obj));
    }
}

// Scan the old objects of a chunk whose cards say that they changed.
static void sb_gc_scan_cards(sb_gc_chunk_t *c) {
    const char *data = sb_gc_data(c);
    const char *end = data + c->ncells * c->cell;
    for (const char *at = data; at < end; at += SB_GC_CARD_SIZE) {
        const unsigned char *card = sb_gc_card(at);
        // Eight cards at once: most are clean.
        uint64_t eight;
        if (((uintptr_t)card & 7) == 0 && at + 8 * SB_GC_CARD_SIZE <= end) {
            memcpy(&eight, card, sizeof(eight));
            if (!eight) {
                at += 7 * SB_GC_CARD_SIZE;
                continue;
            }
        }
        if (!*card) {
            continue;
        }
        const char *to = at + SB_GC_CARD_SIZE < end ? at + SB_GC_CARD_SIZE : end;
        size_t last = (size_t)(to - 1 - data) / c->cell;
        for (size_t i = (size_t)(at - data) / c->cell; i <= last; i++) {
            if (c->mark[i / 64] >> (i & 63) & 1) {
                void *obj = (void *)(data + i * c->cell);
                sb_gc_scanning = obj;
                sb_gc_scan_part(obj, c->cell, at, to);
                sb_gc_scanning = NULL;
            }
        }
    }
}

// What a young collection needs besides the roots.
static void sb_gc_mark_from_old(void) {
    for (size_t i = 0; i < sb_gc_held_before.count; i++) {
        void *obj = sb_gc_held_before.items[i];
        if (i == 0 || obj != sb_gc_held_before.items[i - 1]) {
            sb_gc_append(&sb_gc_gray, obj);
        }
    }
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->live == 0 || c->kind == SB_GC_ATOMIC) {
            continue;
        }
        if (c->kind == SB_GC_OBJECT) {
            sb_gc_scan_cards(c);
            continue;
        }
        size_t words = (c->ncells + 63) / 64;
        for (size_t w = 0; w < words; w++) {
            for (uint64_t old = c->mark[w]; old; old &= old - 1) {
                size_t i = w * 64 + (size_t)__builtin_ctzll(old);
                sb_gc_scan(sb_gc_data(c) + i * c->cell, c);
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Sweeping.
// ---------------------------------------------------------------------------

static void sb_gc_sweep_dead(sb_gc_chunk_t *c, size_t w, uint64_t dead) {
    while (dead) {
        size_t i = w * 64 + (size_t)__builtin_ctzll(dead);
        dead &= dead - 1;
        void *obj = sb_gc_data(c) + i * c->cell;
        if (c->kind == SB_GC_NATIVE) {
            sb_gc_release(obj);
        }
        if (sb_gc_stress) {
            memset(obj, 0xDB, c->cell);
        }
    }
}

static void sb_gc_clean_cards(const char *from, size_t bytes) {
    size_t first = ((uintptr_t)from >> SB_GC_CARD_SHIFT) & (SB_GC_CARDS - 1);
    size_t count = (bytes >> SB_GC_CARD_SHIFT) + 1;
    if (count > SB_GC_CARDS) {
        count = SB_GC_CARDS;
    }
    size_t head = count < SB_GC_CARDS - first ? count : SB_GC_CARDS - first;
    memset(spacebound_gc_cards + first, 0, head);
    memset(spacebound_gc_cards, 0, count - head);
}

static size_t sb_gc_sweep(void) {
    size_t live = 0;
    memset(sb_gc_current, 0, sizeof(sb_gc_current));
    memset(sb_gc_partial, 0, sizeof(sb_gc_partial));
    sb_gc_free_chunks = NULL;
    sb_gc_chunk_t **link = &sb_gc_chunks;
    while (*link) {
        sb_gc_chunk_t *c = *link;
        size_t count = c->live;
        if (c->touched || !sb_gc_young) {
            size_t words = (c->ncells + 63) / 64;
            count = 0;
            for (size_t w = 0; w < words; w++) {
                uint64_t dead = c->used[w] & ~c->mark[w];
                if (dead && (c->kind == SB_GC_NATIVE || sb_gc_stress)) {
                    sb_gc_sweep_dead(c, w, dead);
                }
                c->used[w] = c->mark[w];
                count += (size_t)__builtin_popcountll(c->used[w]);
            }
            c->live = count;
            c->touched = 0;
        }
        if (c->kind == SB_GC_OBJECT && c->ncells) {
            sb_gc_clean_cards(sb_gc_data(c), c->ncells * c->cell);
        }
        live += count * c->cell;
        if (c->size_class < 0) {
            if (count == 0) {
                *link = c->next;
                sb_gc_map_set(c, c->mapped, NULL);
                munmap(c, c->mapped);
                continue;
            }
        } else if (count == 0) {
            c->next_free = sb_gc_free_chunks;
            sb_gc_free_chunks = c;
        } else if (count < c->ncells) {
            c->cursor = 0;
            c->next_free = sb_gc_partial[c->kind][c->size_class];
            sb_gc_partial[c->kind][c->size_class] = c;
        }
        link = &c->next;
    }
    return live;
}

// ---------------------------------------------------------------------------
// Threads and stopping the world.
// ---------------------------------------------------------------------------

// Save callee-saved registers, which can hold the only copy of a reference
// that an optimized caller keeps across the call.
#if defined(__aarch64__)
#define SB_GC_SPILL(out)                                                                           \
    __asm__ volatile("stp x19, x20, [%0]\n stp x21, x22, [%0, #16]\n stp x23, x24, [%0, #32]\n"    \
                     "stp x25, x26, [%0, #48]\n stp x27, x28, [%0, #64]\n str x29, [%0, #80]\n"    \
                     "stp d8, d9, [%0, #88]\n stp d10, d11, [%0, #104]\n"                          \
                     "stp d12, d13, [%0, #120]\n stp d14, d15, [%0, #136]\n"                       \
                     :                                                                             \
                     : "r"(out)                                                                    \
                     : "memory")
#elif defined(__x86_64__)
#define SB_GC_SPILL(out)                                                                           \
    __asm__ volatile("movq %%rbx, (%0)\n movq %%rbp, 8(%0)\n movq %%r12, 16(%0)\n"                 \
                     "movq %%r13, 24(%0)\n movq %%r14, 32(%0)\n movq %%r15, 40(%0)\n"              \
                     :                                                                             \
                     : "r"(out)                                                                    \
                     : "memory")
#else
#error "the garbage collector supports arm64 and x86_64 only"
#endif

// The caller holds sb_gc_world_mu. Frames below this one hold no roots.
__attribute__((noinline)) static void sb_gc_save_context(sb_gc_thread_t *t) {
    SB_GC_SPILL(t->registers);
    t->stack_top = __builtin_frame_address(0);
}

// Compiled code looks at the flag in loops and at the limit in calls.
static void sb_gc_ask_to_stop(int stop) {
    for (sb_gc_thread_t *t = sb_gc_threads; t; t = t->next) {
        if (t->stack_check) {
            atomic_store_explicit(t->stack_check, stop ? (const char *)UINTPTR_MAX : t->stack_limit, memory_order_relaxed);
        }
    }
    atomic_store(&spacebound_gc_stop, stop);
}

static void sb_gc_wait_for_world(void) {
    while (sb_gc_collecting) {
        pthread_cond_wait(&sb_gc_world_cv, &sb_gc_world_mu);
    }
}

static void sb_gc_set_stopped(sb_gc_thread_t *t, int stopped) {
    if (t->stopped != stopped) {
        t->stopped = stopped;
        sb_gc_running += stopped ? -1 : 1;
        pthread_cond_broadcast(&sb_gc_world_cv);
    }
}

// Stop here until the collection that asked for it is over.
__attribute__((noinline)) void spacebound_gc_poll(void) {
    sb_gc_thread_t *t = sb_gc_self;
    if (!t) {
        return;
    }
    pthread_mutex_lock(&sb_gc_world_mu);
    if (sb_gc_collecting) {
        sb_gc_save_context(t);
        t->frame = (uintptr_t)__builtin_frame_address(0);
        sb_gc_set_stopped(t, 1);
        sb_gc_wait_for_world();
        sb_gc_set_stopped(t, 0);
    }
    pthread_mutex_unlock(&sb_gc_world_mu);
}

static inline void sb_gc_check(void) {
    if (atomic_load_explicit(&spacebound_gc_stop, memory_order_relaxed)) {
        spacebound_gc_poll();
    }
}

__attribute__((noinline)) static void sb_gc_enter_safe(void) {
    sb_gc_thread_t *t = sb_gc_self;
    if (!t || t->safe_depth++ > 0) {
        return;
    }
    pthread_mutex_lock(&sb_gc_world_mu);
    sb_gc_save_context(t);
    // This function returns while the thread waits, but its caller doesn't.
    t->frame = *(uintptr_t *)__builtin_frame_address(0);
    sb_gc_set_stopped(t, 1);
    pthread_mutex_unlock(&sb_gc_world_mu);
}

// Preserves errno, which callers read after the blocking call.
__attribute__((noinline)) static void sb_gc_leave_safe(void) {
    sb_gc_thread_t *t = sb_gc_self;
    if (!t || --t->safe_depth > 0) {
        return;
    }
    int saved = errno;
    pthread_mutex_lock(&sb_gc_world_mu);
    sb_gc_wait_for_world();
    sb_gc_set_stopped(t, 0);
    pthread_mutex_unlock(&sb_gc_world_mu);
    errno = saved;
}

// A thread enters the list stopped, from its creator, so its Thread object
// is a root before the thread runs its first instruction.
static sb_gc_thread_t *sb_gc_add_thread(void *object) {
    sb_gc_thread_t *t = calloc(1, sizeof(sb_gc_thread_t));
    if (!t) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    t->object = object;
    t->stopped = 1;
    // Adding while a collection runs is impossible: the creator is running.
    pthread_mutex_lock(&sb_gc_world_mu);
    t->next = sb_gc_threads;
    sb_gc_threads = t;
    atomic_fetch_add(&sb_gc_multi, 1);
    pthread_mutex_unlock(&sb_gc_world_mu);
    return t;
}

static void sb_gc_add_thread_root(sb_gc_thread_t *t, void **address) {
    if (t->nroots == SB_GC_THREAD_ROOTS) {
        fprintf(stderr, "spacebound: too many thread-local roots\n");
        abort();
    }
    t->roots[t->nroots++] = address;
}

// First call on the new thread itself.
static void sb_gc_thread_begin(sb_gc_thread_t *t, void *stack_base) {
    sb_gc_self = t;
    pthread_mutex_lock(&sb_gc_world_mu);
    sb_gc_wait_for_world();
    t->stack_base = stack_base;
    sb_gc_cache_t *cache = sb_gc_idle_caches;
    if (cache) {
        sb_gc_idle_caches = cache->next_idle;
    } else {
        cache = calloc(1, sizeof(sb_gc_cache_t));
        if (!cache) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        cache->next = sb_gc_caches;
        sb_gc_caches = cache;
    }
    t->cache = sb_gc_own_cache = cache;
    sb_gc_set_stopped(t, 0);
    pthread_mutex_unlock(&sb_gc_world_mu);
}

// Last call on a finished thread, or by the creator when it never started.
static void sb_gc_remove_thread(sb_gc_thread_t *t) {
    pthread_mutex_lock(&sb_gc_world_mu);
    t->stack_base = NULL; // nothing left on this stack to scan
    sb_gc_set_stopped(t, 1);
    sb_gc_wait_for_world();
    if (t->cache) {
        t->cache->next_idle = sb_gc_idle_caches;
        sb_gc_idle_caches = t->cache;
    }
    if (sb_gc_self == t) {
        sb_gc_self = NULL;
        sb_gc_own_cache = NULL;
    }
    for (sb_gc_thread_t **link = &sb_gc_threads; *link; link = &(*link)->next) {
        if (*link == t) {
            *link = t->next;
            break;
        }
    }
    atomic_fetch_sub(&sb_gc_multi, 1);
    pthread_mutex_unlock(&sb_gc_world_mu);
    free(t);
}

static void sb_gc_mark_thread(sb_gc_thread_t *t) {
    sb_gc_mark_held((uintptr_t)t->object);
    for (int i = 0; i < t->nroots; i++) {
        sb_gc_mark_held((uintptr_t)*t->roots[i]);
    }
    if (t->stack_base) {
        sb_gc_mark_held_range(t->registers, t->registers + SB_GC_REGISTERS);
        sb_gc_mark_held_range(t->stack_top, t->stack_base);
    }
}

// Wait for every other thread. In stress mode a thread that never stops is
// a bug worth a loud failure, not a hang.
static void sb_gc_await_stop(void) {
    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    deadline.tv_sec += 20;
    while (sb_gc_running > 1) {
        if (!sb_gc_stress) {
            pthread_cond_wait(&sb_gc_world_cv, &sb_gc_world_mu);
        } else if (pthread_cond_timedwait(&sb_gc_world_cv, &sb_gc_world_mu, &deadline) == ETIMEDOUT
                   && sb_gc_running > 1) {
            fprintf(stderr, "spacebound: gc: %d thread(s) did not stop\n", sb_gc_running - 1);
            abort();
        }
    }
}

static void sb_gc_forget_marks(void) {
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        memset(c->mark, 0, (c->ncells + 63) / 64 * sizeof(uint64_t));
    }
}

static void sb_gc_mark_all(void) {
    for (sb_gc_thread_t *t = sb_gc_threads; t; t = t->next) {
        sb_gc_mark_thread(t);
    }
    sb_gc_mark_roots();
    if (sb_gc_young && !sb_gc_checking) {
        sb_gc_mark_from_old();
    }
    do {
        sb_gc_drain();
    } while (sb_gc_mark_weak());
}

// Mark again from nothing, and stop the program at the first object that the
// young collection would have freed by mistake.
static void sb_gc_check_young(void) {
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->ncells) {
            size_t bytes = (c->ncells + 63) / 64 * sizeof(uint64_t);
            c->checked = malloc(bytes);
            if (!c->checked) {
                fprintf(stderr, "spacebound: out of memory while collecting\n");
                exit(1);
            }
            memcpy(c->checked, c->mark, bytes);
        }
    }
    sb_gc_forget_marks();
    sb_gc_checking = 1;
    sb_gc_mark_all();
    sb_gc_checking = 0;
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->ncells) {
            memcpy(c->mark, c->checked, (c->ncells + 63) / 64 * sizeof(uint64_t));
            free(c->checked);
            c->checked = NULL;
        }
    }
}

__attribute__((noinline)) static void sb_gc_collect_some(void) {
    sb_gc_thread_t *self = sb_gc_self;
    if (!sb_gc_enabled || !self) {
        return;
    }
    pthread_mutex_lock(&sb_gc_world_mu);
    if (sb_gc_collecting) {
        // Another thread got here first; its collection serves this one too.
        pthread_mutex_unlock(&sb_gc_world_mu);
        spacebound_gc_poll();
        return;
    }
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    sb_gc_collecting = 1;
    sb_gc_ask_to_stop(1);
    sb_gc_save_context(self);
    sb_gc_await_stop();
    sb_gc_empty_caches();

    sb_gc_young = !atomic_exchange(&sb_gc_want_full, 0);
    if (!sb_gc_young) {
        sb_gc_forget_marks();
        atomic_store(&sb_gc_external, 0);
    }
    sb_gc_list_t held = sb_gc_held_before;
    sb_gc_held_before = sb_gc_held;
    sb_gc_held = held;
    sb_gc_held.count = 0;
    if (sb_gc_held_before.count) {
        qsort(sb_gc_held_before.items, sb_gc_held_before.count, sizeof(void *), sb_gc_compare);
    }
    sb_gc_mark_all();
    if (sb_gc_young && sb_gc_verify) {
        sb_gc_check_young();
    }
    sb_gc_clear_weak();
    size_t allocated = atomic_load(&sb_gc_since);
    sb_gc_live = sb_gc_sweep();
    atomic_store(&sb_gc_since, 0);
    if (!sb_gc_young) {
        sb_gc_old_limit = sb_gc_live + (sb_gc_live > sb_gc_min_threshold ? sb_gc_live : sb_gc_min_threshold);
    } else if (sb_gc_live + atomic_load(&sb_gc_external) > sb_gc_old_limit) {
        atomic_store(&sb_gc_want_full, 1); // the next one
    }
    sb_gc_cycles++;

    sb_gc_collecting = 0;
    sb_gc_ask_to_stop(0);
    pthread_cond_broadcast(&sb_gc_world_cv);
    if (sb_gc_log) {
        clock_gettime(CLOCK_MONOTONIC, &t1);
        fprintf(stderr, "spacebound: gc %zu: %s, %zu KB allocated, %zu KB live, %.2f ms\n", sb_gc_cycles,
                sb_gc_young ? "young" : "full", allocated >> 10, sb_gc_live >> 10,
                (double)(t1.tv_sec - t0.tv_sec) * 1e3 + (double)(t1.tv_nsec - t0.tv_nsec) / 1e6);
    }
    pthread_mutex_unlock(&sb_gc_world_mu);
}

// Free every unreachable object. A young collection that another thread
// started does not count.
static void sb_gc_collect(void) {
    if (!sb_gc_enabled || !sb_gc_self) {
        return;
    }
    atomic_store(&sb_gc_want_full, 1);
    do {
        sb_gc_collect_some();
    } while (atomic_load(&sb_gc_want_full));
}

// Stops the other threads for a moment, as a collection does. 0 if there is no
// collector to stop them.
static int sb_gc_pause_world(void) {
    if (!sb_gc_enabled || !sb_gc_self) {
        return 0;
    }
    pthread_mutex_lock(&sb_gc_world_mu);
    while (sb_gc_collecting) {
        pthread_mutex_unlock(&sb_gc_world_mu);
        spacebound_gc_poll();
        pthread_mutex_lock(&sb_gc_world_mu);
    }
    sb_gc_collecting = 1;
    sb_gc_ask_to_stop(1);
    sb_gc_await_stop();
    return 1;
}

static void sb_gc_resume_world(void) {
    sb_gc_collecting = 0;
    sb_gc_ask_to_stop(0);
    pthread_cond_broadcast(&sb_gc_world_cv);
    pthread_mutex_unlock(&sb_gc_world_mu);
}

// Count malloc memory owned by a heap object toward the next collection.
static void sb_gc_note_external(size_t bytes) {
    atomic_fetch_add_explicit(&sb_gc_since, bytes, memory_order_relaxed);
    atomic_fetch_add_explicit(&sb_gc_external, bytes, memory_order_relaxed);
}

// What sb_gc_alloc does when the thread has no run of the right cells left.
__attribute__((noinline)) static void *sb_gc_alloc_slow(size_t size, int kind) {
    sb_gc_check();
    if (sb_gc_enabled) {
        if (sb_gc_stress && __atomic_add_fetch(&sb_gc_stress_count, 1, __ATOMIC_RELAXED) % sb_gc_stress == 0) {
            if (sb_gc_cycles % 8 == 7) {
                sb_gc_collect();
            } else {
                sb_gc_collect_some();
            }
        } else if (atomic_load_explicit(&sb_gc_since, memory_order_relaxed) >= sb_gc_threshold) {
            sb_gc_collect_some();
        }
    }
    if (size == 0) {
        size = 1;
    }
    sb_gc_cache_t *cache = sb_gc_own_cache;
    void *p = NULL;
    for (int attempt = 0; attempt < 2 && !p; attempt++) {
        if (attempt > 0) {
            sb_gc_collect();
        }
        if (size <= SB_GC_SMALL_MAX && cache) {
            p = sb_gc_alloc_small(cache, size, kind);
            continue;
        }
        pthread_mutex_lock(&sb_gc_heap_mu);
        if (size <= SB_GC_SMALL_MAX) {
            if (!sb_gc_classes[SB_GC_SMALL_MAX / SB_GC_MIN_CELL]) {
                sb_gc_fill_classes(); // before sb_gc_start
            }
            p = sb_gc_alloc_small(&sb_gc_shared_cache, size, kind);
        } else {
            p = sb_gc_alloc_large(size, kind);
            atomic_fetch_add_explicit(&sb_gc_since, size, memory_order_relaxed);
        }
        pthread_mutex_unlock(&sb_gc_heap_mu);
    }
    return p;
}

// Zeroed memory of `kind`, or NULL when the system is out of memory. Does not
// poll while the thread has a run: that is at most 64 allocations.
static inline void *sb_gc_alloc(size_t size, int kind) {
    sb_gc_cache_t *cache = sb_gc_own_cache;
    if (cache && size <= SB_GC_SMALL_MAX) {
        int k = sb_gc_class_for(size);
        sb_gc_run_t *run = &cache->runs[kind][k];
        char *p = run->next;
        if (p != run->end) {
            run->next = p + sb_gc_sizes[k];
            return p;
        }
    }
    return sb_gc_alloc_slow(size, kind);
}

// SPACEBOUND_GC=0 turns collection off, SPACEBOUND_GC_LOG=1 reports each one,
// SPACEBOUND_GC_STRESS=N collects every N allocations, and
// SPACEBOUND_GC_VERIFY=1 checks each young collection.
static void sb_gc_start(void *stack_base) {
    const char *off = getenv("SPACEBOUND_GC");
    const char *log = getenv("SPACEBOUND_GC_LOG");
    const char *stress = getenv("SPACEBOUND_GC_STRESS");
    sb_gc_log = log && strcmp(log, "0") != 0;
    sb_gc_stress = stress ? strtol(stress, NULL, 10) : 0;
    if (sb_gc_stress < 0) {
        sb_gc_stress = 0;
    }
    const char *verify = getenv("SPACEBOUND_GC_VERIFY");
    sb_gc_verify = verify && strcmp(verify, "0") != 0;
    sb_gc_enabled = !(off && strcmp(off, "0") == 0);
    sb_gc_fill_classes();
    if (!sb_gc_self) {
        sb_gc_thread_begin(sb_gc_add_thread(NULL), stack_base);
    }
}

#endif
