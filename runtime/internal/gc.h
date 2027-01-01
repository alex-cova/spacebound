// What units other than the core need from the collector, which sb_gc.h holds.
#ifndef SB_INTERNAL_GC_H
#define SB_INTERNAL_GC_H

#pragma GCC visibility push(hidden)

// Around a call that can block, so that a collection does not wait for it.
void sb_gc_enter_safe(void);
void sb_gc_leave_safe(void);

// After storing a reference in an object that this call did not make.
void sb_gc_note_store(const void *slot);

#pragma GCC visibility pop

#endif
