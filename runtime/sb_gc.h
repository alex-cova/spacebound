// Spacebound garbage collector core: a stop-the-world, generational,
// mark-sweep-compact heap. Young and full collections mark and sweep; a
// collection may move survivors from sparse chunks and correct references.
// Included once by spacebound_runtime.c, and by the unit test in
// Tests/RuntimeTests, so it depends on nothing but POSIX.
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
// Generations. The mark bit is also the age: what a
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
// Moving. After marking, the survivors of chunks that are nearly empty go to
// free cells of other chunks, and those chunks are free as a whole. References
// are of two kinds:
//   - sb_gc_visit takes the address of one. The collector can change it;
//   - sb_gc_mark takes a word that may be one. Its object is pinned: it stays
//     where it is in this collection.
// Objects of the kinds NATIVE, REFS and STRUCT never move, nor do large ones,
// nor any that sb_gc_stay was called for. A place that holds a reference to a
// heap object and that the hooks visit in neither way will be wrong after a
// collection, even if something else keeps the object alive.
//
// Stacks and registers are scanned conservatively, interior pointers
// included, so C locals and compiled frames need no registration, and what
// they point to is pinned. Memory from malloc is never scanned.
#ifndef SB_GC_H
#define SB_GC_H

#include "internal/gc.h"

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
#include <unistd.h>

#ifndef MAP_ANONYMOUS
#define MAP_ANONYMOUS MAP_ANON
#endif

#define SB_GC_CHUNK_SHIFT 18
#define SB_GC_CHUNK_SIZE ((size_t)1 << SB_GC_CHUNK_SHIFT)
#define SB_GC_HEADER_SIZE 8192
#define SB_GC_SMALL_MAX 32768
#define SB_GC_MIN_CELL 16 // the bitmaps have a bit for each 16 bytes
#define SB_GC_CLASS_STEP 8 // sizes map to classes in steps of 8 bytes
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
    int leaving; // its objects are moving out
    int pinned; // has pin bits to clear before the next collection
    int dirty; // a young collection found a dirty card of it
    uint64_t used[SB_GC_WORDS];
    uint64_t mark[SB_GC_WORDS]; // reached, now or in an earlier collection
    uint64_t pin[SB_GC_WORDS]; // must not move in this collection
    uint64_t stay[SB_GC_WORDS]; // must never move
    uint64_t *checked; // the marks of a young collection while a full one checks it
} sb_gc_chunk_t;

_Static_assert(sizeof(sb_gc_chunk_t) <= SB_GC_HEADER_SIZE, "chunk header must fit");

// A run of cells that a thread hands out next. They are zeroed, and their
// `used` bits are set. Runs never cross a word of `used`.
typedef struct {
    char *next;
    char *end;
} sb_gc_run_t;
_Static_assert(sizeof(sb_gc_run_t) == 16, "compiled code has this size");

// Where compiled code finds the calling thread's runs, if the including file
// has compiled code.
#ifndef SB_GC_PUBLISH_RUNS
#define SB_GC_PUBLISH_RUNS(runs) ((void)(runs))
#endif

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
#define SB_GC_MIN_GAIN 8 // move objects only if this many chunks become free
#define SB_GC_NEAR 64 // a word this close to an object pins it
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
    const char *stack_end; // lowest address of the stack; NULL if unknown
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
static void sb_gc_pin_keys(void); // sb_gc_pin the live objects whose address is a key
static void sb_gc_visit_weak(void); // sb_gc_visit what the weak tables hold
static void sb_gc_release(void *obj); // free native resources of a dead NATIVE object
static void sb_gc_forget_young(void); // after a collection: no table entry is new any more

// Read by compiled code at loop back edges. Nonzero asks threads to stop.
_Atomic int spacebound_gc_stop = 0;

// The cards of internal/gc.h. Allocated on first use (mmap/calloc gives lazy
// zero pages), not carried as 2 MiB of zero-fill in every executable.
unsigned char *spacebound_gc_cards = NULL;
unsigned char sb_gc_card_sink; // where marks go before there are cards

static sb_gc_chunk_t ***sb_gc_map;
static void *sb_gc_lazy_table(void *slot, size_t bytes) {
    void **cell = (void **)slot;
    void *value = __atomic_load_n(cell, __ATOMIC_ACQUIRE);
    if (value) return value;
    void *fresh = calloc(1, bytes);
    if (!fresh) {
        fprintf(stderr, "spacebound: out of memory for a runtime table\n");
        exit(1);
    }
    void *expected = NULL;
    if (!__atomic_compare_exchange_n(cell, &expected, fresh, 0, __ATOMIC_RELEASE, __ATOMIC_ACQUIRE)) {
        free(fresh);
        value = expected;
    } else {
        value = fresh;
    }
    return value;
}
#define SB_GC_LAZY_TABLE(var, count) ((__typeof__(var))sb_gc_lazy_table((void *)&(var), (size_t)(count) * sizeof(*(var))))
static sb_gc_chunk_t *sb_gc_chunks = NULL;
static sb_gc_chunk_t *sb_gc_free_chunks = NULL;

// 24, 40 and 56 fit objects of 3, 5 and 7 words, which are common: two
// references, or a HashMap node. Cells are 8-byte aligned, not 16.
static const uint16_t sb_gc_sizes[] = {
    16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 208, 224, 240, 256, 288, 320, 352, 384,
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
// Registered threads that are not stopped. Atomic, like sb_gc_collecting,
// for the safe regions that don't take the lock; see docs/gc-synchronization.md.
static _Atomic int sb_gc_running = 0;
static _Atomic int sb_gc_multi = 0; // registered threads; heap lock needed above 1
static _Thread_local sb_gc_thread_t *sb_gc_self = NULL;

static int sb_gc_enabled = 0;
static _Atomic int sb_gc_collecting = 0;
static int sb_gc_log = 0;
// SPACEBOUND_GC_FAST_SAFE=1, experimental: sb_gc_enter_safe and
// sb_gc_leave_safe take the lock only while the world is being stopped. Set
// before there is a second thread, and not changed then.
static int sb_gc_fast_safe = 0;
// A test makes threads stall between the two steps of a transition, where a
// wrong order would let a collection and a thread miss each other.
#ifndef SB_GC_RACE
#define SB_GC_RACE() ((void)0)
#endif
static long sb_gc_stress = 0; // collect every N allocations; poisons freed cells
static long sb_gc_stress_count = 0;
static size_t sb_gc_min_threshold = (size_t)32 << 20;
static _Atomic size_t sb_gc_threshold = (size_t)32 << 20; // allocate this much between two
// The threshold grows with the heap: this many percent of what survived, at
// least sb_gc_min_threshold. A young collection costs more for a larger heap
// whatever survives it, so a fixed threshold spends more and more time
// collecting as the live set grows. SPACEBOUND_GC_PERCENT sets it.
static size_t sb_gc_percent = 50;
// Bytes given to threads since the last collection, used by them or not.
static _Atomic size_t sb_gc_since = 0;
static size_t sb_gc_live = 0; // bytes that survived the last collection
static size_t sb_gc_old_limit = (size_t)32 << 20; // a full collection comes when more than this is live
static _Atomic size_t sb_gc_external = 0; // malloc memory noted since the last full one
static _Atomic int sb_gc_want_full = 0;
static size_t sb_gc_max_heap = 0; // SPACEBOUND_MAX_HEAP; 0 is unlimited
static _Thread_local int sb_gc_limit_bypass = 0; // true while raising an OOM
static int sb_gc_young = 0; // the running collection is a young one
static int sb_gc_verify = 0; // check each young collection against a full one
static int sb_gc_checking = 0; // that check is running
static _Thread_local void *sb_gc_scanning = NULL; // for the message of the check
static size_t sb_gc_cycles = 0;
static int sb_gc_moves = 1; // move survivors at all
static int sb_gc_updating = 0; // references follow the objects that moved
static int sb_gc_update_check = 0; // a reference that has to follow one is a bug
// A young collection notes the places that its roots and old objects showed
// it, and that refer to objects which can move: those of chunks without old
// objects. After moving, those places and the objects it marked are all
// that can refer to an object that moved.
static int sb_gc_remembering = 0;
static size_t sb_gc_moved = 0; // objects that the last collection moved

// SPACEBOUND_GC_LOG=2 also reports where each collection spent its time.
enum {
    SB_GC_PHASE_STOP, // stopping the other threads, emptying their caches
    SB_GC_PHASE_PIN, // clearing the pin bitmaps
    SB_GC_PHASE_ROOTS, // thread stacks and registers, process roots, held objects
    SB_GC_PHASE_CARDS, // old objects under dirty cards (young only)
    SB_GC_PHASE_RESCAN, // every old REFS/STRUCT/NATIVE object (young only)
    SB_GC_PHASE_DRAIN, // scanning the gray objects and weak-table values
    SB_GC_PHASE_WEAK, // clearing weak references and tables, finalizers
    SB_GC_PHASE_MOVE, // pinning keys, choosing chunks, copying
    SB_GC_PHASE_UPDATE, // correcting references to the objects that moved
    SB_GC_PHASE_SWEEP,
    SB_GC_PHASES
};
static const char *const sb_gc_phase_names[SB_GC_PHASES] = {
    "stop", "pin", "roots", "cards", "rescan", "drain", "weak", "move", "update", "sweep"};
static uint64_t sb_gc_phase_ns[SB_GC_PHASES];

static inline uint64_t sb_gc_clock_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000u + (uint64_t)ts.tv_nsec;
}

