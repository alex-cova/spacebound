// Unit test for the collector core, run by scripts/check-gc.sh. Only the
// registered root and the reference graph keep objects alive here: the test
// thread's stack is not scanned, so results do not depend on stray words.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#define SB_GC_TESTING // sb_gc_test_map_limit
// Stalls a thread between the two steps of entering or leaving a safe region,
// where the collector must not miss it. See SB_GC_RACE in sb_gc.h.
#include <errno.h>
#include <sched.h>
#include <stdlib.h>
#include <unistd.h>
static _Thread_local unsigned race_seed = 1;
static int races; // stall now
static _Thread_local int stall_until_stop; // in the next transition
static int stop_has_begun(void);

// Ends the test when it hangs. A sanitizer needs more time: GC_TEST_SLOW=10.
static void watchdog(unsigned seconds) {
    const char *slow = getenv("GC_TEST_SLOW");
    alarm(seconds * (slow ? (unsigned)atoi(slow) : 1));
}
static void race(void) {
    if (stall_until_stop) {
        int saved = errno;
        stall_until_stop = 0;
        while (!stop_has_begun()) {
            sched_yield();
        }
        usleep(2000); // until the collector waits for this thread
        errno = saved;
        return;
    }
    if (!races) {
        return;
    }
    int saved = errno; // the test below is of the collector's code, not of this
    race_seed = race_seed * 1103515245u + 12345u;
    switch (race_seed >> 16 & 15) {
    case 0: usleep(20); break;
    case 1: case 2: case 3: sched_yield(); break;
    default: break;
    }
    errno = saved;
}
#define SB_GC_RACE() race()

#include "sb_gc.h"

static int stop_has_begun(void) {
    return atomic_load(&sb_gc_collecting);
}
#include <unistd.h>

typedef struct node {
    void *cls; // unused; stands in for the class pointer
    struct node *next;
    struct node *other;
    int64_t value;
} node_t;

static void *root;
static void *weak_key, *weak_value;
static int weak_marked;
static void *pinned_key;
static int released;
static int failures;

static void sb_gc_scan_object(void *obj, size_t cell) {
    sb_gc_visit_range((char *)obj + sizeof(void *), (char *)obj + cell);
}

static void sb_gc_scan_part(void *obj, size_t cell, const char *from, const char *to) {
    (void)cell;
    sb_gc_visit_range(from > (char *)obj ? from : (char *)obj + sizeof(void *), to);
}

static const char *sb_gc_name(void *obj) {
    (void)obj;
    return "a node";
}

static void sb_gc_mark_roots(void) {
    sb_gc_visit(&root);
}

static int sb_gc_mark_weak(void) {
    if (!weak_key || weak_marked || !sb_gc_is_live(weak_key)) {
        return 0;
    }
    weak_marked = 1;
    sb_gc_visit(&weak_value);
    return 1;
}

static void sb_gc_clear_weak(void) {
    if (!weak_marked) {
        weak_key = weak_value = NULL;
    }
    weak_marked = 0;
}

static void sb_gc_pin_keys(void) {
    sb_gc_pin(pinned_key);
}

static void sb_gc_visit_weak(void) {
    sb_gc_visit(&weak_key);
    sb_gc_visit(&weak_value);
}

static void sb_gc_release(void *obj) {
    (void)obj;
    released++;
}

static void sb_gc_forget_young(void) {}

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

static void collect_young(void) {
    sb_gc_self->stack_base = NULL;
    atomic_store(&sb_gc_want_full, 0);
    sb_gc_collect_some();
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
            aligned &= ((uintptr_t)p & 7) == 0;
            lookup &= start_of(p) == p && start_of(p + size / 2) == p && start_of(p + size - 1) == p;
            memset(p, 0xAB, size);
        }
        collect();
    }
    check(zero, "memory is zeroed");
    check(aligned, "cells are 8-byte aligned");
    check(lookup, "start, interior, and last byte find the object");
    int local = 0;
    check(!start_of(&local) && !start_of(NULL) && !start_of((void *)~(uintptr_t)0) && !start_of(&root),
        "addresses outside the heap find nothing");
    check(sb_gc_live == 0, "everything unreachable was freed");
}

