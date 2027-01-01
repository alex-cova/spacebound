// What units other than the core need from the collector, which sb_gc.h holds.
#ifndef SB_INTERNAL_GC_H
#define SB_INTERNAL_GC_H

#pragma GCC visibility push(hidden)

// Around a call that can block, so that a collection does not wait for it.
void sb_gc_enter_safe(void);
void sb_gc_leave_safe(void);

#pragma GCC visibility pop

#endif
