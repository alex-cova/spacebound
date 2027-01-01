// What units other than the core need from the collector, which sb_gc.h holds.
#ifndef SB_INTERNAL_GC_H
#define SB_INTERNAL_GC_H

#include <stddef.h>
#include <stdint.h>

// One byte for each KiB of memory. Set when a reference is stored there.
// Places 2 GiB apart share one, which costs time and no correctness.
#define SB_GC_CARD_SHIFT 10
#define SB_GC_CARD_SIZE ((size_t)1 << SB_GC_CARD_SHIFT)
#define SB_GC_CARDS ((size_t)1 << 21)
extern unsigned char *spacebound_gc_cards;

#pragma GCC visibility push(hidden)

extern unsigned char sb_gc_card_sink;

// Around a call that can block, so that a collection does not wait for it.
void sb_gc_enter_safe(void);
void sb_gc_leave_safe(void);

#pragma GCC visibility pop

static inline unsigned char *sb_gc_card(const void *p) {
    if (!spacebound_gc_cards) return &sb_gc_card_sink;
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

#endif
