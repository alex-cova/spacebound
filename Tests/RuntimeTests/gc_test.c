// Unit test for the collector core, run by scripts/check-gc.sh. Only the
// registered root and the reference graph keep objects alive here: the test
// thread's stack is not scanned, so results do not depend on stray words.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "sb_gc.h"

typedef struct node {
    void *cls; // unused; stands in for the class pointer
    struct node *next;
    struct node *other;
    int64_t value;
} node_t;

static void *root;
static void *weak_key, *weak_value;
static int weak_marked;
static int released;
static int failures;

static void sb_gc_scan_object(void *obj, size_t cell) {
    sb_gc_mark_range((char *)obj + sizeof(void *), (char *)obj + cell);
}

static void sb_gc_mark_roots(void) {
    sb_gc_mark((uintptr_t)root);
}

static int sb_gc_mark_weak(void) {
    if (!weak_key || weak_marked || !sb_gc_is_live(weak_key)) {
        return 0;
    }
    weak_marked = 1;
    sb_gc_mark((uintptr_t)weak_value);
    return 1;
}

static void sb_gc_clear_weak(void) {
    if (!weak_marked) {
        weak_key = weak_value = NULL;
    }
    weak_marked = 0;
}

static void sb_gc_release(void *obj) {
    (void)obj;
    released++;
}

static void check(int ok, const char *what) {
    if (!ok) {
        printf("FAIL %s\n", what);
        failures++;
    }
}

static void *start_of(void *p) {
    sb_gc_chunk_t *c;
    size_t i;
    return sb_gc_find((uintptr_t)p, &c, &i);
}

// Collect with nothing but `root` as a root.
static void collect(void) {
    sb_gc_self->stack_base = NULL;
    sb_gc_collect();
}

static int all_zero(const char *p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        if (p[i]) {
            return 0;
        }
    }
    return 1;
}

static size_t chunk_count(void) {
    size_t n = 0;
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        n++;
    }
    return n;
}

static void test_cells(void) {
    int zero = 1, aligned = 1, lookup = 1;
    // Twice: the second pass reuses cells the first one dirtied.
    for (int pass = 0; pass < 2; pass++) {
        for (size_t size = 1; size < 300000; size += size / 7 + 1) {
            char *p = sb_gc_alloc(size, SB_GC_ATOMIC);
            zero &= all_zero(p, size);
            aligned &= ((uintptr_t)p & 15) == 0;
            lookup &= start_of(p) == p && start_of(p + size / 2) == p && start_of(p + size - 1) == p;
            memset(p, 0xAB, size);
        }
        collect();
    }
    check(zero, "memory is zeroed");
    check(aligned, "cells are 16-byte aligned");
    check(lookup, "start, interior, and last byte find the object");
    int local = 0;
    check(!start_of(&local) && !start_of(NULL) && !start_of((void *)~(uintptr_t)0) && !start_of(&root),
        "addresses outside the heap find nothing");
    check(sb_gc_live == 0, "everything unreachable was freed");
}

static void test_graph(void) {
    node_t *a = sb_gc_alloc(sizeof(node_t), SB_GC_OBJECT);
    node_t *b = sb_gc_alloc(sizeof(node_t), SB_GC_OBJECT);
    node_t *dead = sb_gc_alloc(sizeof(node_t), SB_GC_OBJECT);
    a->next = b;
    b->next = a;
    dead->next = a;
    dead->other = dead;
    root = &b->value; // interior
    collect();
    check(start_of(a) == a && start_of(b) == b, "a cycle reached by an interior pointer survives");
    check(!start_of(dead), "an unreachable cycle is freed");

    void **refs = sb_gc_alloc(100 * sizeof(void *), SB_GC_REFS);
    void **hidden = sb_gc_alloc(100 * sizeof(void *), SB_GC_ATOMIC);
    refs[0] = hidden;
    refs[99] = a;
    a->next = NULL;
    hidden[0] = b;
    root = refs;
    collect();
    check(start_of(a) == a && start_of(hidden) == hidden, "every word of a reference buffer is scanned");
    check(!start_of(b), "atomic memory keeps nothing alive");
    root = NULL;
    collect();
    check(sb_gc_live == 0, "dropping the root frees the graph");
}

static void test_long_list(void) {
    const int n = 1000000;
    sb_gc_enabled = 0; // the list head is only in a local while it grows
    node_t *head = NULL;
    for (int i = 0; i < n; i++) {
        node_t *fresh = sb_gc_alloc(sizeof(node_t), SB_GC_OBJECT);
        fresh->next = head;
        fresh->value = i;
        head = fresh;
    }
    sb_gc_enabled = 1;
    root = head;
    collect();
    int count = 0;
    for (node_t *p = root; p; p = p->next) {
        count += p->value == n - 1 - count;
    }
    check(count == n, "a million-node list is marked without recursion");
    root = NULL;
    collect();

    size_t before = chunk_count();
    sb_gc_enabled = 0;
    for (int i = 0; i < n; i++) {
        sb_gc_alloc(sizeof(node_t), SB_GC_ATOMIC);
    }
    sb_gc_enabled = 1;
    check(chunk_count() == before, "freed chunks are reused, also for another kind");
    collect();
}

static void test_weak_and_native(void) {
    weak_key = sb_gc_alloc(sizeof(node_t), SB_GC_OBJECT);
    weak_value = sb_gc_alloc(sizeof(node_t), SB_GC_OBJECT);
    void *value = weak_value;
    root = weak_key;
    collect();
    check(weak_key && start_of(value) == value, "a live weak key keeps its value");
    root = value;
    collect();
    check(!weak_key, "an entry whose key died is dropped");

    root = sb_gc_alloc(64, SB_GC_NATIVE);
    sb_gc_alloc(64, SB_GC_NATIVE);
    released = 0;
    collect();
    check(released == 1, "a dead native object is released once");
    root = NULL;
    collect();
    collect();
    check(released == 2, "a freed native object is not released again");
}

static void test_large(void) {
    char *p = sb_gc_alloc((size_t)3 << 20, SB_GC_ATOMIC);
    root = p + ((size_t)2 << 20);
    collect();
    check(start_of(p) == p, "a pointer into a later chunk keeps a large object");
    root = NULL;
    collect();
    check(!start_of(p), "a dead large object is unmapped");
}

int main(void) {
    setenv("SPACEBOUND_GC", "1", 1);
    unsetenv("SPACEBOUND_GC_STRESS");
    unsetenv("SPACEBOUND_GC_LOG");
    sb_gc_start(NULL);
    test_cells();
    test_graph();
    test_long_list();
    test_weak_and_native();
    test_large();
    if (failures) {
        return 1;
    }
    puts("collector core tests passed");
    return 0;
}
