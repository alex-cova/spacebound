// Startup/wall-time harness for the runtime audit.
//
//   runner N [--quiet] cmd [args...]
//
// Runs the command N times (stdout and stderr to /dev/null unless --show),
// measuring wall time with CLOCK_MONOTONIC around posix_spawn + wait4 and the
// child's peak RSS from wait4's rusage (bytes on macOS, KiB on Linux).
// Prints one line per run and a summary line:
//   SUMMARY runs=N wall_ms median=.. min=.. max=.. rss_kib median=.. min=.. max=..
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <fcntl.h>
#include <unistd.h>

extern char **environ;

static int cmp_d(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "usage: runner N [--show] cmd [args...]\n");
        return 2;
    }
    int n = atoi(argv[1]);
    int first = 2;
    int show = 0;
    if (strcmp(argv[first], "--show") == 0) {
        show = 1;
        first++;
    }
    double *wall = calloc((size_t)n, sizeof(double));
    double *rss = calloc((size_t)n, sizeof(double));
    for (int i = 0; i < n; i++) {
        posix_spawn_file_actions_t fa;
        posix_spawn_file_actions_init(&fa);
        if (!show) {
            posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
            posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
        }
        struct timespec t0, t1;
        pid_t pid;
        clock_gettime(CLOCK_MONOTONIC, &t0);
        if (posix_spawn(&pid, argv[first], &fa, NULL, &argv[first], environ) != 0) {
            perror("posix_spawn");
            return 1;
        }
        int status;
        struct rusage ru;
        if (wait4(pid, &status, 0, &ru) < 0) {
            perror("wait4");
            return 1;
        }
        clock_gettime(CLOCK_MONOTONIC, &t1);
        posix_spawn_file_actions_destroy(&fa);
        wall[i] = (double)(t1.tv_sec - t0.tv_sec) * 1e3 + (double)(t1.tv_nsec - t0.tv_nsec) / 1e6;
#ifdef __APPLE__
        rss[i] = (double)ru.ru_maxrss / 1024.0;
#else
        rss[i] = (double)ru.ru_maxrss;
#endif
        printf("run %d wall_ms=%.3f rss_kib=%.0f status=%d\n", i, wall[i], rss[i],
               WIFEXITED(status) ? WEXITSTATUS(status) : -1);
    }
    qsort(wall, (size_t)n, sizeof(double), cmp_d);
    qsort(rss, (size_t)n, sizeof(double), cmp_d);
    double wm = n % 2 ? wall[n / 2] : (wall[n / 2 - 1] + wall[n / 2]) / 2;
    double rm = n % 2 ? rss[n / 2] : (rss[n / 2 - 1] + rss[n / 2]) / 2;
    printf("SUMMARY runs=%d wall_ms median=%.3f min=%.3f max=%.3f rss_kib median=%.0f min=%.0f max=%.0f\n", n, wm,
           wall[0], wall[n - 1], rm, rss[0], rss[n - 1]);
    return 0;
}