// Each size gets the smallest class that holds it, and the 24-, 40- and
// 56-byte classes hold objects of 3, 5 and 7 words.
static void test_classes(void) {
    int smallest = 1;
    for (size_t size = 1; size <= SB_GC_SMALL_MAX; size++) {
        int k = sb_gc_class_for(size);
        smallest &= k < SB_GC_NSIZES && sb_gc_sizes[k] >= size && (k == 0 || sb_gc_sizes[k - 1] < size);
    }
    check(smallest, "a size maps to the smallest class that holds it");
    int exact = 1;
    for (size_t size = 8; size <= 64; size += 8) {
        char *p = sb_gc_alloc(size, SB_GC_OBJECT);
        sb_gc_chunk_t *c = sb_gc_chunk_of((uintptr_t)p);
        exact &= c && c->cell == (size < 16 ? 16 : size);
    }
    check(exact, "objects of 16 to 64 bytes take cells of their size");
    for (int k = 1; k < SB_GC_NSIZES; k++) {
        check(sb_gc_sizes[k] % SB_GC_CLASS_STEP == 0 && sb_gc_sizes[k] > sb_gc_sizes[k - 1], "sizes grow in 8-byte units");
    }
    collect();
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

static node_t *new_node(void) {
    return sb_gc_alloc(sizeof(node_t), SB_GC_OBJECT);
}

static void test_young(void) {
    node_t *old = root = new_node();
    collect();
    // An old object, and one that dies old.
    old->next = new_node();
    sb_gc_touch(&old->next);
    node_t *young = old->next, *dead = new_node();
    collect_young();
    check(start_of(young) == young, "a store in an old object with a card keeps a young one");
    check(*sb_gc_card(&old->next) == 0, "a young collection cleans the dirty cards it read");
    check(!start_of(dead), "a young collection frees a dead young object");
    old->next = NULL;
    collect_young();
    check(start_of(young) == young, "a young collection leaves old objects alone");
    collect();
    check(!start_of(young), "a full collection frees a dead old object");

    // Without a card, only a full collection would find it.
    old->next = new_node();
    young = old->next;
    int verify = sb_gc_verify;
    sb_gc_verify = 0;
    collect_young();
    sb_gc_verify = verify;
    check(!start_of(young), "a young collection does not look at clean old objects");
    old->next = NULL;

    // An array over many cards: the last reference is far from its start.
    size_t length = 200000;
    void **large = root = sb_gc_alloc(length * sizeof(void *), SB_GC_OBJECT);
    void **middle = large[1] = sb_gc_alloc(1000 * sizeof(void *), SB_GC_OBJECT);
    collect();
    large[length - 1] = new_node();
    sb_gc_touch(&large[length - 1]);
    middle[999] = new_node();
    sb_gc_touch(&middle[999]);
    collect_young();
    check(start_of(large[length - 1]) && start_of(middle[999]), "cards find the changed end of an old array");
    collect_young();
    check(start_of(large[length - 1]) && start_of(middle[999]), "what a young collection kept is old");

    // The runtime writes its own structs and buffers without cards.
    void **refs = root = sb_gc_alloc(40 * sizeof(void *), SB_GC_REFS);
    node_t *plain = refs[0] = sb_gc_alloc(sizeof(node_t), SB_GC_STRUCT);
    collect();
    refs[39] = new_node();
    plain->next = new_node();
    collect_young();
    check(start_of(refs[39]) && start_of(plain->next), "old structs and buffers are always scanned");

    // An object that a stack pointed to can still change without a card.
    root = NULL;
    void *stack[1] = {new_node()};
    node_t *held = stack[0];
    sb_gc_self->stack_base = (char *)(stack + 1);
    sb_gc_self->stack_top = stack;
    sb_gc_collect();
    root = held;
    held->next = new_node();
    collect_young();
    check(start_of(held) && start_of(held->next), "an object on a stack is scanned once more");
    root = NULL;
    collect();
    check(sb_gc_live == 0, "nothing old is left");
}

// Keep one node of every 100 in a list, and drop the others.
static node_t *sparse_list(int kept) {
    node_t *head = NULL;
    sb_gc_enabled = 0;
    for (int i = 0; i < kept * 100; i++) {
        node_t *n = new_node();
        n->value = i;
        if (i % 100 == 0) {
            n->next = head;
            head = n;
        }
    }
    sb_gc_enabled = 1;
    return head;
}

static int is_sparse_list(node_t *p, int kept) {
    for (int i = kept - 1; i >= 0; i--, p = p->next) {
        if (!p || start_of(p) != p || p->value != i * 100) {
            return 0;
        }
    }
    return !p;
}

static size_t busy_chunks(void) {
    size_t n = 0;
    for (sb_gc_chunk_t *c = sb_gc_chunks; c; c = c->next) {
        n += c->live != 0;
    }
    return n;
}

static void test_moving(void) {
    const int kept = 20000; // two and a half chunks of them, spread over 250
    sb_gc_moves = 1;
    root = NULL;
    collect();
    for (int young = 0; young < 2; young++) {
        node_t *before = root = sparse_list(kept);
        if (young) {
            collect_young();
        } else {
            collect();
        }
        check(root != before && !start_of(before), "survivors leave a chunk that is nearly empty");
        check(is_sparse_list(root, kept), "references follow the survivors");
        check(busy_chunks() < 8, "survivors share a few chunks");
    }

    // An old object refers to new ones, by a card.
    node_t *old = root;
    node_t *fresh = sparse_list(kept);
    old->other = fresh;
    sb_gc_touch(&old->other);
    collect_young();
    check(root == old, "a young collection leaves old objects in place");
    check(old->other != fresh && is_sparse_list(old->other, kept), "a card finds a reference to correct");

    // A young update corrects only the places that marking noted. With the
    // check on, a full update afterwards aborts at any place still wrong.
    int verify = sb_gc_verify;
    sb_gc_verify = 1;
    void **refs = sb_gc_alloc(4 * sizeof(void *), SB_GC_REFS);
    node_t *plain = sb_gc_alloc(sizeof(node_t), SB_GC_STRUCT);
    old->next = (node_t *)refs;
    refs[3] = plain;
    sb_gc_touch(&old->next);
    collect_young();
    node_t *a = sparse_list(kept), *b = sparse_list(kept), *d = sparse_list(kept);
    refs[0] = a; // an old buffer, written without a card; it pins the head
    plain->other = b; // an old struct, written without a card
    old->other = d;
    sb_gc_touch(&old->other);
    weak_key = refs;
    weak_value = sparse_list(1);
    collect_young();
    check(refs[0] == a && is_sparse_list(refs[0], kept), "an old buffer pins what it refers to");
    check(plain->other != b && is_sparse_list(plain->other, kept), "a young update corrects an old struct");
    check(old->other != d && is_sparse_list(old->other, kept), "a young update corrects a carded old object");
    check(start_of(weak_value) == weak_value && ((node_t *)weak_value)->value == 0, "a young update corrects weak tables");
    collect_young();
    check(is_sparse_list(refs[0], kept) && is_sparse_list(plain->other, kept), "young moves keep lists intact");
    weak_key = weak_value = NULL;
    old->next = NULL;
    sb_gc_verify = verify;

    // Pinned objects stay, and so do those that share their chunk.
    void *stack[1];
    root = NULL;
    collect();
    node_t *list = root = sparse_list(kept);
    node_t *third = list->next->next;
    stack[0] = &third->value;
    sb_gc_self->stack_base = (char *)(stack + 1);
    sb_gc_self->stack_top = stack;
    sb_gc_collect();
    check(is_sparse_list(root, kept), "references to pinned and moved objects are both right");
    check(start_of(third) == third && third->value == (kept - 3) * 100, "an object that a stack points into stays");
    sb_gc_self->stack_base = NULL;
    sb_gc_chunk_t *pinned = sb_gc_chunk_of((uintptr_t)third);
    collect();
    int clear = !pinned->pinned;
    for (size_t w = 0; w < SB_GC_WORDS; w++) {
        clear &= pinned->pin[w] == 0;
    }
    check(clear, "a pin lasts for one collection");
    pinned_key = sparse_list(1);
    collect();
    check(sb_gc_live == (size_t)kept * sizeof(node_t), "a pin keeps nothing alive");
    pinned_key = NULL;
    list = root = sparse_list(kept);
    node_t *last = list;
    while (last->next) {
        last = last->next;
    }
    sb_gc_stay(last);
    for (int i = 0; i < 3; i++) {
        collect();
    }
    check(start_of(last) == last && is_sparse_list(root, kept), "an object that must stay does");

    // The keys and values of weak tables.
    list = root = sparse_list(kept);
    weak_key = list->next;
    weak_value = sparse_list(1);
    void *value = weak_value;
    collect();
    check(weak_key == ((node_t *)root)->next && weak_value != value, "weak tables follow the objects");
    root = weak_key = weak_value = NULL;
    collect();
    check(sb_gc_live == 0, "nothing is left after moving");
    sb_gc_moves = 0;
}

// Marking on several threads: every object is found, and a young collection
// that moves still corrects every reference, from the places that the serial
// root and card passes noted and the objects that each marker scanned.
static void test_parallel(void) {
    int workers = sb_gc_worker_count, verify = sb_gc_verify;
    size_t least = sb_gc_parallel_min;
    sb_gc_worker_count = 4;
    sb_gc_parallel_min = 1;
    enum { width = 512, kept = 4 };
    root = NULL;
    collect();
    // The first word stands in for the class pointer, which scans skip.
    void **fan = root = sb_gc_alloc((width + 1) * sizeof(void *), SB_GC_OBJECT);
    fan++;
    sb_gc_enabled = 0;
    for (int i = 0; i < width; i++) {
        node_t *n = new_node();
        n->value = i;
        n->next = new_node();
        n->next->value = -i;
        fan[i] = n;
    }
    sb_gc_enabled = 1;
    collect();
    check(sb_gc_markers > 1, "a wide graph is marked on several threads");
    int ok = 1;
    for (int i = 0; i < width; i++) {
        node_t *n = fan[i];
        ok &= start_of(n) == n && n->value == i && start_of(n->next) == n->next && n->next->value == -i;
    }
    check(ok, "parallel marking keeps every object");
    check(sb_gc_live == sb_gc_chunk_of((uintptr_t)fan)->cell + 2 * width * sizeof(node_t), "parallel marking keeps nothing else");

    sb_gc_moves = 1;
    sb_gc_verify = 1; // a young check, and a full update that aborts at any stale place
    node_t *before[width];
    for (int i = 0; i < width; i++) {
        before[i] = sparse_list(kept);
        fan[i] = before[i];
        sb_gc_touch(&fan[i]);
    }
    collect_young();
    check(sb_gc_markers > 1, "a young collection marks on several threads");
    int moved = 0;
    ok = 1;
    for (int i = 0; i < width; i++) {
        moved += fan[i] != before[i];
        ok &= is_sparse_list(fan[i], kept);
    }
    check(ok, "references follow survivors that parallel markers found");
    check(moved > 0, "the young collection moved survivors");
    root = NULL;
    collect();
    check(sb_gc_live == 0, "nothing is left after parallel marking");
    sb_gc_moves = 0;
    sb_gc_verify = verify;
    sb_gc_worker_count = workers;
    sb_gc_parallel_min = least;
}

static void test_old_limit(void) {
    size_t cycles = sb_gc_cycles;
    node_t *head = NULL;
    int full = 0;
    sb_gc_self->stack_base = NULL;
    for (int i = 0; i < 12000000; i++) {
        node_t *n = new_node();
        n->next = i % 3000000 ? head : NULL; // three collections' worth at a time
        root = head = n;
        if (sb_gc_cycles != cycles) {
            cycles = sb_gc_cycles;
            full += !sb_gc_young;
        }
    }
    check(full > 0 && full < 5, "old objects that pile up bring a full collection");
    root = NULL;
    collect();
}

#define WORKERS 4
#define LIST 2000

// Two threads that own cells of one chunk must never get the same one, also
// while others start, finish and collect.
static _Atomic int damaged;

static node_t *numbered_list(int64_t seed) {
    node_t *head = NULL;
    for (int i = 0; i < LIST; i++) {
        size_t extra = (size_t)(i % 5) * 24;
        node_t *n = sb_gc_alloc(sizeof(node_t) + extra, SB_GC_OBJECT);
        damaged |= !all_zero((char *)n, sizeof(node_t) + extra);
        n->next = head;
        n->value = seed + i;
        head = n;
        sb_gc_alloc((size_t)(i % 700), SB_GC_ATOMIC);
    }
    return head;
}

static void *worker(void *arg) {
    sb_gc_thread_t *t = arg;
    void *volatile base = NULL;
    sb_gc_thread_begin(t, (char *)__builtin_frame_address(0) + 2 * sizeof(void *));
    for (int round = 0; round < 40; round++) {
        int64_t seed = (int64_t)(uintptr_t)t + round;
        node_t *volatile list = numbered_list(seed);
        base = list;
        if (round % 10 == 9) {
            sb_gc_collect();
        }
        numbered_list(-1);
        int i = LIST;
        for (node_t *n = base; n; n = n->next) {
            damaged |= n->value != seed + --i;
        }
        damaged |= i != 0;
    }
    sb_gc_remove_thread(t);
    return NULL;
}

static size_t cache_count(void) {
    size_t n = 0;
    for (sb_gc_cache_t *c = sb_gc_caches; c; c = c->next) {
        n++;
    }
    return n;
}

// Running out. Under SPACEBOUND_MAX_HEAP the allocation that does not fit after
// the collections still succeeds and flags the thread. When the system maps
// no more, the reserve gives some chunks, then allocation fails; a later
// collection maps a new reserve.
static void test_exhaustion(void) {
    sb_gc_self->stack_base = NULL;
    collect();
    check(sb_gc_reserve != NULL, "a reserve is mapped at the start");

    sb_gc_max_heap = sb_gc_live + ((size_t)4 << 20);
    node_t *head = NULL;
    size_t made = 0;
    while (!sb_gc_exhausted && made < 10000000) {
        node_t *n = new_node();
        n->next = head;
        root = head = n;
        made++;
    }
    check(sb_gc_exhausted && made > 100000, "a heap limit flags the allocation that does not fit");
    check(sb_gc_used_bytes() <= sb_gc_max_heap + sb_gc_max_heap / 64 + 2 * SB_GC_MAX_QUANTUM,
        "the heap stays near its limit");
    sb_gc_exhausted = 0;
    root = head = NULL;
    collect();
    node_t *after = new_node();
    check(after && !sb_gc_exhausted, "the limit lets allocation go on after a collection");
    sb_gc_max_heap = 0;

    // No more mappings; whatever free chunks the heap has are used first.
    collect();
    sb_gc_test_map_limit = sb_gc_test_mapped;
    made = 0;
    while (!sb_gc_exhausted) {
        node_t *n = new_node();
        if (!n) {
            break;
        }
        n->next = head;
        root = head = n;
        made++;
    }
    check(sb_gc_exhausted && head && sb_gc_reserve == NULL, "the reserve is released when nothing can be mapped");
    sb_gc_exhausted = 0;
    size_t from_reserve = 0;
    node_t *n;
    while ((n = new_node()) != NULL) {
        n->next = head;
        root = head = n;
        from_reserve++;
    }
    size_t cells = (SB_GC_CHUNK_SIZE - SB_GC_HEADER_SIZE) / 32;
    check(sb_gc_exhausted && from_reserve >= (SB_GC_RESERVE_CHUNKS - SB_GC_RESERVE_UNMAPPED - 1) * cells,
        "the reserve becomes heap, and then allocation fails");
    sb_gc_exhausted = 0;
    sb_gc_alarm = 0;

    // Memory comes back, but nothing more can be mapped: free chunks give
    // their address space for a new reserve.
    root = head = NULL;
    collect();
    for (int i = 0; i < 1000; i++) {
        check(new_node() != NULL, "allocation works again after a collection");
    }
    check(sb_gc_reserve != NULL, "and the reserve is mapped again, from free chunks");
    check(!sb_gc_exhausted, "without flagging");
    sb_gc_test_map_limit = 0;
    collect();

    // A request that may fail does not get memory past the heap limit.
    sb_gc_max_heap = sb_gc_live + ((size_t)4 << 20);
    check(sb_gc_alloc_or_fail((size_t)8 << 20, SB_GC_ATOMIC) == NULL && sb_gc_exhausted,
        "a request past the heap limit that may fail gets NULL");
    sb_gc_exhausted = 0;
    check(sb_gc_alloc_or_fail((size_t)1 << 20, SB_GC_ATOMIC) != NULL && !sb_gc_exhausted,
        "one below it gets memory");
    sb_gc_max_heap = 0;
    sb_gc_alarm = 0;
    collect();
}

static void test_threads(void) {
    sb_gc_self->stack_base = NULL;
    for (int batch = 0; batch < 3; batch++) {
        pthread_t threads[WORKERS];
        for (int i = 0; i < WORKERS; i++) {
            if (pthread_create(&threads[i], NULL, worker, sb_gc_add_thread(NULL)) != 0) {
                check(0, "threads start");
                return;
            }
        }
        sb_gc_enter_safe();
        for (int i = 0; i < WORKERS; i++) {
            pthread_join(threads[i], NULL);
        }
        sb_gc_leave_safe();
    }
    check(!damaged, "threads never share a cell, and get zeroed ones");
    check(cache_count() <= WORKERS + 2, "a new thread takes over what a finished one allocated from");
    collect();
    check(sb_gc_live == 0, "cells that threads owned and did not use are free again");
}

// Threads go in and out of safe regions, as around blocking calls, while the
// world is stopped over and over. None may run while it is stopped, and what
// one keeps on its stack survives, moved or not. With and without the lock on
// the way (SPACEBOUND_GC_FAST_SAFE).
static atomic_int world_is_stopped, ran_while_stopped, transients;

static void still_stopped(void) {
    if (atomic_load(&world_is_stopped)) {
        atomic_fetch_add(&ran_while_stopped, 1);
    }
}

static void *blocker(void *arg) {
    sb_gc_thread_t *t = arg;
    void *volatile base = NULL;
    sb_gc_thread_begin(t, (char *)__builtin_frame_address(0) + 2 * sizeof(void *));
    race_seed = (unsigned)(uintptr_t)t;
    for (int round = 0; round < 30; round++) {
        int64_t seed = (int64_t)(uintptr_t)t + round;
        node_t *volatile list = numbered_list(seed);
        base = list;
        for (int call = 0; call < 40; call++) {
            still_stopped();
            sb_gc_enter_safe();
            if (call % 7 == 0) {
                sb_gc_enter_safe(); // one region in another
                sb_gc_leave_safe();
            }
            if (call % 13 == 0) {
                usleep(30);
            }
            errno = call;
            sb_gc_leave_safe();
            if (errno != call) {
                atomic_fetch_add(&transients, 1);
            }
            still_stopped();
            sb_gc_check();
        }
        sb_gc_alloc((size_t)(round * 97 % 4000), SB_GC_ATOMIC);
        int i = LIST;
        for (node_t *n = base; n; n = n->next) {
            damaged |= n->value != seed + --i;
        }
        damaged |= i != 0;
    }
    sb_gc_remove_thread(t);
    return NULL;
}

static atomic_int blockers_left;

static void *counted_blocker(void *arg) {
    blocker(arg);
    atomic_fetch_sub(&blockers_left, 1);
    return NULL;
}

static void test_safe_regions(int fast) {
    sb_gc_self->stack_base = NULL;
    sb_gc_fast_safe = fast; // no other thread now
    sb_gc_moves = 1;
    races = 1;
    damaged = 0;
    atomic_store(&ran_while_stopped, 0);
    atomic_store(&transients, 0);
    watchdog(120); // a lost wakeup hangs
    size_t before = sb_gc_cycles, stops = 0;
    for (int batch = 0; batch < 3; batch++) {
        pthread_t threads[WORKERS];
        atomic_store(&blockers_left, WORKERS);
        for (int i = 0; i < WORKERS; i++) {
            if (pthread_create(&threads[i], NULL, counted_blocker, sb_gc_add_thread(NULL)) != 0) {
                check(0, "threads start");
                return;
            }
        }
        while (atomic_load(&blockers_left) > 0) {
            if (stops++ % 4 == 0) {
                sb_gc_collect();
            } else if (sb_gc_pause_world()) {
                atomic_store(&world_is_stopped, 1);
                usleep(40);
                atomic_store(&world_is_stopped, 0);
                sb_gc_resume_world();
            }
            if (stops % 3 == 0) {
                sched_yield();
            }
        }
        sb_gc_enter_safe();
        for (int i = 0; i < WORKERS; i++) {
            pthread_join(threads[i], NULL);
        }
        sb_gc_leave_safe();
    }
    alarm(0);
    races = 0;
    sb_gc_moves = 0;
    check(!atomic_load(&ran_while_stopped), "no thread runs while the world is stopped");
    check(!atomic_load(&transients), "leaving a safe region keeps errno");
    check(!damaged, "what a blocked thread holds survives");
    check(sb_gc_cycles > before + 10 && stops > 40, "the world stopped often meanwhile");
    check(atomic_load(&sb_gc_running) == 1, "the count of running threads is exact");
}

// The orders that a transition and a stop can take, one thread and one stop at
// a time, so that a missing wakeup or a missing look at the flag shows every
// time: as a hang that the alarm ends, or as a thread that went on.
enum { ENTERS_DURING_STOP, LEAVES_DURING_STOP, LEAVES_AS_STOP_BEGINS, HANDSHAKES };
static int to_thread[2];
static atomic_int handshake, thread_ready, went_on;

static void *partner(void *arg) {
    sb_gc_thread_t *t = arg;
    sb_gc_thread_begin(t, (char *)__builtin_frame_address(0) + 2 * sizeof(void *));
    int order = atomic_load(&handshake);
    char byte;
    if (order == ENTERS_DURING_STOP) {
        atomic_store(&thread_ready, 1);
        while (!stop_has_begun()) {
        }
        usleep(2000); // the collector waits by now
        sb_gc_enter_safe();
        (void)!read(to_thread[0], &byte, 1); // written once the world was stopped
        sb_gc_leave_safe();
    } else {
        sb_gc_enter_safe();
        atomic_store(&thread_ready, 1);
        (void)!read(to_thread[0], &byte, 1);
        stall_until_stop = order == LEAVES_AS_STOP_BEGINS;
        sb_gc_leave_safe();
        stall_until_stop = 0;
        atomic_store(&went_on, 1);
    }
    sb_gc_remove_thread(t);
    return NULL;
}

static void test_handshakes(int fast) {
    sb_gc_fast_safe = fast;
    check(pipe(to_thread) == 0, "a pipe");
    watchdog(60);
    for (int order = 0; order < HANDSHAKES; order++) {
        if (order == LEAVES_AS_STOP_BEGINS && !fast) {
            continue; // the lock allows no such order
        }
        for (int round = 0; round < 5; round++) {
            atomic_store(&handshake, order);
            atomic_store(&thread_ready, 0);
            atomic_store(&went_on, 0);
            pthread_t thread;
            if (pthread_create(&thread, NULL, partner, sb_gc_add_thread(NULL)) != 0) {
                check(0, "threads start");
                return;
            }
            while (!atomic_load(&thread_ready)) {
                sched_yield();
            }
            if (order == LEAVES_AS_STOP_BEGINS) {
                (void)!write(to_thread[1], "x", 1);
                usleep(2000); // it counts as running now, and stalls
            }
            check(sb_gc_pause_world(), "the world stops");
            if (order == LEAVES_DURING_STOP) {
                (void)!write(to_thread[1], "x", 1);
            }
            usleep(3000);
            if (order != ENTERS_DURING_STOP) {
                check(!atomic_load(&went_on), "a thread that returns from a blocking call waits for the world");
            }
            sb_gc_resume_world();
            if (order == ENTERS_DURING_STOP) {
                (void)!write(to_thread[1], "x", 1);
            }
            sb_gc_enter_safe();
            pthread_join(thread, NULL);
            sb_gc_leave_safe();
        }
    }
    alarm(0);
    close(to_thread[0]);
    close(to_thread[1]);
}

// Threads that end early must not hide memory from the threshold.
static void test_budget(void) {
    collect();
    sb_gc_enabled = 0;
    sb_gc_alloc(16, SB_GC_ATOMIC);
    size_t before = atomic_load(&sb_gc_since);
    check(before >= SB_GC_MIN_QUANTUM / 2, "cells count from when a thread takes them");
    size_t sum = 0;
    while (sum < ((size_t)8 << 20)) {
        sb_gc_alloc(48, SB_GC_ATOMIC);
        sum += 48;
    }
    size_t counted = atomic_load(&sb_gc_since) - before;
    check(counted + SB_GC_MAX_QUANTUM >= sum && counted <= sum + 2 * SB_GC_MAX_QUANTUM,
        "the count follows what is allocated");
    sb_gc_enabled = 1;
    collect();
}

// Collect at a log level with stderr in a file; the file's text in `out`.
static void logged_collections(int level, char *out, size_t size) {
    char path[] = "/tmp/sb_gc_test_log.XXXXXX";
    int fd = mkstemp(path);
    check(fd >= 0, "a file for the log");
    if (fd < 0) {
        out[0] = 0;
        return;
    }
    unlink(path);
    fflush(stderr);
    int saved = dup(STDERR_FILENO);
    dup2(fd, STDERR_FILENO);
    sb_gc_log = level;
    sb_gc_moves = 1;
    root = sparse_list(20000); // young survivors that move and need updating
    collect_young();
    collect();
    root = NULL;
    collect();
    sb_gc_moves = 0;
    sb_gc_log = 0;
    fflush(stderr);
    dup2(saved, STDERR_FILENO);
    close(saved);
    ssize_t n = pread(fd, out, size - 1, 0);
    out[n > 0 ? n : 0] = 0;
    close(fd);
}

// SPACEBOUND_GC_LOG=1 prints one line per collection; level 2 adds a line with
// the time of each phase, and they add up to about the pause.
static void test_phase_log(void) {
    static char text[8192];
    logged_collections(1, text, sizeof(text));
    size_t cycle;
    char kind[8];
    unsigned long allocated, live, moved;
    double pause;
    check(sscanf(text, "spacebound: gc %zu: %7[a-z], %lu KB allocated, %lu KB live, %lu moved, %lf ms\n", &cycle,
              kind, &allocated, &live, &moved, &pause) == 6 && strcmp(kind, "young") == 0,
        "level 1 keeps its line");
    check(!strstr(text, "phases:"), "level 1 has no phase line");

    logged_collections(2, text, sizeof(text));
    int lines = 0, phases = 0, moved_any = 0;
    for (char *line = text; *line; line = strchr(line, '\n') + 1) {
        if (!strchr(line, '\n')) {
            break;
        }
        lines++;
        if (sscanf(line, "spacebound: gc %zu: %7[a-z], %lu KB allocated, %lu KB live, %lu moved, %lf ms\n", &cycle,
                kind, &allocated, &live, &moved, &pause) == 6) {
            moved_any |= moved > 0;
            char *next = strchr(line, '\n') + 1;
            char prefix[64];
            snprintf(prefix, sizeof(prefix), "spacebound: gc %zu phases:", cycle);
            check(strncmp(next, prefix, strlen(prefix)) == 0, "a phase line follows each collection line");
            double sum = 0, ms;
            const char *at = next + strlen(prefix);
            for (int i = 0; i <= SB_GC_PHASES; i++) {
                char name[16];
                int used = 0;
                if (sscanf(at, " %15[a-z] %lf%n", name, &ms, &used) != 2 || used == 0) {
                    check(0, "a phase line has a name and milliseconds per phase");
                    break;
                }
                check(strcmp(name, i < SB_GC_PHASES ? sb_gc_phase_names[i] : "other") == 0, "phases come in order");
                check(ms >= 0, "phases take no negative time");
                sum += ms;
                at += used + (at[used] == ',');
            }
            check(sum <= pause + 0.01 && sum >= pause - 0.01 - pause / 100, "the phases add up to the pause");
            phases++;
        }
    }
    check(phases == 3 && lines == 6, "level 2 prints two lines per collection");
    check(moved_any, "the logged collections move objects");
}

int main(void) {
    setenv("SPACEBOUND_GC", "1", 1);
    unsetenv("SPACEBOUND_GC_STRESS");
    unsetenv("SPACEBOUND_GC_LOG");
    sb_gc_start(NULL);
    sb_gc_moves = 0; // most tests know objects by their address
    // GC_TEST_ONLY=stops runs just the tests of stopping the world, for a
    // sanitizer that makes the others slow.
    const char *only = getenv("GC_TEST_ONLY");
    if (only && strcmp(only, "stops") == 0) {
        sb_gc_self->stack_base = NULL;
        test_handshakes(0);
        test_handshakes(1);
        test_safe_regions(0);
        test_safe_regions(1);
        if (failures) {
            return 1;
        }
        puts("stop tests passed");
        return 0;
    }
    test_cells();
    test_classes();
    test_graph();
    test_long_list();
    test_weak_and_native();
    test_large();
    test_young();
    test_moving();
    test_parallel();
    test_old_limit();
    test_exhaustion();
    test_threads();
    test_handshakes(0);
    test_handshakes(1);
    test_safe_regions(0);
    test_safe_regions(1);
    sb_gc_fast_safe = 0;
    test_budget();
    test_phase_log();
    if (failures) {
        return 1;
    }
    puts("collector core tests passed");
    return 0;
}