// Whether to time a phase now: not the verifying mark, and not the second
// pass of sb_gc_mark_places, which counts as update.
static inline int sb_gc_timing(void) {
    return sb_gc_log > 1 && !sb_gc_checking && !sb_gc_updating;
}

static inline uint64_t sb_gc_phase_begin(void) {
    return sb_gc_timing() ? sb_gc_clock_ns() : 0;
}

static inline void sb_gc_phase_end(int phase, uint64_t start) {
    if (start) {
        sb_gc_phase_ns[phase] += sb_gc_clock_ns() - start;
    }
}

// Whether the hooks may look at only the entries of their tables that are new
// since the last collection. Old entries refer to old objects, which a young
// collection neither frees nor moves. The checks of SPACEBOUND_GC_VERIFY look
// at everything.
static inline int sb_gc_young_tables(void) {
    return sb_gc_young && !sb_gc_checking && !sb_gc_update_check;
}

static inline size_t sb_gc_used_bytes(void) {
    return sb_gc_live + atomic_load_explicit(&sb_gc_since, memory_order_relaxed);
}

static inline int sb_gc_over_heap_limit(void) {
    return sb_gc_max_heap != 0 && sb_gc_used_bytes() > sb_gc_max_heap;
}

static size_t sb_gc_parse_size(const char *text) {
    if (!text || !*text) {
        return 0;
    }
    errno = 0;
    char *end = NULL;
    unsigned long long value = strtoull(text, &end, 10);
    if (errno != 0 || end == text || value == 0) {
        return 0;
    }
    size_t unit = 1;
    if (*end == 'k' || *end == 'K') {
        unit = (size_t)1 << 10;
        end++;
    } else if (*end == 'm' || *end == 'M') {
        unit = (size_t)1 << 20;
        end++;
    } else if (*end == 'g' || *end == 'G') {
        unit = (size_t)1 << 30;
        end++;
    }
    if (*end == 'b' || *end == 'B') {
        end++;
    }
    if (*end != '\0' || value > (unsigned long long)(SIZE_MAX / unit)) {
        return 0;
    }
    return (size_t)value * unit;
}

typedef struct {
    void **items;
    size_t count;
    size_t capacity;
} sb_gc_list_t;

static sb_gc_list_t sb_gc_gray; // objects marked but not yet scanned
static sb_gc_list_t sb_gc_scanned; // objects a young collection marked and scanned
// During a parallel mark, each worker appends newly marked objects to its own
// list; serial phases leave these NULL and use the global lists.
static _Thread_local sb_gc_list_t *sb_gc_local_gray = NULL;
static _Thread_local sb_gc_list_t *sb_gc_local_scanned = NULL;
// Objects that stacks and registers point to: in this collection, and in the
// last one.
static sb_gc_list_t sb_gc_held;
static sb_gc_list_t sb_gc_held_before;
static sb_gc_list_t sb_gc_remembered; // places, while sb_gc_remembering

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
    sb_gc_chunk_t **leaf = SB_GC_LAZY_TABLE(sb_gc_map, SB_GC_MAP_LEVEL)[page >> SB_GC_MAP_BITS];
    return leaf ? leaf[page & (SB_GC_MAP_LEVEL - 1)] : NULL;
}

