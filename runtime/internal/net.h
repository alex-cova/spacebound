// What io/channels.c uses of net/sockets.c.
#ifndef SB_INTERNAL_NET_H
#define SB_INTERNAL_NET_H

#include "posix.h"

#pragma GCC visibility push(hidden)

typedef union {
    struct sockaddr any;
    struct sockaddr_in in4;
    struct sockaddr_in6 in6;
} net_end_t;

int sb_net_throw(int error);
void *sb_net_bytes(const unsigned char *data, int length);
void *sb_net_address(const net_end_t *end, void *host);
int sb_net_failed_transfer(int error);

#pragma GCC visibility pop

#endif
