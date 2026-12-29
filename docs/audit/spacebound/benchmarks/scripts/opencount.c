// Counts open(2) calls of a process by path, and reports the paths opened most
// often plus totals by file extension. Audit tooling only.
//
//   clang -O2 -dynamiclib -o opencount.dylib opencount.c
//   OPENCOUNT_OUT=/tmp/opens.txt DYLD_INSERT_LIBRARIES=$PWD/opencount.dylib <command>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define SLOTS 65536
static char *paths[SLOTS];
static unsigned counts[SLOTS];
static unsigned long long total_opens, total_stats;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static unsigned long hash(const char *s) {
    unsigned long h = 1469598103934665603UL;
    while (*s) h = (h ^ (unsigned char)*s++) * 1099511628211UL;
    return h;
}

static void note(const char *path) {
    if (!path) return;
    pthread_mutex_lock(&lock);
    total_opens++;
    unsigned long i = hash(path) & (SLOTS - 1);
    for (unsigned probe = 0; probe < SLOTS; probe++, i = (i + 1) & (SLOTS - 1)) {
        if (!paths[i]) { paths[i] = strdup(path); counts[i] = 1; break; }
        if (strcmp(paths[i], path) == 0) { counts[i]++; break; }
    }
    pthread_mutex_unlock(&lock);
}

static int my_open(const char *path, int flags, ...) {
    mode_t mode = 0;
    if (flags & O_CREAT) { va_list ap; va_start(ap, flags); mode = (mode_t)va_arg(ap, int); va_end(ap); }
    note(path);
    return open(path, flags, mode);
}
static int my_stat(const char *path, struct stat *st) {
    __atomic_fetch_add(&total_stats, 1, __ATOMIC_RELAXED);
    return stat(path, st);
}
static int my_lstat(const char *path, struct stat *st) {
    __atomic_fetch_add(&total_stats, 1, __ATOMIC_RELAXED);
    return lstat(path, st);
}

typedef struct { const void *replacement; const void *replacee; } interpose_t;
__attribute__((used)) static const interpose_t interposers[] __attribute__((section("__DATA,__interpose"))) = {
    {(const void *)my_open, (const void *)open},
    {(const void *)my_stat, (const void *)stat},
    {(const void *)my_lstat, (const void *)lstat},
};

__attribute__((destructor)) static void report(void) {
    const char *out = getenv("OPENCOUNT_OUT");
    FILE *f = out ? fopen(out, "a") : stderr;
    if (!f) return;
    unsigned long long distinct = 0;
    unsigned long long by_ext_count[16] = {0};
    const char *exts[] = {".class", ".jmod", ".jar", ".ll", ".o", ".json", ".txt", ".bin", ".c", ".h", ".java", "other"};
    for (unsigned i = 0; i < SLOTS; i++) {
        if (!paths[i]) continue;
        distinct++;
        int k = 11;
        for (int e = 0; e < 11; e++) {
            size_t n = strlen(paths[i]), m = strlen(exts[e]);
            if (n >= m && strcmp(paths[i] + n - m, exts[e]) == 0) { k = e; break; }
        }
        by_ext_count[k] += counts[i];
    }
    fprintf(f, "pid %d opens %llu distinct %llu stat+lstat %llu\n", getpid(), total_opens, distinct, total_stats);
    for (int e = 0; e < 12; e++) if (by_ext_count[e]) fprintf(f, "  ext %-7s %llu opens\n", exts[e], by_ext_count[e]);
    // Paths opened more than twice.
    for (unsigned i = 0; i < SLOTS; i++)
        if (paths[i] && counts[i] > 2) fprintf(f, "  x%-5u %s\n", counts[i], paths[i]);
    if (out) fclose(f);
}
