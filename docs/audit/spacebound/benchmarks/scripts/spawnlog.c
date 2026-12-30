// Logs every process that a program starts, with the time since it loaded.
//   clang -dynamiclib -o spawnlog.dylib spawnlog.c
//   SPAWNLOG=out.txt DYLD_INSERT_LIBRARIES=$PWD/spawnlog.dylib spacebound build ...
// Children inherit the variables, so their own processes are logged too.
#include <mach/mach_time.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static uint64_t started;
__attribute__((constructor)) static void init(void) { started = mach_absolute_time(); }

static double now_ms(void) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    return (double)(mach_absolute_time() - started) * base.numer / base.denom / 1e6;
}

static void record(const char *what, const char *path, char *const argv[]) {
    const char *file = getenv("SPAWNLOG");
    FILE *out = file ? fopen(file, "a") : NULL;
    if (!out) return;
    fprintf(out, "%d %.1f %s %s", getpid(), now_ms(), what, path);
    for (int i = 1; argv && argv[i] && i < 4; i++) fprintf(out, " %s", argv[i]);
    fputc('\n', out);
    fclose(out);
}

static int my_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *actions,
                    const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    record("spawn", path, argv);
    return posix_spawn(pid, path, actions, attr, argv, envp);
}

static int my_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *actions,
                     const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    record("spawnp", file, argv);
    return posix_spawnp(pid, file, actions, attr, argv, envp);
}

static pid_t my_waitpid(pid_t pid, int *status, int options) {
    pid_t got = waitpid(pid, status, options);
    if (got > 0 && !(options & WNOHANG)) {
        char number[32];
        snprintf(number, sizeof number, "%d", got);
        record("waited", number, NULL);
    }
    return got;
}

#define INTERPOSE(replacement, original) \
    __attribute__((used)) static const struct { const void *a, *b; } pair_##original \
    __attribute__((section("__DATA,__interpose"))) = {(const void *)replacement, (const void *)original};
INTERPOSE(my_spawn, posix_spawn)
INTERPOSE(my_spawnp, posix_spawnp)
INTERPOSE(my_waitpid, waitpid)
