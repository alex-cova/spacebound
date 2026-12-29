// Counts heap allocations of a process (and of every process that inherits
// DYLD_INSERT_LIBRARIES). Audit tooling only; not production code.
//
//   clang -O2 -dynamiclib -o malloccount.dylib malloccount.c
//   MALLOCCOUNT_OUT=/tmp/counts.txt DYLD_INSERT_LIBRARIES=$PWD/malloccount.dylib <command>
//
// At exit each process appends one line: pid, program, malloc-family calls,
// requested bytes, free calls. Interposing via __DATA,__interpose keeps the
// real allocator; counters are relaxed atomics.
#include <malloc/malloc.h>
#include <malloc/_malloc_type.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static _Atomic unsigned long long n_alloc, n_bytes, n_free;

static void *my_malloc(size_t size) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, size, memory_order_relaxed);
    return malloc(size);
}
static void *my_calloc(size_t count, size_t size) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, count * size, memory_order_relaxed);
    return calloc(count, size);
}
static void *my_realloc(void *p, size_t size) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, size, memory_order_relaxed);
    return realloc(p, size);
}
static void *my_malloc_zone_malloc(malloc_zone_t *zone, size_t size) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, size, memory_order_relaxed);
    return malloc_zone_malloc(zone, size);
}
static int my_posix_memalign(void **out, size_t align, size_t size) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, size, memory_order_relaxed);
    return posix_memalign(out, align, size);
}
static void *my_type_malloc(size_t size, malloc_type_id_t t) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, size, memory_order_relaxed);
    return malloc_type_malloc(size, t);
}
static void *my_type_calloc(size_t count, size_t size, malloc_type_id_t t) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, count * size, memory_order_relaxed);
    return malloc_type_calloc(count, size, t);
}
static void *my_type_realloc(void *p, size_t size, malloc_type_id_t t) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, size, memory_order_relaxed);
    return malloc_type_realloc(p, size, t);
}
static void *my_type_zone_malloc(malloc_zone_t *zone, size_t size, malloc_type_id_t t) {
    atomic_fetch_add_explicit(&n_alloc, 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&n_bytes, size, memory_order_relaxed);
    return malloc_type_zone_malloc(zone, size, t);
}
static void my_free(void *p) {
    if (p) atomic_fetch_add_explicit(&n_free, 1, memory_order_relaxed);
    free(p);
}

typedef struct { const void *replacement; const void *replacee; } interpose_t;
__attribute__((used)) static const interpose_t interposers[] __attribute__((section("__DATA,__interpose"))) = {
    {(const void *)my_malloc, (const void *)malloc},
    {(const void *)my_calloc, (const void *)calloc},
    {(const void *)my_realloc, (const void *)realloc},
    {(const void *)my_malloc_zone_malloc, (const void *)malloc_zone_malloc},
    {(const void *)my_posix_memalign, (const void *)posix_memalign},
    {(const void *)my_free, (const void *)free},
    {(const void *)my_type_malloc, (const void *)malloc_type_malloc},
    {(const void *)my_type_calloc, (const void *)malloc_type_calloc},
    {(const void *)my_type_realloc, (const void *)malloc_type_realloc},
    {(const void *)my_type_zone_malloc, (const void *)malloc_type_zone_malloc},
};

__attribute__((destructor)) static void report(void) {
    const char *path = getenv("MALLOCCOUNT_OUT");
    char name[1024] = {0};
    FILE *self = fopen("/dev/null", "r");
    if (self) fclose(self);
    extern int *_NSGetArgc(void);
    extern char ***_NSGetArgv(void);
    char **argv = *_NSGetArgv();
    if (argv && argv[0]) strncpy(name, argv[0], sizeof name - 1);
    FILE *f = path ? fopen(path, "a") : stderr;
    if (!f) return;
    fprintf(f, "%d\t%s\tallocs=%llu\tbytes=%llu\tfrees=%llu\n", getpid(), name,
            (unsigned long long)n_alloc, (unsigned long long)n_bytes, (unsigned long long)n_free);
    if (path) fclose(f);
}