static int sb_gc_map_set(void *start, size_t bytes, sb_gc_chunk_t *value) {
    size_t first = (uintptr_t)start >> SB_GC_CHUNK_SHIFT;
    size_t last = ((uintptr_t)start + bytes - 1) >> SB_GC_CHUNK_SHIFT;
    if (((uintptr_t)start + bytes - 1) >> SB_GC_ADDRESS_BITS) {
        return 0;
    }
    for (size_t page = first; page <= last; page++) {
        sb_gc_chunk_t ***slot = &SB_GC_LAZY_TABLE(sb_gc_map, SB_GC_MAP_LEVEL)[page >> SB_GC_MAP_BITS];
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

#ifdef SB_GC_TESTING
// A unit test can make mapping fail once this many bytes are mapped. Unmapped
// large objects are not subtracted.
static size_t sb_gc_test_map_limit = 0;
static size_t sb_gc_test_mapped = 0;
#endif

// Zeroed memory aligned to the chunk size, or NULL.
static void *sb_gc_map_aligned(size_t bytes) {
    size_t span = bytes + SB_GC_CHUNK_SIZE;
#ifdef SB_GC_TESTING
    if (sb_gc_test_map_limit && sb_gc_test_mapped + bytes > sb_gc_test_map_limit) {
        return NULL;
    }
    sb_gc_test_mapped += bytes;
#endif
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
    memset(c->stay, 0, sizeof(c->stay));
    return c;
}

static uint8_t sb_gc_classes[SB_GC_SMALL_MAX / SB_GC_CLASS_STEP + 1];

static void sb_gc_fill_classes(void) {
    int k = 0;
    for (size_t i = 0; i <= SB_GC_SMALL_MAX / SB_GC_CLASS_STEP; i++) {
        while (sb_gc_sizes[k] < i * SB_GC_CLASS_STEP) {
            k++;
        }
        sb_gc_classes[i] = (uint8_t)k;
    }
}

static inline int sb_gc_class_for(size_t size) {
    return sb_gc_classes[(size + SB_GC_CLASS_STEP - 1) / SB_GC_CLASS_STEP];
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

// No memory where an OutOfMemoryError cannot be thrown, as in a collection.
// Ends the process the way HotSpot's -XX:+ExitOnOutOfMemoryError does.
__attribute__((noreturn, cold)) static void sb_gc_out_of_memory(const char *where) {
    if (where) {
        fprintf(stderr, "spacebound: out of memory %s\n", where);
    }
    fprintf(stderr, "Terminating due to java.lang.OutOfMemoryError: Java heap space\n");
    exit(3);
}

static void sb_gc_append(sb_gc_list_t *list, void *obj) {
    if (list->count == list->capacity) {
        size_t capacity = list->capacity ? list->capacity * 2 : 4096;
        void **grown = realloc(list->items, capacity * sizeof(void *));
        if (!grown) {
            sb_gc_out_of_memory("while collecting");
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

// Compiled code puts an object that never leaves its method on the stack. The
// heap must not refer to one, nor to where one was. A thread whose stack
// bounds are unknown is checked for the 512 KiB below its base.
__attribute__((noinline)) static void sb_gc_check_outside(void *obj) {
    for (sb_gc_thread_t *t = sb_gc_threads; t; t = t->next) {
        if (!t->stack_base) {
            continue;
        }
        const char *end = t->stack_end ? t->stack_end : t->stack_base - (512 << 10);
        if ((char *)obj < t->stack_base && (const char *)obj >= end) {
            fprintf(stderr, "spacebound: gc: %s refers to %p, which is on the stack of a thread\n",
                    sb_gc_scanning ? sb_gc_name(sb_gc_scanning) : "a root", obj);
            abort();
        }
    }
}

static inline void sb_gc_mark_cell(sb_gc_chunk_t *c, size_t i, void *obj) {
    uint64_t bit = (uint64_t)1 << (i & 63);
    uint64_t was = __atomic_fetch_or(&c->mark[i / 64], bit, __ATOMIC_ACQ_REL);
    if (was & bit) {
        return;
    }
    if (__builtin_expect(sb_gc_checking, 0) && !(c->checked[i / 64] & bit)) {
        sb_gc_missed(obj);
    }
    if (c->kind != SB_GC_ATOMIC) {
        sb_gc_append(sb_gc_local_gray ? sb_gc_local_gray : &sb_gc_gray, obj);
    }
}

static inline void sb_gc_pin_cell(sb_gc_chunk_t *c, size_t i) {
    uint64_t bit = (uint64_t)1 << (i & 63);
    if (!(__atomic_load_n(&c->pin[i / 64], __ATOMIC_RELAXED) & bit)) {
        __atomic_fetch_or(&c->pin[i / 64], bit, __ATOMIC_RELAXED);
    }
    // Parallel markers pin cells of REFS objects too; the flag only goes 0 -> 1
    // while marking, so a relaxed store is enough.
    if (!__atomic_load_n(&c->pinned, __ATOMIC_RELAXED)) {
        __atomic_store_n(&c->pinned, 1, __ATOMIC_RELAXED);
    }
}

static void sb_gc_pin(void *obj) {
    sb_gc_chunk_t *c;
    size_t i;
    if (sb_gc_find((uintptr_t)obj, &c, &i)) {
        sb_gc_pin_cell(c, i);
    }
}

// The object will never move again. Any thread can call this while it runs.
static void sb_gc_stay(void *obj) {
    sb_gc_chunk_t *c = sb_gc_chunk_of((uintptr_t)obj);
    if (c && c->size_class >= 0) {
        size_t i = ((uintptr_t)obj - (uintptr_t)sb_gc_data(c)) / c->cell;
        uint64_t bit = (uint64_t)1 << (i & 63);
        if (!(__atomic_load_n(&c->stay[i / 64], __ATOMIC_RELAXED) & bit)) {
            __atomic_fetch_or(&c->stay[i / 64], bit, __ATOMIC_RELAXED);
        }
    }
}

// Mark the object `word` points into, if it points into one, and pin it.
static inline void sb_gc_mark(uintptr_t word) {
    if (sb_gc_updating) {
        return;
    }
    sb_gc_chunk_t *c;
    size_t i;
    void *obj = sb_gc_find(word, &c, &i);
    if (obj) {
        sb_gc_pin_cell(c, i);
        sb_gc_mark_cell(c, i, obj);
    }
}

// Where an object is now. The first word of its old cell says so.
static inline void *sb_gc_forward(void *obj) {
    sb_gc_chunk_t *c = sb_gc_chunk_of((uintptr_t)obj);
    if (!c || !c->leaving) {
        return obj;
    }
    size_t i = ((uintptr_t)obj - (uintptr_t)sb_gc_data(c)) / c->cell;
    return (c->pin[i / 64] | c->stay[i / 64]) >> (i & 63) & 1 ? obj : *(void **)obj;
}

// A place still referred to where an object was, after the young update.
__attribute__((noinline)) static void sb_gc_stale(void *place, void *obj) {
    fprintf(stderr, "spacebound: gc: the young update missed a reference at %p to %s at %p, which moved", place,
            sb_gc_name(*(void **)obj), obj);
    if (sb_gc_scanning) {
        fprintf(stderr, ", in %s at %p", sb_gc_name(sb_gc_scanning), sb_gc_scanning);
    }
    fprintf(stderr, "\n");
    abort();
}

// Only the serial passes of sb_gc_mark_places remember (sb_gc_mark_all), so
// the list needs no lock; a parallel marker never gets here.
__attribute__((noinline)) static void sb_gc_note_place(void *place) {
    if (__builtin_expect(sb_gc_local_gray != NULL, 0)) {
        fprintf(stderr, "spacebound: gc: a parallel marker noted a place\n");
        abort();
    }
    sb_gc_append(&sb_gc_remembered, place);
}

// A place that holds a reference which the scan hooks skip while marking,
// such as the referent of a weak reference. Notes it like sb_gc_visit does.
static inline void sb_gc_remember(void *place) {
    void *obj = *(void **)place;
    sb_gc_chunk_t *c;
    size_t i;
    if (sb_gc_remembering && obj && sb_gc_find((uintptr_t)obj, &c, &i) && c->live == 0) {
        sb_gc_note_place(place);
    }
}

// The same for a place that holds a reference and nothing else. After objects
// moved, this corrects it.
static inline void sb_gc_visit(void *place) {
    void *obj = *(void **)place;
    if (!obj) {
        return;
    }
    if (sb_gc_updating) {
        void *now = sb_gc_forward(obj);
        if (now != obj) {
            if (__builtin_expect(sb_gc_update_check, 0)) {
                sb_gc_stale(place, obj);
            }
            *(void **)place = now;
        }
        return;
    }
    sb_gc_chunk_t *c;
    size_t i;
    void *start = sb_gc_find((uintptr_t)obj, &c, &i);
    if (start) {
        if (__builtin_expect(sb_gc_remembering, 0) && c->live == 0) {
            sb_gc_note_place(place);
        }
        sb_gc_mark_cell(c, i, start);
    } else if (__builtin_expect(sb_gc_checking, 0)) {
        sb_gc_check_outside(obj);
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
    if (sb_gc_updating) {
        return;
    }
    sb_gc_chunk_t *c = sb_gc_chunk_of(word);
    size_t i;
    if (!c) {
        return;
    }
    // Optimized code can keep just an address near an object, such as that of
    // the end of an array.
    for (int side = -1; side <= 1; side += 2) {
        size_t near = word - (uintptr_t)sb_gc_data(c) + (size_t)(side * SB_GC_NEAR);
        if (near < c->ncells * c->cell) {
            sb_gc_pin_cell(c, near / c->cell);
        }
    }
    void *obj = sb_gc_find(word, &c, &i);
    if (!obj) {
        return;
    }
    sb_gc_pin_cell(c, i);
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
    return (int)((__atomic_load_n(&c->mark[i / 64], __ATOMIC_ACQUIRE) >> (i & 63)) & 1);
}

__attribute__((no_sanitize("address"))) static void sb_gc_mark_range(const void *from, const void *to) {
    uintptr_t p = ((uintptr_t)from + sizeof(void *) - 1) & ~(uintptr_t)(sizeof(void *) - 1);
    for (; p + sizeof(void *) <= (uintptr_t)to; p += sizeof(void *)) {
        sb_gc_mark(*(const uintptr_t *)p);
    }
}

// The same for places that all hold a reference and nothing else.
static void sb_gc_visit_range(const void *from, const void *to) {
    uintptr_t p = ((uintptr_t)from + sizeof(void *) - 1) & ~(uintptr_t)(sizeof(void *) - 1);
    for (; p + sizeof(void *) <= (uintptr_t)to; p += sizeof(void *)) {
        sb_gc_visit((void *)p);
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

static int sb_gc_worker_count = 1;
// A drain that starts with fewer gray objects stays on the collecting thread.
// SPACEBOUND_GC_PARALLEL_MIN lowers it, so that tests mark small heaps in
// parallel too.
static size_t sb_gc_parallel_min = 512;
static int sb_gc_markers = 1; // the most threads that marked at once in this collection

typedef struct sb_gc_parallel_worker sb_gc_parallel_worker_t;

typedef struct {
    pthread_mutex_t mu;
    pthread_cond_t cv;
    int total;
    int arrived;
    int generation;
    void **items;
    size_t count;
    size_t capacity;
    _Atomic size_t index;
    sb_gc_parallel_worker_t *workers;
    int start;
} sb_gc_parallel_round_t;

struct sb_gc_parallel_worker {
    int index;
    sb_gc_parallel_round_t *round;
    sb_gc_list_t gray;
    sb_gc_list_t scanned;
};

static void sb_gc_parallel_barrier(sb_gc_parallel_round_t *round) {
    pthread_mutex_lock(&round->mu);
    int generation = round->generation;
    if (++round->arrived == round->total) {
        round->arrived = 0;
        round->generation++;
        pthread_cond_broadcast(&round->cv);
    } else {
        while (round->generation == generation) {
            pthread_cond_wait(&round->cv, &round->mu);
        }
    }
    pthread_mutex_unlock(&round->mu);
}

static void *sb_gc_parallel_work(void *argument) {
    sb_gc_parallel_worker_t *worker = argument;
    sb_gc_parallel_round_t *round = worker->round;
    pthread_mutex_lock(&round->mu);
    while (!round->start) pthread_cond_wait(&round->cv, &round->mu);
    pthread_mutex_unlock(&round->mu);
    sb_gc_local_gray = &worker->gray;
    sb_gc_local_scanned = &worker->scanned;
    for (;;) {
        size_t at;
        while ((at = atomic_fetch_add_explicit(&round->index, 1, memory_order_relaxed)) < round->count) {
            void *obj = round->items[at];
            if (sb_gc_moves && sb_gc_young && !sb_gc_checking) {
                sb_gc_append(&worker->scanned, obj);
            }
            sb_gc_scan(obj, sb_gc_chunk_of((uintptr_t)obj));
        }
        sb_gc_parallel_barrier(round);
        if (worker->index == 0) {
            size_t total = 0;
            for (int i = 0; i < round->total; i++) total += round->workers[i].gray.count;
            if (total > round->capacity) {
                size_t capacity = round->capacity ? round->capacity : 1024;
                while (capacity < total) capacity *= 2;
                void **grown = realloc(round->items, capacity * sizeof(void *));
                if (!grown) {
                    sb_gc_out_of_memory("while collecting");
                }
                round->items = grown;
                round->capacity = capacity;
            }
            size_t at2 = 0;
            for (int i = 0; i < round->total; i++) {
                sb_gc_list_t *list = &round->workers[i].gray;
                if (list->count) {
                    memcpy(round->items + at2, list->items, list->count * sizeof(void *));
                    at2 += list->count;
                    list->count = 0;
                }
            }
            round->count = total;
            atomic_store_explicit(&round->index, 0, memory_order_relaxed);
        }
        sb_gc_parallel_barrier(round);
        if (round->count == 0) {
            break;
        }
    }
    sb_gc_local_gray = NULL;
    sb_gc_local_scanned = NULL;
    return NULL;
}

static int sb_gc_drain_parallel(void) {
    int count = sb_gc_worker_count;
    if (count < 2 || sb_gc_gray.count == 0 || sb_gc_gray.count < sb_gc_parallel_min || !sb_gc_enabled) return 0;
    if (count > 16) count = 16;
    sb_gc_parallel_worker_t *workers = calloc((size_t)count, sizeof(*workers));
    pthread_t *threads = calloc((size_t)count - 1, sizeof(*threads));
    if (!workers || !threads) {
        free(workers);
        free(threads);
        return 0;
    }
    sb_gc_parallel_round_t round;
    memset(&round, 0, sizeof(round));
    pthread_mutex_init(&round.mu, NULL);
    pthread_cond_init(&round.cv, NULL);
    round.total = count;
    round.workers = workers;
    round.capacity = sb_gc_gray.count;
    round.items = malloc(round.capacity * sizeof(void *));
    if (!round.items) {
        pthread_mutex_destroy(&round.mu);
        pthread_cond_destroy(&round.cv);
        free(workers);
        free(threads);
        return 0;
    }
    memcpy(round.items, sb_gc_gray.items, sb_gc_gray.count * sizeof(void *));
    round.count = sb_gc_gray.count;
    sb_gc_gray.count = 0;
    atomic_store_explicit(&round.index, 0, memory_order_relaxed);
    for (int i = 0; i < count; i++) {
        workers[i].index = i;
        workers[i].round = &round;
    }
    int started = 0;
    for (int i = 1; i < count; i++) {
        if (pthread_create(&threads[i - 1], NULL, sb_gc_parallel_work, &workers[i]) != 0) {
            break;
        }
        started++;
    }
    round.total = started + 1;
    if (round.total > sb_gc_markers) {
        sb_gc_markers = round.total;
    }
    pthread_mutex_lock(&round.mu);
    round.start = 1;
    pthread_cond_broadcast(&round.cv);
    pthread_mutex_unlock(&round.mu);
    sb_gc_parallel_work(&workers[0]);
    for (int i = 0; i < started; i++) pthread_join(threads[i], NULL);
    // Merge per-worker scanned lists (young moving collections).
    size_t total_scanned = 0;
    for (int i = 0; i < round.total; i++) total_scanned += workers[i].scanned.count;
    if (total_scanned) {
        size_t capacity = sb_gc_scanned.capacity ? sb_gc_scanned.capacity : 4096;
        while (capacity < sb_gc_scanned.count + total_scanned) capacity *= 2;
        if (capacity > sb_gc_scanned.capacity) {
            void **grown = realloc(sb_gc_scanned.items, capacity * sizeof(void *));
            if (!grown) {
                sb_gc_out_of_memory("while collecting");
            }
            sb_gc_scanned.items = grown;
            sb_gc_scanned.capacity = capacity;
        }
        for (int i = 0; i < round.total; i++) {
            if (workers[i].scanned.count) {
                memcpy(sb_gc_scanned.items + sb_gc_scanned.count, workers[i].scanned.items,
                    workers[i].scanned.count * sizeof(void *));
                sb_gc_scanned.count += workers[i].scanned.count;
            }
        }
    }
    free(round.items);
    for (int i = 0; i < round.total; i++) {
        free(workers[i].gray.items);
        free(workers[i].scanned.items);
    }
    pthread_mutex_destroy(&round.mu);
    pthread_cond_destroy(&round.cv);
    free(workers);
    free(threads);
    return 1;
}

static void sb_gc_drain(void) {
    if (sb_gc_drain_parallel()) return;
    while (sb_gc_gray.count > 0) {
        void *obj = sb_gc_gray.items[--sb_gc_gray.count];
        if (sb_gc_moves && sb_gc_young && !sb_gc_checking) {
            sb_gc_append(&sb_gc_scanned, obj);
        }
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
        c->dirty = 1; // so that the sweep cleans its cards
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
    uint64_t t = sb_gc_phase_begin();
    for (size_t i = 0; i < sb_gc_held_before.count; i++) {
        void *obj = sb_gc_held_before.items[i];
        if (!sb_gc_updating && (i == 0 || obj != sb_gc_held_before.items[i - 1])) {
            sb_gc_append(&sb_gc_gray, obj);
        }
    }
    sb_gc_phase_end(SB_GC_PHASE_ROOTS, t);
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->live == 0 || c->kind == SB_GC_ATOMIC) {
            continue;
        }
        t = sb_gc_phase_begin();
        if (c->kind == SB_GC_OBJECT) {
            sb_gc_scan_cards(c);
            sb_gc_phase_end(SB_GC_PHASE_CARDS, t);
            continue;
        }
        size_t words = (c->ncells + 63) / 64;
        for (size_t w = 0; w < words; w++) {
            for (uint64_t old = c->mark[w]; old; old &= old - 1) {
                size_t i = w * 64 + (size_t)__builtin_ctzll(old);
                sb_gc_scan(sb_gc_data(c) + i * c->cell, c);
            }
        }
        sb_gc_phase_end(SB_GC_PHASE_RESCAN, t);
    }
}

// ---------------------------------------------------------------------------
// Moving.
// ---------------------------------------------------------------------------

static void sb_gc_mark_places(void);

// Whether all of a chunk's live objects can move, and they are few. A chunk
// that keeps one of them is not free, so moving the others would gain little.
// Stress mode moves them all the same, to find places that don't follow. A
// young collection doesn't know all the places that refer to an old object.
static int sb_gc_can_leave(sb_gc_chunk_t *c, size_t *live) {
    if (c->size_class < 0 || c->ncells == 0 || (c->kind != SB_GC_OBJECT && c->kind != SB_GC_ATOMIC)
        || (sb_gc_young && c->live)) {
        return 0;
    }
    size_t words = (c->ncells + 63) / 64;
    size_t count = 0;
    for (size_t w = 0; w < words; w++) {
        uint64_t kept = c->mark[w] & (c->pin[w] | c->stay[w]);
        if (kept && !sb_gc_stress) {
            return 0;
        }
        count += (size_t)__builtin_popcountll(c->mark[w] & ~kept);
    }
    *live = count;
    return count > 0 && (sb_gc_stress || count * 4 <= c->ncells);
}

typedef struct {
    sb_gc_chunk_t *chunk;
    size_t cell; // the next one to look at
} sb_gc_target_t;

// A free cell for an object that moves, in a chunk that keeps its own objects.
static void *sb_gc_take_cell(sb_gc_target_t *target, sb_gc_chunk_t **candidates, int kind, int k) {
    for (;;) {
        sb_gc_chunk_t *c = target->chunk;
        for (; c && target->cell < c->ncells; target->cell++) {
            size_t i = target->cell;
            uint64_t bit = (uint64_t)1 << (i & 63);
            if (!(c->mark[i / 64] & bit)) {
                // Dead objects of this chunk give up their cells here.
                c->used[i / 64] |= bit;
                c->mark[i / 64] |= bit;
                c->stay[i / 64] &= ~bit;
                c->touched = 1;
                if (c->fresh <= i) {
                    c->fresh = i + 1;
                }
                target->cell++;
                return sb_gc_data(c) + i * c->cell;
            }
        }
        c = *candidates;
        if (c) {
            *candidates = c->next_free;
        } else {
            c = sb_gc_new_chunk(kind, k);
            if (!c) {
                return NULL;
            }
        }
        *target = (sb_gc_target_t){c, 0};
    }
}

// Correct the references in the objects that a collection marked.
static void sb_gc_update_all_objects(void);

static void sb_gc_update_objects(void) {
    if (sb_gc_young) {
        for (size_t i = 0; i < sb_gc_scanned.count; i++) {
            void *obj = sb_gc_forward(sb_gc_scanned.items[i]);
            sb_gc_scan(obj, sb_gc_chunk_of((uintptr_t)obj));
        }
        return;
    }
    sb_gc_update_all_objects();
}

// The places that marking noted, unless they were in an object that moved:
// sb_gc_scanned has that one where it is now.
static void sb_gc_update_remembered(void) {
    for (size_t i = 0; i < sb_gc_remembered.count; i++) {
        void **place = sb_gc_remembered.items[i];
        sb_gc_chunk_t *c = sb_gc_chunk_of((uintptr_t)place);
        if (c && c->leaving) {
            continue;
        }
        sb_gc_visit(place);
    }
}

static void sb_gc_update_all_objects(void) {
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->kind == SB_GC_ATOMIC) {
            continue;
        }
        size_t words = (c->ncells + 63) / 64;
        for (size_t w = 0; w < words; w++) {
            uint64_t live = c->mark[w];
            if (c->leaving) {
                live &= c->pin[w] | c->stay[w];
            }
            for (; live; live &= live - 1) {
                size_t i = w * 64 + (size_t)__builtin_ctzll(live);
                sb_gc_scan(sb_gc_data(c) + i * c->cell, c);
            }
        }
    }
}

static void sb_gc_move(void) {
    // For each kind and size: chunks to empty, and chunks with room.
    static sb_gc_chunk_t *leaving[SB_GC_KINDS][SB_GC_NSIZES];
    static sb_gc_chunk_t *staying[SB_GC_KINDS][SB_GC_NSIZES];
    static size_t objects[SB_GC_KINDS][SB_GC_NSIZES];
    static size_t chunks[SB_GC_KINDS][SB_GC_NSIZES];
    memset(leaving, 0, sizeof(leaving));
    memset(staying, 0, sizeof(staying));
    memset(objects, 0, sizeof(objects));
    memset(chunks, 0, sizeof(chunks));
    size_t busy = 0;
    sb_gc_moved = 0;
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->size_class < 0 || c->ncells == 0) {
            continue;
        }
        size_t live = 0;
        if (!c->live && !c->touched) {
            continue; // free: nothing is marked
        }
        busy++;
        if (sb_gc_can_leave(c, &live)) {
            c->next_free = leaving[c->kind][c->size_class];
            leaving[c->kind][c->size_class] = c;
            objects[c->kind][c->size_class] += live;
            chunks[c->kind][c->size_class]++;
            continue;
        }
        // Whether it is full shows when an object looks for a cell.
        uint64_t any = 0;
        for (size_t w = 0; w < (c->ncells + 63) / 64 && !any; w++) {
            any = c->mark[w];
        }
        if (any) {
            c->next_free = staying[c->kind][c->size_class];
            staying[c->kind][c->size_class] = c;
        }
    }
    // Moving costs a second look at every reference that marking followed, so
    // it has to free some memory.
    size_t gain = 0;
    for (int kind = 0; kind < SB_GC_KINDS; kind++) {
        for (int k = 0; k < SB_GC_NSIZES; k++) {
            if (leaving[kind][k]) {
                size_t needed = objects[kind][k] / leaving[kind][k]->ncells + 1;
                gain += chunks[kind][k] > needed ? chunks[kind][k] - needed : 0;
            }
        }
    }
    if (!sb_gc_stress && (gain < SB_GC_MIN_GAIN || gain < busy / 8)) {
        return;
    }
    // The sweep makes these lists again. Chunks that were free still are.
    sb_gc_free_chunks = NULL;
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->size_class >= 0 && (c->ncells == 0 || (!c->touched && c->live == 0))) {
            c->next_free = sb_gc_free_chunks;
            sb_gc_free_chunks = c;
        }
    }
    for (int kind = 0; kind < SB_GC_KINDS; kind++) {
        for (int k = 0; k < SB_GC_NSIZES; k++) {
            sb_gc_chunk_t *first = leaving[kind][k];
            if (!first || (!sb_gc_stress && !staying[kind][k] && objects[kind][k] > (chunks[kind][k] - 1) * first->ncells)) {
                continue; // no chunk would become free
            }
            sb_gc_target_t target = {NULL, 0};
            for (sb_gc_chunk_t *c = first; c; c = c->next_free) {
                size_t words = (c->ncells + 63) / 64;
                size_t n = 0;
                int full = 0;
                for (size_t w = 0; w < words && !full; w++) {
                    for (uint64_t live = c->mark[w] & ~(c->pin[w] | c->stay[w]); live; live &= live - 1) {
                        size_t i = w * 64 + (size_t)__builtin_ctzll(live);
                        char *from = sb_gc_data(c) + i * c->cell;
                        void *to = sb_gc_take_cell(&target, &staying[kind][k], kind, k);
                        if (!to) {
                            full = 1;
                            break;
                        }
                        memcpy(to, from, c->cell);
                        *(void **)from = to;
                        n++;
                    }
                }
                if (full) {
                    sb_gc_out_of_memory("while collecting");
                }
                c->leaving = 1;
                sb_gc_moved += n;
            }
        }
    }
    if (sb_gc_moved == 0) {
        return;
    }
    uint64_t t = sb_gc_phase_begin();
    sb_gc_updating = 1;
    if (sb_gc_young) {
        sb_gc_update_remembered();
    } else {
        sb_gc_mark_places();
    }
    sb_gc_update_objects();
    sb_gc_visit_weak();
    if (sb_gc_young && sb_gc_verify) {
        // Every place that a full update would correct must be right now.
        sb_gc_update_check = 1;
        sb_gc_mark_places();
        sb_gc_update_all_objects();
        sb_gc_visit_weak();
        sb_gc_update_check = 0;
    }
    sb_gc_updating = 0;
    if (t) {
        // sb_gc_collect_some counts all of sb_gc_move as move.
        uint64_t spent = sb_gc_clock_ns() - t;
        sb_gc_phase_ns[SB_GC_PHASE_UPDATE] += spent;
        sb_gc_phase_ns[SB_GC_PHASE_MOVE] -= spent;
    }
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        if (c->leaving) {
            c->leaving = 0;
            c->touched = 1;
            for (size_t w = 0; w < (c->ncells + 63) / 64; w++) {
                c->mark[w] &= c->pin[w] | c->stay[w];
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
    if (!spacebound_gc_cards) return;
    size_t first = ((uintptr_t)from >> SB_GC_CARD_SHIFT) & (SB_GC_CARDS - 1);
    size_t count = (bytes >> SB_GC_CARD_SHIFT) + 1;
    if (count > SB_GC_CARDS) {
        count = SB_GC_CARDS;
    }
    size_t head = count < SB_GC_CARDS - first ? count : SB_GC_CARDS - first;
    memset(spacebound_gc_cards + first, 0, head);
    memset(spacebound_gc_cards, 0, count - head);
}

// Give the memory of free chunks back to the system, except for what the
// program needs until the next collections. Such a chunk reads as zero again.
static void sb_gc_return_memory(size_t live) {
    const size_t page = 16384; // a multiple of every supported page size
    size_t keep = (2 * sb_gc_threshold + live / 4) / SB_GC_CHUNK_SIZE;
    for (sb_gc_chunk_t *c = sb_gc_free_chunks; c; c = c->next_free) {
        if (c->ncells == 0) {
            continue;
        }
        if (keep > 0) {
            keep--;
            continue;
        }
        char *start = (char *)c + page;
        if (mmap(start, SB_GC_CHUNK_SIZE - page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0)
            != start) {
            return; // the old memory is still there
        }
        memset(sb_gc_data(c), 0, page - SB_GC_HEADER_SIZE);
        memset(c->used, 0, sizeof(c->used));
        memset(c->mark, 0, sizeof(c->mark));
        c->ncells = 0;
    }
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
        int touched = c->touched;
        if (c->touched || !sb_gc_young) {
            size_t words = (c->ncells + 63) / 64;
            count = 0;
            for (size_t w = 0; w < words; w++) {
                uint64_t dead = c->used[w] & ~c->mark[w];
                if (dead && (c->kind == SB_GC_NATIVE || sb_gc_stress)) {
                    sb_gc_sweep_dead(c, w, dead);
                }
                c->used[w] = c->mark[w];
                c->stay[w] &= c->mark[w];
                count += (size_t)__builtin_popcountll(c->used[w]);
            }
            c->live = count;
            c->touched = 0;
        }
        // A young collection read the cards of every chunk with old objects
        // and noted those with a dirty one. New objects can have dirty cards
        // too. Other chunks have none, unless a card that they share with
        // one of those is dirty, which that one cleans.
        if (c->kind == SB_GC_OBJECT && c->ncells && (!sb_gc_young || touched || c->dirty)) {
            sb_gc_clean_cards(sb_gc_data(c), c->ncells * c->cell);
        }
        c->dirty = 0;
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
    if (!sb_gc_young) {
        sb_gc_return_memory(live);
    }
    return live;
}

// ---------------------------------------------------------------------------
// Threads and stopping the world.
// ---------------------------------------------------------------------------

// SPACEBOUND_GC_LOCK_STATS=1 counts who takes sb_gc_world_mu and how long they
// wait for it, and prints that when the program ends. Without it, each of these
// costs a test of one variable.
enum {
    SB_GC_AT_ENTER_SAFE,
    SB_GC_AT_LEAVE_SAFE,
    SB_GC_AT_POLL,
    SB_GC_AT_COLLECT,
    SB_GC_AT_THREADS, // a thread starting or ending
    SB_GC_SITES
};
#define SB_GC_BUCKETS 40 // of waits by the power of two of their nanoseconds
static int sb_gc_lock_stats = 0;
static struct {
    // A wait for the lock that a collector holds is a wait for its collection,
    // not for the lock: counted apart, and not in `wait`.
    _Atomic uint64_t taken, contended, wait_ns, parked, parked_ns, wait[SB_GC_BUCKETS];
} sb_gc_sites[SB_GC_SITES];
static _Atomic uint64_t sb_gc_pause_ns, sb_gc_pause_cpu_ns, sb_gc_pauses;

static uint64_t sb_gc_ns(clockid_t clock) {
    struct timespec ts;
    clock_gettime(clock, &ts);
    return (uint64_t)ts.tv_sec * 1000000000u + (uint64_t)ts.tv_nsec;
}

static void sb_gc_world_lock(int site) {
    if (__builtin_expect(!sb_gc_lock_stats, 1)) {
        pthread_mutex_lock(&sb_gc_world_mu);
        return;
    }
    atomic_fetch_add_explicit(&sb_gc_sites[site].taken, 1, memory_order_relaxed);
    if (pthread_mutex_trylock(&sb_gc_world_mu) == 0) {
        return;
    }
    int stopping = sb_gc_collecting;
    uint64_t start = sb_gc_ns(CLOCK_MONOTONIC);
    pthread_mutex_lock(&sb_gc_world_mu);
    uint64_t waited = sb_gc_ns(CLOCK_MONOTONIC) - start;
    if (stopping) {
        atomic_fetch_add_explicit(&sb_gc_sites[site].parked, 1, memory_order_relaxed);
        atomic_fetch_add_explicit(&sb_gc_sites[site].parked_ns, waited, memory_order_relaxed);
        return;
    }
    atomic_fetch_add_explicit(&sb_gc_sites[site].contended, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&sb_gc_sites[site].wait_ns, waited, memory_order_relaxed);
    int bucket = waited ? 63 - __builtin_clzll(waited) : 0;
    atomic_fetch_add_explicit(
        &sb_gc_sites[site].wait[bucket < SB_GC_BUCKETS ? bucket : SB_GC_BUCKETS - 1], 1, memory_order_relaxed);
}

// The upper bound of the bucket that holds the waits' `percent` quantile.
static uint64_t sb_gc_wait_quantile(int site, int percent) {
    uint64_t total = atomic_load(&sb_gc_sites[site].contended), seen = 0;
    for (int b = 0; b < SB_GC_BUCKETS; b++) {
        seen += atomic_load(&sb_gc_sites[site].wait[b]);
        if (total && seen * 100 >= total * (uint64_t)percent) {
            return (uint64_t)2 << b;
        }
    }
    return 0;
}

static void sb_gc_print_lock_stats(void) {
    static const char *const names[SB_GC_SITES] = {"enter_safe", "leave_safe", "poll", "collect", "threads"};
    for (int i = 0; i < SB_GC_SITES; i++) {
        fprintf(stderr,
                "spacebound: gc lock %s: taken=%llu contended=%llu wait_ms=%.3f p50_us=%.1f p95_us=%.1f p99_us=%.1f"
                " parked=%llu parked_ms=%.3f\n",
                names[i], (unsigned long long)sb_gc_sites[i].taken, (unsigned long long)sb_gc_sites[i].contended,
                (double)sb_gc_sites[i].wait_ns / 1e6, (double)sb_gc_wait_quantile(i, 50) / 1e3,
                (double)sb_gc_wait_quantile(i, 95) / 1e3, (double)sb_gc_wait_quantile(i, 99) / 1e3,
                (unsigned long long)sb_gc_sites[i].parked, (double)sb_gc_sites[i].parked_ns / 1e6);
    }
    fprintf(stderr, "spacebound: gc pauses: count=%llu wall_ms=%.3f process_cpu_ms=%.3f\n",
            (unsigned long long)sb_gc_pauses, (double)sb_gc_pause_ns / 1e6, (double)sb_gc_pause_cpu_ns / 1e6);
}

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

// The same for a thread that a collection keeps from running, which is counted.
static void sb_gc_park(int site) {
    uint64_t start = sb_gc_lock_stats && sb_gc_collecting ? sb_gc_ns(CLOCK_MONOTONIC) : 0;
    sb_gc_wait_for_world();
    if (start) {
        atomic_fetch_add_explicit(&sb_gc_sites[site].parked, 1, memory_order_relaxed);
        atomic_fetch_add_explicit(&sb_gc_sites[site].parked_ns, sb_gc_ns(CLOCK_MONOTONIC) - start, memory_order_relaxed);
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
    sb_gc_world_lock(SB_GC_AT_POLL);
    if (sb_gc_collecting) {
        sb_gc_save_context(t);
        t->frame = (uintptr_t)__builtin_frame_address(0);
        sb_gc_set_stopped(t, 1);
        sb_gc_park(SB_GC_AT_POLL);
        sb_gc_set_stopped(t, 0);
    }
    pthread_mutex_unlock(&sb_gc_world_mu);
}

static inline void sb_gc_check(void) {
    if (atomic_load_explicit(&spacebound_gc_stop, memory_order_relaxed)) {
        spacebound_gc_poll();
    }
}

__attribute__((noinline)) void sb_gc_enter_safe(void) {
    sb_gc_thread_t *t = sb_gc_self;
    if (!t || t->safe_depth++ > 0) {
        return;
    }
    if (!sb_gc_fast_safe) {
        sb_gc_world_lock(SB_GC_AT_ENTER_SAFE);
    }
    sb_gc_save_context(t);
    // This function returns while the thread waits, but its caller doesn't.
    t->frame = *(uintptr_t *)__builtin_frame_address(0);
    if (!sb_gc_fast_safe) {
        sb_gc_set_stopped(t, 1);
        pthread_mutex_unlock(&sb_gc_world_mu);
        return;
    }
    // Publishes what was saved above. Then, if a collector may have counted
    // this thread as running, wake it. Both operations are sequentially
    // consistent, like the collector's store of the flag and load of the
    // count: either it sees the new count or this sees the flag.
    t->stopped = 1;
    atomic_fetch_sub(&sb_gc_running, 1);
    SB_GC_RACE();
    if (atomic_load(&sb_gc_collecting)) {
        // The collector holds the lock from its load of the count until it
        // waits, so this signal cannot come in between.
        sb_gc_world_lock(SB_GC_AT_ENTER_SAFE);
        pthread_cond_broadcast(&sb_gc_world_cv);
        pthread_mutex_unlock(&sb_gc_world_mu);
    }
}

// Preserves errno, which callers read after the blocking call.
__attribute__((noinline)) void sb_gc_leave_safe(void) {
    sb_gc_thread_t *t = sb_gc_self;
    if (!t || --t->safe_depth > 0) {
        return;
    }
    if (sb_gc_fast_safe) {
        // First count as running, then look: a collection that does not see
        // this thread in the count has set the flag before.
        t->stopped = 0;
        atomic_fetch_add(&sb_gc_running, 1);
        SB_GC_RACE();
        if (!atomic_load(&sb_gc_collecting)) {
            return;
        }
    }
    int saved = errno;
    sb_gc_world_lock(SB_GC_AT_LEAVE_SAFE);
    if (sb_gc_fast_safe && sb_gc_collecting) {
        // Take the step back. The saved registers stay as they are: the
        // collection may be reading them.
        sb_gc_set_stopped(t, 1);
    }
    sb_gc_park(SB_GC_AT_LEAVE_SAFE);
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
    sb_gc_world_lock(SB_GC_AT_THREADS);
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
    sb_gc_world_lock(SB_GC_AT_THREADS);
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
    // With a heap limit or in stress mode, every allocation has to come here.
    SB_GC_PUBLISH_RUNS(sb_gc_max_heap || sb_gc_stress ? NULL : (void *)cache->runs[SB_GC_OBJECT]);
    sb_gc_set_stopped(t, 0);
    pthread_mutex_unlock(&sb_gc_world_mu);
}

// Last call on a finished thread, or by the creator when it never started.
static void sb_gc_remove_thread(sb_gc_thread_t *t) {
    sb_gc_world_lock(SB_GC_AT_THREADS);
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
        SB_GC_PUBLISH_RUNS(NULL);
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

// Where marking starts. Runs once more to correct these places.
static void sb_gc_mark_places(void) {
    uint64_t start = sb_gc_phase_begin();
    for (sb_gc_thread_t *t = sb_gc_threads; t; t = t->next) {
        sb_gc_mark_thread(t);
    }
    sb_gc_mark_roots();
    sb_gc_phase_end(SB_GC_PHASE_ROOTS, start);
    if (sb_gc_young && !sb_gc_checking) {
        sb_gc_mark_from_old();
    }
}

static void sb_gc_mark_all(void) {
    // What draining finds, sb_gc_scanned lists: a young update scans it again.
    sb_gc_remembering = sb_gc_moves && sb_gc_young && !sb_gc_checking;
    sb_gc_mark_places();
    sb_gc_remembering = 0;
    uint64_t t = sb_gc_phase_begin();
    do {
        sb_gc_drain();
    } while (sb_gc_mark_weak());
    sb_gc_phase_end(SB_GC_PHASE_DRAIN, t);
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
    sb_gc_world_lock(SB_GC_AT_COLLECT);
    if (sb_gc_collecting) {
        // Another thread got here first; its collection serves this one too.
        pthread_mutex_unlock(&sb_gc_world_mu);
        spacebound_gc_poll();
        return;
    }
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    // With the world stopped, the process does little but collect.
    uint64_t cpu0 = sb_gc_lock_stats ? sb_gc_ns(CLOCK_PROCESS_CPUTIME_ID) : 0;
    memset(sb_gc_phase_ns, 0, sizeof(sb_gc_phase_ns));
    sb_gc_markers = 1;
    uint64_t t = sb_gc_phase_begin();
    sb_gc_collecting = 1;
    sb_gc_ask_to_stop(1);
    sb_gc_save_context(self);
    sb_gc_await_stop();
    sb_gc_empty_caches();
    sb_gc_phase_end(SB_GC_PHASE_STOP, t);

    sb_gc_young = !atomic_exchange(&sb_gc_want_full, 0);
    if (!sb_gc_young) {
        sb_gc_forget_marks();
        atomic_store(&sb_gc_external, 0);
    }
    sb_gc_list_t held = sb_gc_held_before;
    sb_gc_held_before = sb_gc_held;
    sb_gc_held = held;
    sb_gc_held.count = 0;
    t = sb_gc_phase_begin();
    for (sb_gc_chunk_t *c = sb_gc_chunks; c && sb_gc_moves; c = c->next) {
        if (c->pinned) {
            memset(c->pin, 0, sizeof(c->pin)); // whatever its cells were then
            c->pinned = 0;
        }
    }
    sb_gc_phase_end(SB_GC_PHASE_PIN, t);
    if (sb_gc_held_before.count) {
        qsort(sb_gc_held_before.items, sb_gc_held_before.count, sizeof(void *), sb_gc_compare);
    }
    sb_gc_mark_all();
    if (sb_gc_young && sb_gc_verify) {
        sb_gc_check_young();
    }
    t = sb_gc_phase_begin();
    sb_gc_clear_weak();
    sb_gc_phase_end(SB_GC_PHASE_WEAK, t);
    if (sb_gc_moves) {
        t = sb_gc_phase_begin();
        sb_gc_pin_keys();
        sb_gc_move();
        sb_gc_scanned.count = 0;
        sb_gc_remembered.count = 0;
        sb_gc_phase_end(SB_GC_PHASE_MOVE, t);
    }
    size_t allocated = atomic_load(&sb_gc_since);
    t = sb_gc_phase_begin();
    sb_gc_live = sb_gc_sweep();
    sb_gc_phase_end(SB_GC_PHASE_SWEEP, t);
    atomic_store(&sb_gc_since, 0);
    size_t grown = sb_gc_live / 100 * sb_gc_percent;
    sb_gc_threshold = grown > sb_gc_min_threshold ? grown : sb_gc_min_threshold;
    if (!sb_gc_young) {
        sb_gc_old_limit = sb_gc_live + (sb_gc_live > sb_gc_min_threshold ? sb_gc_live : sb_gc_min_threshold);
    } else if (sb_gc_live + atomic_load(&sb_gc_external) > sb_gc_old_limit) {
        atomic_store(&sb_gc_want_full, 1); // the next one
    }
    sb_gc_cycles++;
    sb_gc_forget_young();

    sb_gc_collecting = 0;
    sb_gc_ask_to_stop(0);
    pthread_cond_broadcast(&sb_gc_world_cv);
    if (sb_gc_lock_stats) {
        atomic_fetch_add_explicit(&sb_gc_pauses, 1, memory_order_relaxed);
        atomic_fetch_add_explicit(
            &sb_gc_pause_ns, sb_gc_ns(CLOCK_MONOTONIC) - ((uint64_t)t0.tv_sec * 1000000000u + (uint64_t)t0.tv_nsec),
            memory_order_relaxed);
        atomic_fetch_add_explicit(
            &sb_gc_pause_cpu_ns, sb_gc_ns(CLOCK_PROCESS_CPUTIME_ID) - cpu0, memory_order_relaxed);
    }
    if (sb_gc_log) {
        clock_gettime(CLOCK_MONOTONIC, &t1);
        fprintf(stderr, "spacebound: gc %zu: %s, %zu KB allocated, %zu KB live, %zu moved, %.2f ms\n", sb_gc_cycles,
                sb_gc_young ? "young" : "full", allocated >> 10, sb_gc_live >> 10, sb_gc_moved,
                (double)(t1.tv_sec - t0.tv_sec) * 1e3 + (double)(t1.tv_nsec - t0.tv_nsec) / 1e6);
        if (sb_gc_log > 1) {
            // other: what no phase covers (the young check of SPACEBOUND_GC_VERIFY, bookkeeping).
            double total = (double)(t1.tv_sec - t0.tv_sec) * 1e3 + (double)(t1.tv_nsec - t0.tv_nsec) / 1e6;
            char line[512];
            int n = snprintf(line, sizeof(line), "spacebound: gc %zu phases:", sb_gc_cycles);
            for (int i = 0; i < SB_GC_PHASES && n > 0 && (size_t)n < sizeof(line); i++) {
                double ms = (double)sb_gc_phase_ns[i] / 1e6;
                total -= ms;
                n += snprintf(line + n, sizeof(line) - (size_t)n, " %s %.3f,", sb_gc_phase_names[i], ms);
            }
            if (n > 0 && (size_t)n < sizeof(line)) {
                // drain is wall time; markers= is how many threads it used at most.
                snprintf(line + n, sizeof(line) - (size_t)n, " other %.3f ms, markers=%d", total > 0 ? total : 0.0,
                         sb_gc_markers);
            }
            fprintf(stderr, "%s\n", line);
        }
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

// ---------------------------------------------------------------------------
// Running out: soft references and the emergency reserve.
// ---------------------------------------------------------------------------

// Nonzero while a full collection clears soft references like weak ones.
// Otherwise they are strong. See sb_gc_scan_object.
static _Atomic int sb_gc_clearing_soft = 0;

static void sb_gc_collect_soft(void) {
    atomic_fetch_add(&sb_gc_clearing_soft, 1);
    sb_gc_collect();
    atomic_fetch_sub(&sb_gc_clearing_soft, 1);
}

// Address space mapped at the start and never touched, so it costs no memory.
// When the system maps no more, even after a collection that cleared soft
// references, most of it becomes free chunks and the rest is unmapped for
// malloc, so that the OutOfMemoryError can be made and thrown and handlers
// can run. Mapping a new one is tried again once per collection.
#define SB_GC_RESERVE_CHUNKS 8
#define SB_GC_RESERVE_UNMAPPED 2
static char *sb_gc_reserve = NULL; // guarded by sb_gc_heap_mu
static size_t sb_gc_reserve_cycle = 0; // the collection of the last attempt
// Set when an allocation of this thread found no memory below the heap
// limit, or none without the reserve, or none at all. The caller throws
// OutOfMemoryError.
static _Thread_local int sb_gc_exhausted = 0;
static int sb_gc_alarm = 0; // some thread set sb_gc_exhausted once

// Gives the address space of a free chunk back to the system. The caller
// holds sb_gc_heap_mu and has taken the chunk off sb_gc_free_chunks.
static void sb_gc_unmap_chunk(sb_gc_chunk_t *c) {
    for (sb_gc_chunk_t **link = &sb_gc_chunks; *link; link = &(*link)->next) {
        if (*link == c) {
            *link = c->next;
            break;
        }
    }
    sb_gc_map_set(c, SB_GC_CHUNK_SIZE, NULL);
    munmap(c, SB_GC_CHUNK_SIZE);
#ifdef SB_GC_TESTING
    sb_gc_test_mapped -= SB_GC_CHUNK_SIZE;
#endif
}

// The caller holds sb_gc_heap_mu. Small chunks keep their address space for
// good, so where the system limits it (ulimit -v) a heap that ran out once
// has none left for a new reserve. Then free chunks give theirs, if there are
// enough of them that the program still has room.
static void sb_gc_reserve_fill(void) {
    sb_gc_reserve_cycle = sb_gc_cycles;
    if (sb_gc_reserve) {
        return;
    }
    sb_gc_reserve = sb_gc_map_aligned(SB_GC_RESERVE_CHUNKS * SB_GC_CHUNK_SIZE);
    if (sb_gc_reserve) {
        return;
    }
    // sb_gc_map_aligned maps one chunk more than it keeps, for alignment.
    const size_t needed = SB_GC_RESERVE_CHUNKS + 1;
    size_t free = 0;
    for (sb_gc_chunk_t *c = sb_gc_free_chunks; c && free < 2 * needed; c = c->next_free) {
        free++;
    }
    if (free < 2 * needed) {
        return;
    }
    for (size_t i = 0; i < needed; i++) {
        sb_gc_chunk_t *c = sb_gc_free_chunks;
        sb_gc_free_chunks = c->next_free;
        sb_gc_unmap_chunk(c);
    }
    sb_gc_reserve = sb_gc_map_aligned(SB_GC_RESERVE_CHUNKS * SB_GC_CHUNK_SIZE);
}

// The caller holds sb_gc_heap_mu. 0 if there was no reserve.
static int sb_gc_reserve_release(void) {
    char *mem = sb_gc_reserve;
    if (!mem) {
        return 0;
    }
    sb_gc_reserve = NULL;
    sb_gc_reserve_cycle = sb_gc_cycles;
    const size_t kept = SB_GC_RESERVE_CHUNKS - SB_GC_RESERVE_UNMAPPED;
    munmap(mem + kept * SB_GC_CHUNK_SIZE, SB_GC_RESERVE_UNMAPPED * SB_GC_CHUNK_SIZE);
#ifdef SB_GC_TESTING
    sb_gc_test_mapped -= SB_GC_RESERVE_UNMAPPED * SB_GC_CHUNK_SIZE;
#endif
    for (size_t i = kept; i-- > 0;) {
        sb_gc_chunk_t *c = (sb_gc_chunk_t *)(mem + i * SB_GC_CHUNK_SIZE);
        if (!sb_gc_map_set(c, SB_GC_CHUNK_SIZE, c)) {
            munmap(c, SB_GC_CHUNK_SIZE);
            continue;
        }
        // Untouched: ncells 0 marks it as never used, as in sb_gc_new_chunk.
        c->size_class = 0;
        c->next = sb_gc_chunks;
        sb_gc_chunks = c;
        c->next_free = sb_gc_free_chunks;
        sb_gc_free_chunks = c;
    }
    return 1;
}

// What sb_gc_alloc does when the thread has no run of the right cells left.
// With `may_fail`, a request that does not fit below SPACEBOUND_MAX_HEAP gets
// NULL instead of memory past the limit.
__attribute__((noinline)) static void *sb_gc_alloc_slow_or(size_t size, int kind, int may_fail) {
    sb_gc_check();
    if (size == 0) {
        size = 1;
    }
    // Ranges count in full when a thread takes them, so the count runs ahead
    // of what is in use by up to a range per thread. Collecting only once it
    // is this far past the limit keeps every range near the limit from
    // costing a full collection of its own.
    size_t slack = sb_gc_max_heap / 64 > 2 * SB_GC_MAX_QUANTUM ? sb_gc_max_heap / 64 : 2 * SB_GC_MAX_QUANTUM;
    if (sb_gc_max_heap && !sb_gc_limit_bypass && !sb_gc_collecting
        && sb_gc_used_bytes() + size > sb_gc_max_heap + slack) {
        // A heap limit asks for a full collection, and then for one that
        // clears soft references, before deciding the request cannot be
        // satisfied; the allocation still succeeds so the caller can turn the
        // limit hit into a catchable OutOfMemoryError.
        sb_gc_collect();
        if (sb_gc_used_bytes() + size > sb_gc_max_heap) {
            sb_gc_collect_soft();
        }
        if (sb_gc_used_bytes() + size > sb_gc_max_heap) {
            sb_gc_exhausted = 1;
            if (may_fail) {
                sb_gc_alarm = 1;
                return NULL;
            }
        }
    }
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
    sb_gc_cache_t *cache = sb_gc_own_cache;
    void *p = NULL;
    // The system maps no more: collect, clear soft references, then use the
    // reserve and have the caller throw.
    for (int attempt = 0; attempt < 4 && !p; attempt++) {
        if (attempt == 1) {
            sb_gc_collect();
        } else if (attempt == 2) {
            sb_gc_collect_soft();
        } else if (attempt == 3) {
            pthread_mutex_lock(&sb_gc_heap_mu);
            int released = sb_gc_reserve_release();
            pthread_mutex_unlock(&sb_gc_heap_mu);
            if (!released) {
                break;
            }
            sb_gc_exhausted = 1;
        }
        if (size <= SB_GC_SMALL_MAX && cache) {
            p = sb_gc_alloc_small(cache, size, kind);
            continue;
        }
        pthread_mutex_lock(&sb_gc_heap_mu);
        if (size <= SB_GC_SMALL_MAX) {
            if (!sb_gc_classes[SB_GC_SMALL_MAX / SB_GC_CLASS_STEP]) {
                sb_gc_fill_classes(); // before sb_gc_start
            }
            p = sb_gc_alloc_small(&sb_gc_shared_cache, size, kind);
        } else {
            p = sb_gc_alloc_large(size, kind);
            atomic_fetch_add_explicit(&sb_gc_since, size, memory_order_relaxed);
        }
        pthread_mutex_unlock(&sb_gc_heap_mu);
    }
    if (!p) {
        sb_gc_exhausted = 1;
    }
    if (sb_gc_exhausted) {
        sb_gc_alarm = 1;
    } else if (!sb_gc_reserve && sb_gc_reserve_cycle != sb_gc_cycles) {
        pthread_mutex_lock(&sb_gc_heap_mu);
        sb_gc_reserve_fill();
        pthread_mutex_unlock(&sb_gc_heap_mu);
    }
    return p;
}

static inline void *sb_gc_alloc_slow(size_t size, int kind) {
    return sb_gc_alloc_slow_or(size, kind, 0);
}

// Zeroed memory of `kind`, or NULL when the system is out of memory. Does not
// poll while the thread has a run: that is at most 64 allocations.
static inline void *sb_gc_alloc(size_t size, int kind) {
    if (sb_gc_max_heap && !sb_gc_limit_bypass
        && sb_gc_used_bytes() + size > sb_gc_max_heap) {
        return sb_gc_alloc_slow(size, kind);
    }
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

// Like sb_gc_alloc, for a caller that can throw without the memory (an array
// that compiled code makes): NULL, with sb_gc_exhausted set, also when the
// request does not fit below SPACEBOUND_MAX_HEAP. A program that asks for a
// huge array then does not get the memory only to drop it.
static inline void *sb_gc_alloc_or_fail(size_t size, int kind) {
    if (sb_gc_max_heap && !sb_gc_limit_bypass
        && sb_gc_used_bytes() + size > sb_gc_max_heap) {
        return sb_gc_alloc_slow_or(size, kind, 1);
    }
    return sb_gc_alloc(size, kind);
}

// SPACEBOUND_GC=0 turns collection off, SPACEBOUND_GC_LOG=1 reports each one,
// SPACEBOUND_GC_LOG=2 adds a line with the milliseconds of each phase,
// SPACEBOUND_GC_THREADS=N sets the parallel marking worker count (1 disables),
// SPACEBOUND_GC_PARALLEL_MIN=N marks in parallel from N gray objects (512),
// SPACEBOUND_GC_STRESS=N collects every N allocations and moves all that can
// move, SPACEBOUND_GC_VERIFY=1 checks each young collection,
// SPACEBOUND_GC_MOVE=0 leaves all objects in place, and
// SPACEBOUND_MAX_HEAP=<bytes|K|M|G> limits allocated plus live bytes and
// raises OutOfMemoryError when a full collection cannot satisfy an allocation,
// nor one that clears soft references.
// SPACEBOUND_GC_PERCENT=N collects after allocating N% of the live heap.
static void sb_gc_start(void *stack_base) {
    if (!spacebound_gc_cards) {
        spacebound_gc_cards = calloc(SB_GC_CARDS, 1);
        if (!spacebound_gc_cards) {
            fprintf(stderr, "spacebound: out of memory for the card table\n");
            exit(1);
        }
    }
    const char *off = getenv("SPACEBOUND_GC");
    const char *lockStats = getenv("SPACEBOUND_GC_LOCK_STATS");
    sb_gc_lock_stats = lockStats && strcmp(lockStats, "0") != 0;
    if (sb_gc_lock_stats) {
        atexit(sb_gc_print_lock_stats);
    }
    const char *log = getenv("SPACEBOUND_GC_LOG");
    const char *stress = getenv("SPACEBOUND_GC_STRESS");
    const char *maxHeap = getenv("SPACEBOUND_MAX_HEAP");
    sb_gc_log = log ? (int)strtol(log, NULL, 10) : 0;
    if (log && sb_gc_log < 1 && strcmp(log, "0") != 0) {
        sb_gc_log = 1; // any other value, as before levels
    }
    sb_gc_stress = stress ? strtol(stress, NULL, 10) : 0;
    if (sb_gc_stress < 0) {
        sb_gc_stress = 0;
    }
    const char *verify = getenv("SPACEBOUND_GC_VERIFY");
    sb_gc_verify = verify && strcmp(verify, "0") != 0;
    const char *moves = getenv("SPACEBOUND_GC_MOVE");
    sb_gc_moves = !(moves && strcmp(moves, "0") == 0);
    const char *fastSafe = getenv("SPACEBOUND_GC_FAST_SAFE");
    sb_gc_fast_safe = fastSafe && strcmp(fastSafe, "0") != 0;
    sb_gc_max_heap = sb_gc_parse_size(maxHeap);
    const char *percent = getenv("SPACEBOUND_GC_PERCENT");
    if (percent) {
        long value = strtol(percent, NULL, 10);
        sb_gc_percent = value > 0 ? (size_t)value : 0;
    }
    const char *threads = getenv("SPACEBOUND_GC_THREADS");
    if (threads) {
        long value = strtol(threads, NULL, 10);
        sb_gc_worker_count = value > 0 ? (int)value : 1;
    } else {
        long cpus = sysconf(_SC_NPROCESSORS_ONLN);
        sb_gc_worker_count = cpus > 1 ? (int)(cpus > 8 ? 8 : cpus) : 1;
    }
    const char *parallel_min = getenv("SPACEBOUND_GC_PARALLEL_MIN");
    if (parallel_min) {
        long value = strtol(parallel_min, NULL, 10);
        sb_gc_parallel_min = value > 0 ? (size_t)value : 1;
    }
    sb_gc_enabled = !(off && strcmp(off, "0") == 0);
    sb_gc_fill_classes();
    pthread_mutex_lock(&sb_gc_heap_mu);
    sb_gc_reserve_fill();
    pthread_mutex_unlock(&sb_gc_heap_mu);
    if (!sb_gc_self) {
        sb_gc_thread_begin(sb_gc_add_thread(NULL), stack_base);
    }
}

#endif
