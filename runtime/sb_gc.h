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
    SB_GC_KINDS
} sb_gc_kind_t;

typedef struct sb_gc_chunk {
    struct sb_gc_chunk *next; // all chunks
    struct sb_gc_chunk *next_free; // empty chunks awaiting reuse
    size_t cell;
    size_t ncells;
    size_t mapped; // bytes to unmap; 0 for a small-object chunk
    size_t cursor; // word of `used` where the next search starts
    size_t fresh; // cells from here on have never been handed out
    int kind;
    int size_class; // -1 for a large object
    uint64_t used[SB_GC_WORDS];
    uint64_t mark[SB_GC_WORDS];
} sb_gc_chunk_t;

_Static_assert(sizeof(sb_gc_chunk_t) <= SB_GC_HEADER_SIZE, "chunk header must fit");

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
    void *trace; // where the thread keeps the trace of its calls
    size_t *trace_length;
} sb_gc_thread_t;

// Provided by the including file. All run while the world is stopped.
static void sb_gc_scan_object(void *obj, size_t cell); // visit an OBJECT/NATIVE cell
static void sb_gc_mark_roots(void); // process-wide roots
static int sb_gc_mark_weak(void); // mark values whose keys are live; 1 if any was new
static void sb_gc_clear_weak(void); // drop table entries whose keys are dead
static void sb_gc_release(void *obj); // free native resources of a dead NATIVE object

// Read by compiled code at loop back edges. Nonzero asks threads to stop.
_Atomic int spacebound_gc_stop = 0;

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
static size_t sb_gc_threshold = (size_t)32 << 20;
static _Atomic size_t sb_gc_since = 0; // bytes allocated since the last collection
static size_t sb_gc_live = 0; // bytes that survived the last collection
static size_t sb_gc_cycles = 0;

static void **sb_gc_stack = NULL; // objects marked but not yet scanned
static size_t sb_gc_stack_len = 0;
static size_t sb_gc_stack_cap = 0;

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
    return c;
}

static int sb_gc_class_for(size_t size) {
    static uint8_t table[SB_GC_SMALL_MAX / SB_GC_MIN_CELL + 1];
    static _Atomic int ready = 0;
    if (!ready) {
        int k = 0;
        for (size_t i = 0; i <= SB_GC_SMALL_MAX / SB_GC_MIN_CELL; i++) {
            while (sb_gc_sizes[k] < i * SB_GC_MIN_CELL) {
                k++;
            }
            table[i] = (uint8_t)k;
        }
        ready = 1;
    }
    return table[(size + SB_GC_MIN_CELL - 1) / SB_GC_MIN_CELL];
}

static void *sb_gc_take(sb_gc_chunk_t *c) {
    size_t words = (c->ncells + 63) / 64;
    for (size_t w = c->cursor; w < words; w++) {
        uint64_t open = ~c->used[w];
        if (!open) {
            continue;
        }
        size_t index = w * 64 + (size_t)__builtin_ctzll(open);
        if (index >= c->ncells) {
            break;
        }
        c->used[w] |= (uint64_t)1 << (index & 63);
        c->cursor = w;
        char *p = sb_gc_data(c) + index * c->cell;
        if (index >= c->fresh) {
            c->fresh = index + 1; // straight from mmap, already zero
        } else {
            memset(p, 0, c->cell);
        }
        return p;
    }
    c->cursor = words;
    return NULL;
}

