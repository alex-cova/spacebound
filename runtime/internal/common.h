// What every unit of the runtime starts with. It comes before any header of the
// system, which the feature test macro below changes.
#ifndef SB_COMMON_H
#define SB_COMMON_H

// glibc declares newlocale/fgetxattr/lutimes and friends with this.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// Linux compilers predefine `unix` and `linux` as macros, which collide with
// identifiers of the runtime.
#undef unix
#undef linux

#include "../spacebound_runtime.h"

#endif
