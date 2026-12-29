// What the pending-exception check after a call costs when the flag is a
// _Thread_local (as spacebound_pending is) versus a plain global, on the same
// machine. Mirrors the generated pattern: call, then load the flag and branch.
//   clang -O2 tlv_bench.c -o tlv_bench && ./tlv_bench
#include <stdio.h>
#include <time.h>

_Thread_local int pending_tls;
int pending_global;

__attribute__((noinline)) int callee(int x) { return x + 1; }

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1e9 + t.tv_nsec;
}

int main(void) {
    const long n = 500000000L;
    int acc = 0;
    double t0 = now();
    for (long i = 0; i < n; i++) {
        acc = callee(acc);
    }
    double t1 = now();
    for (long i = 0; i < n; i++) {
        acc = callee(acc);
        if (__builtin_expect(pending_global, 0)) break;
    }
    double t2 = now();
    for (long i = 0; i < n; i++) {
        acc = callee(acc);
        if (__builtin_expect(pending_tls, 0)) break;
    }
    double t3 = now();
    printf("case=call_only ns_per_iter=%.3f\n", (t1 - t0) / n);
    printf("case=call_plus_global_flag ns_per_iter=%.3f\n", (t2 - t1) / n);
    printf("case=call_plus_tls_flag ns_per_iter=%.3f checksum=%d\n", (t3 - t2) / n, acc);
    return 0;
}