static void *sb_gc_alloc_small(size_t size, int kind) {
    int k = sb_gc_class_for(size);
    for (;;) {
        sb_gc_chunk_t *c = sb_gc_current[kind][k];
        void *p = c ? sb_gc_take(c) : NULL;
        if (p) {
            return p;
        }
        c = sb_gc_partial[kind][k];
        if (c) {
            sb_gc_partial[kind][k] = c->next_free;
            c->next_free = NULL;
        } else {
            c = sb_gc_new_chunk(kind, k);
            if (!c) {
                return NULL;
            }
        }
        sb_gc_current[kind][k] = c;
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

static void sb_gc_push(void *obj) {
    if (sb_gc_stack_len == sb_gc_stack_cap) {
        size_t cap = sb_gc_stack_cap ? sb_gc_stack_cap * 2 : 4096;
        void **grown = realloc(sb_gc_stack, cap * sizeof(void *));
        if (!grown) {
            fprintf(stderr, "spacebound: out of memory while collecting\n");
            exit(1);
        }
        sb_gc_stack = grown;
        sb_gc_stack_cap = cap;
    }
    sb_gc_stack[sb_gc_stack_len++] = obj;
}

// Mark the object `word` points into, if it points into one.
static inline void sb_gc_mark(uintptr_t word) {
    sb_gc_chunk_t *c;
    size_t i;
    void *obj = sb_gc_find(word, &c, &i);
    if (!obj) {
        return;
    }
    uint64_t bit = (uint64_t)1 << (i & 63);
    if (c->mark[i / 64] & bit) {
        return;
    }
    c->mark[i / 64] |= bit;
    if (c->kind != SB_GC_ATOMIC) {
        sb_gc_push(obj);
    }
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

static void sb_gc_drain(void) {
    while (sb_gc_stack_len > 0) {
        void *obj = sb_gc_stack[--sb_gc_stack_len];
        sb_gc_chunk_t *c = sb_gc_chunk_of((uintptr_t)obj);
        if (c->kind == SB_GC_REFS) {
            sb_gc_mark_range(obj, (char *)obj + c->cell);
        } else {
            sb_gc_scan_object(obj, c->cell);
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

static size_t sb_gc_sweep(void) {
    size_t live = 0;
    memset(sb_gc_current, 0, sizeof(sb_gc_current));
    memset(sb_gc_partial, 0, sizeof(sb_gc_partial));
    sb_gc_free_chunks = NULL;
    sb_gc_chunk_t **link = &sb_gc_chunks;
    while (*link) {
        sb_gc_chunk_t *c = *link;
        size_t count = 0;
        size_t words = (c->ncells + 63) / 64;
        for (size_t w = 0; w < words; w++) {
            uint64_t dead = c->used[w] & ~c->mark[w];
            if (dead && (c->kind == SB_GC_NATIVE || sb_gc_stress)) {
                sb_gc_sweep_dead(c, w, dead);
            }
            c->used[w] = c->mark[w];
            c->mark[w] = 0;
            count += (size_t)__builtin_popcountll(c->used[w]);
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
    sb_gc_set_stopped(t, 0);
    pthread_mutex_unlock(&sb_gc_world_mu);
}

// Last call on a finished thread, or by the creator when it never started.
static void sb_gc_remove_thread(sb_gc_thread_t *t) {
    pthread_mutex_lock(&sb_gc_world_mu);
    t->stack_base = NULL; // nothing left on this stack to scan
    sb_gc_set_stopped(t, 1);
    sb_gc_wait_for_world();
    for (sb_gc_thread_t **link = &sb_gc_threads; *link; link = &(*link)->next) {
        if (*link == t) {
            *link = t->next;
            break;
        }
    }
    atomic_fetch_sub(&sb_gc_multi, 1);
    pthread_mutex_unlock(&sb_gc_world_mu);
    if (sb_gc_self == t) {
        sb_gc_self = NULL;
    }
    free(t);
}

static void sb_gc_mark_thread(sb_gc_thread_t *t) {
    sb_gc_mark((uintptr_t)t->object);
    for (int i = 0; i < t->nroots; i++) {
        sb_gc_mark((uintptr_t)*t->roots[i]);
    }
    if (t->stack_base) {
        sb_gc_mark_range(t->registers, t->registers + SB_GC_REGISTERS);
        sb_gc_mark_range(t->stack_top, t->stack_base);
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

__attribute__((noinline)) static void sb_gc_collect(void) {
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
    atomic_store(&spacebound_gc_stop, 1);
    sb_gc_save_context(self);
    sb_gc_await_stop();

    for (sb_gc_thread_t *t = sb_gc_threads; t; t = t->next) {
        sb_gc_mark_thread(t);
    }
    sb_gc_mark_roots();
    do {
        sb_gc_drain();
    } while (sb_gc_mark_weak());
    sb_gc_clear_weak();
    size_t allocated = atomic_load(&sb_gc_since);
    sb_gc_live = sb_gc_sweep();
    atomic_store(&sb_gc_since, 0);
    sb_gc_threshold = sb_gc_live > sb_gc_min_threshold ? sb_gc_live : sb_gc_min_threshold;
    sb_gc_cycles++;

    sb_gc_collecting = 0;
    atomic_store(&spacebound_gc_stop, 0);
    pthread_cond_broadcast(&sb_gc_world_cv);
    if (sb_gc_log) {
        clock_gettime(CLOCK_MONOTONIC, &t1);
        fprintf(stderr, "spacebound: gc %zu: %zu KB allocated, %zu KB live, %.2f ms\n", sb_gc_cycles,
                allocated >> 10, sb_gc_live >> 10,
                (double)(t1.tv_sec - t0.tv_sec) * 1e3 + (double)(t1.tv_nsec - t0.tv_nsec) / 1e6);
    }
    pthread_mutex_unlock(&sb_gc_world_mu);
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
    atomic_store(&spacebound_gc_stop, 1);
    sb_gc_await_stop();
    return 1;
}

static void sb_gc_resume_world(void) {
    sb_gc_collecting = 0;
    atomic_store(&spacebound_gc_stop, 0);
    pthread_cond_broadcast(&sb_gc_world_cv);
    pthread_mutex_unlock(&sb_gc_world_mu);
}

// Count malloc memory owned by a heap object toward the next collection.
static void sb_gc_note_external(size_t bytes) {
    atomic_fetch_add_explicit(&sb_gc_since, bytes, memory_order_relaxed);
}

// Zeroed memory of `kind`, or NULL when the system is out of memory.
static void *sb_gc_alloc(size_t size, int kind) {
    sb_gc_check();
    if (sb_gc_enabled) {
        if (sb_gc_stress && __atomic_add_fetch(&sb_gc_stress_count, 1, __ATOMIC_RELAXED) % sb_gc_stress == 0) {
            sb_gc_collect();
        } else if (atomic_load_explicit(&sb_gc_since, memory_order_relaxed) >= sb_gc_threshold) {
            sb_gc_collect();
        }
    }
    if (size == 0) {
        size = 1;
    }
    void *p = NULL;
    for (int attempt = 0; attempt < 2 && !p; attempt++) {
        if (attempt > 0) {
            sb_gc_collect();
        }
        // Only a running thread can start another, so a lone thread cannot
        // become one of two during this call.
        int locked = atomic_load(&sb_gc_multi) > 1;
        if (locked) {
            pthread_mutex_lock(&sb_gc_heap_mu);
        }
        p = size <= SB_GC_SMALL_MAX ? sb_gc_alloc_small(size, kind) : sb_gc_alloc_large(size, kind);
        if (locked) {
            pthread_mutex_unlock(&sb_gc_heap_mu);
        }
    }
    atomic_fetch_add_explicit(&sb_gc_since, size, memory_order_relaxed);
    return p;
}

// SPACEBOUND_GC=0 turns collection off, SPACEBOUND_GC_LOG=1 reports each one,
// and SPACEBOUND_GC_STRESS=N collects every N allocations.
static void sb_gc_start(void *stack_base) {
    const char *off = getenv("SPACEBOUND_GC");
    const char *log = getenv("SPACEBOUND_GC_LOG");
    const char *stress = getenv("SPACEBOUND_GC_STRESS");
    sb_gc_log = log && strcmp(log, "0") != 0;
    sb_gc_stress = stress ? strtol(stress, NULL, 10) : 0;
    if (sb_gc_stress < 0) {
        sb_gc_stress = 0;
    }
    sb_gc_enabled = !(off && strcmp(off, "0") == 0);
    if (!sb_gc_self) {
        sb_gc_thread_begin(sb_gc_add_thread(NULL), stack_base);
    }
}

#endif
