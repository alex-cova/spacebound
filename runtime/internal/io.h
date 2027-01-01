// What the units of java.io, java.nio and java.net share.
#ifndef SB_INTERNAL_IO_H
#define SB_INTERNAL_IO_H

#include "posix.h"
#include "gc.h"

// Of io/files.c, and of the ABI too.
int spacebound_fd_available(int32_t *fd);

#pragma GCC visibility push(hidden)

#define PATH(address) ((const char *)(intptr_t)(address))

// Runs a system call that can block, again after each signal.
#define NIO_CALL(result, call)                     \
    do {                                           \
        sb_gc_enter_safe();                        \
        do {                                       \
            result = (call);                       \
        } while (result == -1 && errno == EINTR);  \
        int nio_error_ = errno;                    \
        sb_gc_leave_safe();                        \
        sb_nio_errno = result == -1 ? nio_error_ : 0; \
    } while (0)

// What sun.nio.ch.IOStatus says about a transfer.
#define IOS_EOF (-1)
#define IOS_UNAVAILABLE (-2)
#define IOS_INTERRUPTED (-3)
#define IOS_THROWN (-5)

// io/files.c
void sb_throw_errno(void);
const char *sb_path_text(void *path);

// io/nio.c
extern _Thread_local int sb_nio_errno;
void *sb_bytes_of(const char *data, size_t length);
struct timeval sb_micros_to_timeval(long long micros);

#pragma GCC visibility pop

#endif
