// The native methods of smaller modules of the JDK. jdk.net has socket options
// of the system, java.rmi asks how long ago the collector ran, and
// jdk.security.auth who the user of the process is.

#include <grp.h>
#include <netinet/tcp.h>

#ifdef __APPLE__
#include <sys/ucred.h>
#include <sys/un.h>
#define KEEP_ALIVE_TIME TCP_KEEPALIVE
#else
#define KEEP_ALIVE_TIME TCP_KEEPIDLE
#endif

// The library of the JDK whose functions the runtime has.
void spacebound_ignore_library(void *name) {
    (void)name;
}

static void option_failed(void) {
    if (errno == ENOPROTOOPT) {
        spacebound_throw_builtin("java/lang/UnsupportedOperationException", "unsupported socket option");
    } else {
        spacebound_throw_builtin("java/net/SocketException", strerror(errno));
    }
}

static int option_get(int fd, int level, int option) {
    int value = 0;
    socklen_t length = sizeof(value);
    if (getsockopt(fd, level, option, &value, &length) < 0) {
        option_failed();
    }
    return value;
}

static int option_set(int fd, int level, int option, int value) {
    if (setsockopt(fd, level, option, &value, sizeof(value)) < 0) {
        option_failed();
        return 0;
    }
    return 1;
}

// Whether the system knows the option.
static int option_exists(int level, const int *options, int count) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        fd = socket(AF_INET6, SOCK_STREAM, 0);
    }
    if (fd < 0) {
        return 0;
    }
    int found = 1;
    for (int i = 0; i < count && found; i++) {
        int value;
        socklen_t length = sizeof(value);
        found = getsockopt(fd, level, options[i], &value, &length) == 0;
    }
    close(fd);
    return found;
}

int spacebound_option_has_keep_alive(void) {
    static const int options[] = {KEEP_ALIVE_TIME, TCP_KEEPCNT, TCP_KEEPINTVL};
    return option_exists(IPPROTO_TCP, options, 3);
}

void spacebound_option_set_keep_alive_probes(int fd, int value) {
    option_set(fd, IPPROTO_TCP, TCP_KEEPCNT, value);
}

int spacebound_option_get_keep_alive_probes(int fd) {
    return option_get(fd, IPPROTO_TCP, TCP_KEEPCNT);
}

void spacebound_option_set_keep_alive_time(int fd, int value) {
    option_set(fd, IPPROTO_TCP, KEEP_ALIVE_TIME, value);
}

int spacebound_option_get_keep_alive_time(int fd) {
    return option_get(fd, IPPROTO_TCP, KEEP_ALIVE_TIME);
}

void spacebound_option_set_keep_alive_interval(int fd, int value) {
    option_set(fd, IPPROTO_TCP, TCP_KEEPINTVL, value);
}

int spacebound_option_get_keep_alive_interval(int fd) {
    return option_get(fd, IPPROTO_TCP, TCP_KEEPINTVL);
}

#ifdef __linux__

#ifndef SO_INCOMING_NAPI_ID
#define SO_INCOMING_NAPI_ID 56
#endif

int spacebound_option_has_quick_ack(void) {
    static const int options[] = {TCP_QUICKACK};
    return option_exists(IPPROTO_TCP, options, 1);
}

void spacebound_option_set_quick_ack(int fd, int on) {
    option_set(fd, IPPROTO_TCP, TCP_QUICKACK, on);
}

int spacebound_option_get_quick_ack(int fd) {
    return option_get(fd, IPPROTO_TCP, TCP_QUICKACK) != 0;
}

int spacebound_option_has_napi_id(void) {
    static const int options[] = {SO_INCOMING_NAPI_ID};
    return option_exists(SOL_SOCKET, options, 1);
}

int spacebound_option_get_napi_id(int fd) {
    return option_get(fd, SOL_SOCKET, SO_INCOMING_NAPI_ID);
}

void spacebound_option_set_dont_fragment(int fd, int on, int is6) {
    if (option_set(fd, IPPROTO_IP, IP_MTU_DISCOVER, on ? IP_PMTUDISC_DO : IP_PMTUDISC_DONT) && is6) {
        option_set(fd, IPPROTO_IPV6, IPV6_MTU_DISCOVER, on ? IP_PMTUDISC_DO : IP_PMTUDISC_DONT);
    }
}

int spacebound_option_get_dont_fragment(int fd, int is6) {
    (void)is6;
    return option_get(fd, IPPROTO_IP, IP_MTU_DISCOVER) == IP_PMTUDISC_DO;
}

#else

// RFC 3542 has the name, which the header of macOS keeps for programs that ask for it.
#ifndef IPV6_DONTFRAG
#define IPV6_DONTFRAG 62
#endif

void spacebound_option_set_dont_fragment(int fd, int on, int is6) {
    if (is6) {
        option_set(fd, IPPROTO_IPV6, IPV6_DONTFRAG, on);
    } else {
        option_set(fd, IPPROTO_IP, IP_DONTFRAG, on);
    }
}

int spacebound_option_get_dont_fragment(int fd, int is6) {
    return (is6 ? option_get(fd, IPPROTO_IPV6, IPV6_DONTFRAG) : option_get(fd, IPPROTO_IP, IP_DONTFRAG)) != 0;
}

#endif

// Both systems have an option that keeps a datagram whole.
int spacebound_option_has_dont_fragment(void) {
    return 1;
}

// The user of the process at the other end of a connection, and its group in the lower half.
long long spacebound_option_get_peer(int fd) {
#ifdef __linux__
    struct ucred peer;
    socklen_t length = sizeof(peer);
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &length) < 0) {
        option_failed();
        return -1;
    }
    uint32_t user = peer.uid, group = peer.gid;
#else
    struct xucred peer;
    socklen_t length = sizeof(peer);
    if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &peer, &length) < 0) {
        option_failed();
        return -1;
    }
    uint32_t user = peer.cr_uid, group = peer.cr_groups[0];
#endif
    if (user == UINT32_MAX) {
        spacebound_throw_builtin("java/net/SocketException", "get SO_PEERCRED failed");
        return -1;
    }
    return (long long)((uint64_t)user << 32 | group);
}

// Milliseconds since the last collection, or since the first question. A
// thread of RMI starts a collection after an hour without one.
long long spacebound_collection_age(void) {
    static size_t seen;
    static struct timespec since;
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (since.tv_sec == 0 || seen != sb_gc_cycles) {
        seen = sb_gc_cycles;
        since = now;
    }
    return (long long)(now.tv_sec - since.tv_sec) * 1000 + (now.tv_nsec - since.tv_nsec) / 1000000;
}

void *spacebound_user_name(void) {
    struct passwd entry, *found = NULL;
    char text[4096];
    getpwuid_r(getuid(), &entry, text, sizeof(text), &found);
    return found ? spacebound_new_string(found->pw_name, (int)strlen(found->pw_name)) : NULL;
}

// The user, the group, and all groups.
void *spacebound_user_ids(void) {
    int count = getgroups(0, NULL);
    gid_t groups[count > 0 ? count : 1];
    count = count > 0 ? getgroups(count, groups) : 0;
    if (count < 0) {
        count = 0;
    }
    void *made = spacebound_new_primitive_array('J', 2 + count);
    if (made) {
        int64_t *ids = (int64_t *)ARRAY_DATA(made);
        ids[0] = getuid();
        ids[1] = getgid();
        for (int i = 0; i < count; i++) {
            ids[2 + i] = groups[i];
        }
    }
    return made;
}
