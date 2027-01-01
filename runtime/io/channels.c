// The native methods of selectors, pipes, datagrams, Unix domain sockets and
// inherited sockets, for the JDK's own channels. A FileDescriptor arrives as the address of its number.

#include "internal/posix.h"
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/io.h"
#include "internal/net.h"

#ifdef __linux__
#include <sys/epoll.h>
#include <sys/eventfd.h>
#endif
#ifdef __APPLE__
#include <sys/event.h>
#endif
#include <ifaddrs.h>
#include <net/if.h>
#ifdef __APPLE__
#include <net/if_dl.h>
#endif
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/uio.h>
#include <sys/un.h>

// What convertReturnVal of the JDK answers.
static long long channels_result(ssize_t count, int error, int reads) {
    if (count > 0) {
        return count;
    }
    if (count == 0) {
        return reads ? IOS_EOF : 0;
    }
    return sb_net_failed_transfer(error);
}

long long spacebound_channels_readv(int32_t *fd, long long address, int length) {
    int number = *fd;
    sb_gc_enter_safe();
    ssize_t count = readv(number, (struct iovec *)(intptr_t)address, length);
    int error = errno;
    sb_gc_leave_safe();
    if (count < 0 && (error == ECONNRESET || error == EPIPE)) {
        spacebound_throw_builtin("sun/net/ConnectionResetException", "Connection reset");
        return IOS_THROWN;
    }
    return channels_result(count, error, 1);
}

long long spacebound_channels_writev(int32_t *fd, long long address, int length) {
    int number = *fd;
    sb_gc_enter_safe();
    ssize_t count = writev(number, (struct iovec *)(intptr_t)address, length);
    int error = errno;
    sb_gc_leave_safe();
    return channels_result(count, error, 0);
}

// ---------------------------------------------------------------------------
// sun.nio.ch.IOUtil and EventFD.
// ---------------------------------------------------------------------------

static int channels_unblock(int fd) {
    int flags = fcntl(fd, F_GETFL);
    return flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0 ? -1 : 0;
}

long long spacebound_channels_pipe(int blocking) {
    int ends[2];
    if (pipe(ends) < 0) {
        spacebound_throw_builtin("java/io/IOException", "Pipe failed");
        return 0;
    }
    if (!blocking && (channels_unblock(ends[0]) < 0 || channels_unblock(ends[1]) < 0)) {
        spacebound_throw_builtin("java/io/IOException", "Configure blocking failed");
        close(ends[0]);
        close(ends[1]);
        return 0;
    }
    return (long long)ends[0] << 32 | (unsigned int)ends[1];
}

int spacebound_channels_write_byte(int fd, int byte) {
    char data = (char)byte;
    ssize_t count = write(fd, &data, 1);
    return (int)channels_result(count, errno, 0);
}

// Reads all that is there.
int spacebound_channels_drain(int fd) {
    char data[128];
    long long all = 0;
    for (;;) {
        ssize_t count = read(fd, data, sizeof(data));
        if (count < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
            spacebound_throw_builtin("java/io/IOException", "Drain");
            return 0;
        }
        if (count > 0) {
            all += count;
        }
        if (count != (ssize_t)sizeof(data)) {
            return all > 0;
        }
    }
}

int spacebound_channels_drain_byte(int fd) {
    char data;
    ssize_t count = read(fd, &data, 1);
    if (count < 0) {
        if (errno == EAGAIN || errno == EWOULDBLOCK) {
            return 0;
        }
        if (errno == EINTR) {
            return IOS_INTERRUPTED;
        }
        spacebound_throw_builtin("java/io/IOException", "read");
        return IOS_THROWN;
    }
    return (int)count;
}

int spacebound_channels_limit(void) {
    struct rlimit limit;
    if (getrlimit(RLIMIT_NOFILE, &limit) < 0) {
        spacebound_throw_builtin("java/io/IOException", "getrlimit failed");
        return -1;
    }
    return limit.rlim_max > INT32_MAX ? INT32_MAX : (int)limit.rlim_max;
}

int spacebound_channels_event_fd(void) {
#ifdef __linux__
    int fd = eventfd(0, 0);
    if (fd == -1) {
        spacebound_throw_builtin("java/io/IOException", strerror(errno));
        return IOS_THROWN;
    }
    return fd;
#else
    spacebound_trap_unimplemented_jdk("sun/nio/ch/EventFD.eventfd0");
    return IOS_THROWN;
#endif
}

int spacebound_channels_event_set(int fd) {
    uint64_t one = 1;
    ssize_t count = write(fd, &one, sizeof(one));
    return (int)channels_result(count, errno, 0);
}

// ---------------------------------------------------------------------------
// sun.nio.ch.EPoll, on Linux, and sun.nio.ch.KQueue, on macOS.
// ---------------------------------------------------------------------------

#ifdef __linux__
int spacebound_epoll_size(void) { return (int)sizeof(struct epoll_event); }
int spacebound_epoll_events(void) { return (int)offsetof(struct epoll_event, events); }
int spacebound_epoll_data(void) { return (int)offsetof(struct epoll_event, data); }

int spacebound_epoll_create(void) {
    int made = epoll_create1(EPOLL_CLOEXEC);
    if (made < 0) {
        spacebound_throw_builtin("java/io/IOException", "epoll_create1 failed");
    }
    return made;
}

int spacebound_epoll_ctl(int epoll, int what, int fd, int events) {
    struct epoll_event event;
    memset(&event, 0, sizeof(event));
    event.events = (uint32_t)events;
    event.data.fd = fd;
    return epoll_ctl(epoll, what, fd, &event) == 0 ? 0 : errno;
}

int spacebound_epoll_wait(int epoll, long long address, int most, int timeout) {
    sb_gc_enter_safe();
    int count = epoll_wait(epoll, (struct epoll_event *)(intptr_t)address, most, timeout);
    int error = errno;
    sb_gc_leave_safe();
    if (count < 0) {
        if (error == EINTR) {
            return IOS_INTERRUPTED;
        }
        spacebound_throw_builtin("java/io/IOException", "epoll_wait failed");
        return IOS_THROWN;
    }
    return count;
}
#endif

#ifdef __APPLE__
int spacebound_kqueue_size(void) { return (int)sizeof(struct kevent); }
int spacebound_kqueue_ident(void) { return (int)offsetof(struct kevent, ident); }
int spacebound_kqueue_filter(void) { return (int)offsetof(struct kevent, filter); }
int spacebound_kqueue_flags(void) { return (int)offsetof(struct kevent, flags); }

int spacebound_kqueue_create(void) {
    int made = kqueue();
    if (made < 0) {
        spacebound_throw_builtin("java/io/IOException", "kqueue failed");
    }
    return made;
}

int spacebound_kqueue_register(int queue, int fd, int filter, int flags) {
    struct kevent change;
    int result;
    EV_SET(&change, (uintptr_t)fd, (int16_t)filter, (uint16_t)flags, 0, 0, 0);
    do {
        result = kevent(queue, &change, 1, NULL, 0, NULL);
    } while (result == -1 && errno == EINTR);
    return result == -1 ? errno : 0;
}

int spacebound_kqueue_poll(int queue, long long address, int most, long long timeout) {
    struct timespec limit;
    limit.tv_sec = (time_t)(timeout / 1000);
    limit.tv_nsec = (long)(timeout % 1000) * 1000000;
    sb_gc_enter_safe();
    int count = kevent(queue, NULL, 0, (struct kevent *)(intptr_t)address, most, timeout >= 0 ? &limit : NULL);
    int error = errno;
    sb_gc_leave_safe();
    if (count < 0) {
        if (error == EINTR) {
            return IOS_INTERRUPTED;
        }
        spacebound_throw_builtin("java/io/IOException", "kqueue failed");
        return IOS_THROWN;
    }
    return count;
}
#endif

// ---------------------------------------------------------------------------
// sun.nio.ch.DatagramChannelImpl and NativeSocketAddress.
// ---------------------------------------------------------------------------

int spacebound_datagram_family4(void) { return AF_INET; }
int spacebound_datagram_family6(void) { return AF_INET6; }
int spacebound_datagram_size4(void) { return (int)sizeof(struct sockaddr_in); }
int spacebound_datagram_size6(void) { return (int)sizeof(struct sockaddr_in6); }
int spacebound_datagram_family_size(void) { return (int)sizeof(((struct sockaddr *)0)->sa_family); }
int spacebound_datagram_family_at(void) { return (int)offsetof(struct sockaddr, sa_family); }
int spacebound_datagram_port4(void) { return (int)offsetof(struct sockaddr_in, sin_port); }
int spacebound_datagram_address4(void) { return (int)offsetof(struct sockaddr_in, sin_addr); }
int spacebound_datagram_port6(void) { return (int)offsetof(struct sockaddr_in6, sin6_port); }
int spacebound_datagram_address6(void) { return (int)offsetof(struct sockaddr_in6, sin6_addr); }
int spacebound_datagram_scope6(void) { return (int)offsetof(struct sockaddr_in6, sin6_scope_id); }
int spacebound_datagram_flow6(void) { return (int)offsetof(struct sockaddr_in6, sin6_flowinfo); }

static int datagram_unreachable(void) {
    spacebound_throw_builtin("java/net/PortUnreachableException", NULL);
    return IOS_THROWN;
}

int spacebound_datagram_receive(int32_t *fd, long long address, int length, long long from, int connected) {
    int number = *fd;
    for (;;) {
        socklen_t size = sizeof(struct sockaddr_in6);
        // No buffer is larger than the largest packet.
        sb_gc_enter_safe();
        ssize_t count = recvfrom(
            number, (void *)(intptr_t)address, length > 65536 ? 65536 : (size_t)length, 0,
            (struct sockaddr *)(intptr_t)from, &size);
        int error = errno;
        sb_gc_leave_safe();
        if (count >= 0) {
            return (int)count;
        }
        if (error == EAGAIN || error == EWOULDBLOCK) {
            return IOS_UNAVAILABLE;
        }
        if (error == EINTR) {
            return IOS_INTERRUPTED;
        }
        if (error != ECONNREFUSED) {
            return sb_net_throw(error);
        }
        if (connected) {
            return datagram_unreachable();
        }
    }
}

int spacebound_datagram_send(int32_t *fd, long long address, int length, long long to, int size) {
    int number = *fd;
    sb_gc_enter_safe();
    ssize_t count = sendto(
        number, (void *)(intptr_t)address, length > 65536 ? 65536 : (size_t)length, 0,
        (struct sockaddr *)(intptr_t)to, (socklen_t)size);
    int error = errno;
    sb_gc_leave_safe();
    if (count >= 0) {
        return (int)count;
    }
    if (error == EAGAIN || error == EWOULDBLOCK) {
        return IOS_UNAVAILABLE;
    }
    if (error == EINTR) {
        return IOS_INTERRUPTED;
    }
    return error == ECONNREFUSED ? datagram_unreachable() : sb_net_throw(error);
}

void spacebound_datagram_disconnect(int32_t *fd, int is6) {
#ifdef __APPLE__
    (void)is6;
    if (disconnectx(*fd, SAE_ASSOCID_ANY, SAE_CONNID_ANY) < 0) {
        sb_net_throw(errno);
    }
#else
    net_end_t end;
    memset(&end, 0, sizeof(end));
    end.any.sa_family = AF_UNSPEC;
    if (connect(*fd, &end.any, is6 ? sizeof(end.in6) : sizeof(end.in4)) < 0) {
        sb_net_throw(errno);
    }
#endif
}

int spacebound_datagram_read(int32_t *fd, long long address, int length) {
    int number = *fd;
    sb_gc_enter_safe();
    ssize_t count = recv(number, (void *)(intptr_t)address, (size_t)length, 0);
    int error = errno;
    sb_gc_leave_safe();
    if (count < 0 && error == ECONNREFUSED) {
        return datagram_unreachable();
    }
    // An empty packet is not the end.
    return count == 0 ? 0 : (int)channels_result(count, error, 1);
}

int spacebound_datagram_write(int32_t *fd, long long address, int length) {
    int number = *fd;
    sb_gc_enter_safe();
    ssize_t count = send(number, (void *)(intptr_t)address, (size_t)length, 0);
    int error = errno;
    sb_gc_leave_safe();
    if (count < 0 && error == ECONNREFUSED) {
        return datagram_unreachable();
    }
    return (int)channels_result(count, error, 0);
}

long long spacebound_datagram_readv(int32_t *fd, long long address, int length) {
    struct msghdr message;
    memset(&message, 0, sizeof(message));
    message.msg_iov = (struct iovec *)(intptr_t)address;
    message.msg_iovlen = length;
    int number = *fd;
    sb_gc_enter_safe();
    ssize_t count = recvmsg(number, &message, 0);
    int error = errno;
    sb_gc_leave_safe();
    if (count < 0 && error == ECONNREFUSED) {
        return datagram_unreachable();
    }
    return count == 0 ? 0 : channels_result(count, error, 1);
}

long long spacebound_datagram_writev(int32_t *fd, long long address, int length) {
    struct msghdr message;
    memset(&message, 0, sizeof(message));
    message.msg_iov = (struct iovec *)(intptr_t)address;
    message.msg_iovlen = length;
    int number = *fd;
    sb_gc_enter_safe();
    ssize_t count = sendmsg(number, &message, 0);
    int error = errno;
    sb_gc_leave_safe();
    if (count < 0 && error == ECONNREFUSED) {
        return datagram_unreachable();
    }
    return channels_result(count, error, 0);
}

void spacebound_datagram_dup(int32_t *from, int32_t *to) {
    if (dup2(*from, *to) < 0) {
        sb_throw_errno();
    }
}

// ---------------------------------------------------------------------------
// sun.nio.ch.UnixDomainSockets.
// ---------------------------------------------------------------------------

int spacebound_unix_socket_supported(void) {
    int made = socket(PF_UNIX, SOCK_STREAM, 0);
    if (made < 0) {
        return 0;
    }
    close(made);
    return 1;
}

int spacebound_unix_socket(void) {
    int made = socket(PF_UNIX, SOCK_STREAM, 0);
    if (made < 0) {
        return sb_net_throw(errno);
    }
#ifdef SO_NOSIGPIPE
    int on = 1;
    setsockopt(made, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
#endif
    return made;
}

// The length of the address, or -1 with an exception.
static int unix_end_of(void *path, struct sockaddr_un *end) {
    int length = path ? ((array_header_t *)path)->length : 0;
    memset(end, 0, sizeof(*end));
    end->sun_family = AF_UNIX;
    // One byte is for the end of the text.
    if (length >= (int)sizeof(end->sun_path)) {
        spacebound_throw_builtin("java/net/SocketException", "Unix domain path too long");
        return -1;
    }
    if (length) {
        memcpy(end->sun_path, ARRAY_DATA(path), (size_t)length);
    }
    return (int)offsetof(struct sockaddr_un, sun_path) + (length ? length + 1 : 0);
}

static void *unix_path(const struct sockaddr_un *end, socklen_t size) {
    int length = (int)size - (int)offsetof(struct sockaddr_un, sun_path);
    if (length <= 0) {
        return sb_net_bytes((const unsigned char *)"", 0);
    }
    int text = (int)strnlen(end->sun_path, (size_t)length);
    return sb_net_bytes((const unsigned char *)end->sun_path, text);
}

void spacebound_unix_bind(int32_t *fd, void *path) {
    struct sockaddr_un end;
    int length = unix_end_of(path, &end);
    if (length >= 0 && bind(*fd, (struct sockaddr *)&end, (socklen_t)length) != 0) {
        sb_net_throw(errno);
    }
}

int spacebound_unix_connect(int32_t *fd, void *path) {
    struct sockaddr_un end;
    int length = unix_end_of(path, &end);
    if (length < 0) {
        return IOS_THROWN;
    }
    int number = *fd;
    sb_gc_enter_safe();
    int failed = connect(number, (struct sockaddr *)&end, (socklen_t)length) != 0;
    int error = errno;
    sb_gc_leave_safe();
    if (!failed) {
        return 1;
    }
    if (error == EINPROGRESS || error == EAGAIN) {
        return IOS_UNAVAILABLE;
    }
    return error == EINTR ? IOS_INTERRUPTED : sb_net_throw(error);
}

int spacebound_unix_accept(int32_t *fd, int32_t *made, void *paths) {
    struct sockaddr_un end;
    socklen_t length;
    int accepted;
    int error;
    int listening = *fd;
    sb_gc_enter_safe();
    do {
        length = sizeof(end);
        accepted = accept(listening, (struct sockaddr *)&end, &length);
        error = errno;
    } while (accepted < 0 && error == ECONNABORTED);
    sb_gc_leave_safe();
    if (accepted < 0) {
        if (error == EAGAIN || error == EWOULDBLOCK) {
            return IOS_UNAVAILABLE;
        }
        return error == EINTR ? IOS_INTERRUPTED : sb_net_throw(error);
    }
#ifdef SO_NOSIGPIPE
    int on = 1;
    setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
#endif
    *made = accepted;
    ((void **)ARRAY_DATA(paths))[0] = unix_path(&end, length);
    return 1;
}

void *spacebound_unix_local_address(int32_t *fd) {
    struct sockaddr_un end;
    socklen_t length = sizeof(end);
    memset(&end, 0, sizeof(end));
    if (getsockname(*fd, (struct sockaddr *)&end, &length) < 0) {
        sb_net_throw(errno);
        return NULL;
    }
    return unix_path(&end, length);
}

// sun.nio.ch.UnixAsynchronousSocketChannelImpl.checkConnect.
void spacebound_net_check_connect(int fd) {
    int error = 0;
    socklen_t length = sizeof(error);
    if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) < 0) {
        error = errno;
    }
    if (error) {
        sb_net_throw(error);
    }
}

// ---------------------------------------------------------------------------
// Groups of datagram sockets, for sun.nio.ch.Net.
// ---------------------------------------------------------------------------

#ifndef IPV6_ADD_MEMBERSHIP
#define IPV6_ADD_MEMBERSHIP IPV6_JOIN_GROUP
#define IPV6_DROP_MEMBERSHIP IPV6_LEAVE_GROUP
#endif

static int group_option(int fd, int level, int option, const void *value, size_t size, int may_lack) {
    if (setsockopt(fd, level, option, value, (socklen_t)size) == 0) {
        return 0;
    }
    if (may_lack && (errno == ENOPROTOOPT || errno == EOPNOTSUPP)) {
        return IOS_UNAVAILABLE;
    }
    return sb_net_throw(errno);
}

static struct ip_mreq_source group_of_source(int group, int interface, int source) {
    struct ip_mreq_source wanted;
    memset(&wanted, 0, sizeof(wanted));
    wanted.imr_multiaddr.s_addr = htonl((uint32_t)group);
    wanted.imr_interface.s_addr = htonl((uint32_t)interface);
    wanted.imr_sourceaddr.s_addr = htonl((uint32_t)source);
    return wanted;
}

int spacebound_net_group(int join, int32_t *fd, int group, int interface, int source) {
    if (source) {
        struct ip_mreq_source wanted = group_of_source(group, interface, source);
        return group_option(
            *fd, IPPROTO_IP, join ? IP_ADD_SOURCE_MEMBERSHIP : IP_DROP_SOURCE_MEMBERSHIP, &wanted, sizeof(wanted), join);
    }
    struct ip_mreq wanted;
    wanted.imr_multiaddr.s_addr = htonl((uint32_t)group);
    wanted.imr_interface.s_addr = htonl((uint32_t)interface);
    return group_option(*fd, IPPROTO_IP, join ? IP_ADD_MEMBERSHIP : IP_DROP_MEMBERSHIP, &wanted, sizeof(wanted), join);
}

int spacebound_net_block(int block, int32_t *fd, int group, int interface, int source) {
    struct ip_mreq_source wanted = group_of_source(group, interface, source);
    return group_option(
        *fd, IPPROTO_IP, block ? IP_BLOCK_SOURCE : IP_UNBLOCK_SOURCE, &wanted, sizeof(wanted), block);
}

static void group_address(struct sockaddr_storage *into, void *address) {
    struct sockaddr_in6 *end = (struct sockaddr_in6 *)into;
    memset(into, 0, sizeof(*into));
#ifdef __APPLE__
    end->sin6_len = sizeof(*end);
#endif
    end->sin6_family = AF_INET6;
    memcpy(&end->sin6_addr, ARRAY_DATA(address), 16);
}

static struct group_source_req group6_of_source(void *group, int index, void *source) {
    struct group_source_req wanted;
    memset(&wanted, 0, sizeof(wanted));
    wanted.gsr_interface = (uint32_t)index;
    group_address(&wanted.gsr_group, group);
    group_address(&wanted.gsr_source, source);
    return wanted;
}

int spacebound_net_group6(int join, int32_t *fd, void *group, int index, void *source) {
    if (source) {
        struct group_source_req wanted = group6_of_source(group, index, source);
        return group_option(
            *fd, IPPROTO_IPV6, join ? MCAST_JOIN_SOURCE_GROUP : MCAST_LEAVE_SOURCE_GROUP, &wanted, sizeof(wanted), join);
    }
    struct ipv6_mreq wanted;
    memcpy(&wanted.ipv6mr_multiaddr, ARRAY_DATA(group), 16);
    wanted.ipv6mr_interface = (unsigned)index;
    return group_option(
        *fd, IPPROTO_IPV6, join ? IPV6_ADD_MEMBERSHIP : IPV6_DROP_MEMBERSHIP, &wanted, sizeof(wanted), join);
}

int spacebound_net_block6(int block, int32_t *fd, void *group, int index, void *source) {
    struct group_source_req wanted = group6_of_source(group, index, source);
    return group_option(
        *fd, IPPROTO_IPV6, block ? MCAST_BLOCK_SOURCE : MCAST_UNBLOCK_SOURCE, &wanted, sizeof(wanted), block);
}

int spacebound_net_get_interface(int32_t *fd) {
    struct in_addr interface = {0};
    socklen_t size = sizeof(interface);
    if (getsockopt(*fd, IPPROTO_IP, IP_MULTICAST_IF, &interface, &size) != 0) {
        return sb_net_throw(errno);
    }
    return (int)ntohl(interface.s_addr);
}

void spacebound_net_set_interface(int32_t *fd, int address) {
    struct in_addr interface = {htonl((uint32_t)address)};
    group_option(*fd, IPPROTO_IP, IP_MULTICAST_IF, &interface, sizeof(interface), 0);
}

int spacebound_net_get_interface6(int32_t *fd) {
    int index = 0;
    socklen_t size = sizeof(index);
    return getsockopt(*fd, IPPROTO_IPV6, IPV6_MULTICAST_IF, &index, &size) == 0 ? index : sb_net_throw(errno);
}

void spacebound_net_set_interface6(int32_t *fd, int index) {
    group_option(*fd, IPPROTO_IPV6, IPV6_MULTICAST_IF, &index, sizeof(index), 0);
}

// ---------------------------------------------------------------------------
// sun.nio.ch.InheritedChannel: a socket that the program was started with.
// ---------------------------------------------------------------------------

int spacebound_inherited_dup(int fd) {
    int made = dup(fd);
    if (made < 0) {
        sb_throw_errno();
    }
    return made;
}

void spacebound_inherited_dup2(int from, int to) {
    if (dup2(from, to) < 0) {
        sb_throw_errno();
    }
}

int spacebound_inherited_open(void *path, int flags) {
    int how = flags == 0 ? O_RDONLY : flags == 1 ? O_WRONLY : O_RDWR;
    int made = open(sb_string_utf8((string_t *)path), how);
    if (made < 0) {
        sb_throw_errno();
    }
    return made;
}

void spacebound_inherited_close(int fd) {
    if (close(fd) < 0) {
        sb_throw_errno();
    }
}

// SOCK_STREAM, SOCK_DGRAM or neither, as the class numbers them.
int spacebound_inherited_type(int fd) {
    int type = 0;
    socklen_t length = sizeof(type);
    if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &length) < 0) {
        return -1;
    }
    return type == SOCK_STREAM ? 1 : type == SOCK_DGRAM ? 2 : -1;
}

static int inherited_end(int fd, int remote, net_end_t *end) {
    socklen_t length = sizeof(*end);
    return remote ? getpeername(fd, &end->any, &length) : getsockname(fd, &end->any, &length);
}

// AF_INET, AF_INET6 or AF_UNIX, as the class numbers them.
int spacebound_inherited_family(int fd) {
    net_end_t end;
    if (inherited_end(fd, 0, &end) < 0) {
        return -1;
    }
    switch (end.any.sa_family) {
    case AF_INET: return 1;
    case AF_INET6: return 2;
    case AF_UNIX: return 3;
    default: return -1;
    }
}

void *spacebound_inherited_peer(int fd) {
    net_end_t end;
    return inherited_end(fd, 1, &end) == 0 ? sb_net_address(&end, NULL) : NULL;
}

int spacebound_inherited_peer_port(int fd) {
    net_end_t end;
    if (inherited_end(fd, 1, &end) < 0) {
        return -1;
    }
    return ntohs(end.any.sa_family == AF_INET6 ? end.in6.sin6_port : end.in4.sin_port);
}

void *spacebound_inherited_peer_path(int fd) {
    struct sockaddr_un end;
    socklen_t length = sizeof(end);
    memset(&end, 0, sizeof(end));
    return getpeername(fd, (struct sockaddr *)&end, &length) < 0 ? NULL : unix_path(&end, length);
}

int spacebound_inherited_connected(int fd) {
    net_end_t end;
    return inherited_end(fd, 1, &end) == 0;
}

// Files in memory, for FileChannel.map.

long long spacebound_page_size_long(void) { return sysconf(_SC_PAGESIZE); }

// The modes are MAP_RO, MAP_RW and MAP_PV of FileChannelImpl.
long long spacebound_map_file(int32_t *fd, int mode, long long position, long long length, int sync) {
    (void)sync;
    int number = *fd;
    sb_gc_enter_safe();
    void *address = mmap(
        NULL, (size_t)length, mode == 0 ? PROT_READ : PROT_READ | PROT_WRITE, mode == 2 ? MAP_PRIVATE : MAP_SHARED,
        number, (off_t)position);
    int error = errno;
    sb_gc_leave_safe();
    if (address != MAP_FAILED) {
        return (long long)(intptr_t)address;
    }
    if (error == ENOMEM) {
        spacebound_throw_builtin("java/lang/OutOfMemoryError", "Map failed");
        return IOS_THROWN;
    }
    return channels_result(-1, error, 0);
}

int spacebound_unmap_file(long long address, long long length) {
    return (int)channels_result(munmap((void *)(intptr_t)address, (size_t)length), errno, 0);
}

int spacebound_map_is_loaded(long long address, long long length, long long pages) {
#ifdef __APPLE__
    char *present = malloc((size_t)pages);
#else
    unsigned char *present = malloc((size_t)pages);
#endif
    if (!present) {
        return 0;
    }
    int loaded = mincore((void *)(intptr_t)address, (size_t)length, present) == 0;
    for (long long i = 0; loaded && i < pages; i++) {
        loaded = present[i] & 1;
    }
    free(present);
    return loaded;
}

void spacebound_map_load(long long address, long long length) {
    madvise((void *)(intptr_t)address, (size_t)length, MADV_WILLNEED);
}

void spacebound_map_unload(long long address, long long length) {
    madvise((void *)(intptr_t)address, (size_t)length, MADV_DONTNEED);
}

void spacebound_map_force(void *descriptor, long long address, long long length) {
    (void)descriptor;
    sb_gc_enter_safe();
    int result = msync((void *)(intptr_t)address, (size_t)length, MS_SYNC);
    int error = errno;
    sb_gc_leave_safe();
    channels_result(result, error, 0);
}

// java.net.NetworkInterface.

static size_t put_digits(char *text, const void *bytes, size_t count) {
    for (size_t i = 0; i < count; i++) {
        snprintf(text + 2 * i, 3, "%02x", ((const unsigned char *)bytes)[i]);
    }
    return 2 * count;
}

static int prefix_length(const unsigned char *mask, size_t count) {
    int length = 0;
    for (size_t i = 0; i < count; i++) {
        length += __builtin_popcount(mask[i]);
    }
    return length;
}

// The lines that NetworkInterfaceMethods.describe answers: those of IPv4
// come first, as in the JDK.
void *spacebound_net_interfaces(void) {
    struct ifaddrs *all;
    if (getifaddrs(&all) != 0) {
        sb_net_throw(errno);
        return NULL;
    }
    char *text = NULL;
    size_t length = 0;
    FILE *out = open_memstream(&text, &length);
    static const int families[] = {AF_INET, AF_INET6};
    for (int f = 0; out && f < 2; f++) {
        for (struct ifaddrs *each = all; each; each = each->ifa_next) {
            if (!each->ifa_addr || each->ifa_addr->sa_family != families[f]) {
                continue;
            }
            char address[33];
            char broadcast[9] = "";
            int prefix;
            if (families[f] == AF_INET) {
                const struct sockaddr_in *in = (const void *)each->ifa_addr;
                put_digits(address, &in->sin_addr, 4);
                const struct sockaddr_in *mask = (const void *)each->ifa_netmask;
                prefix = mask ? prefix_length((const void *)&mask->sin_addr, 4) : 32;
                const struct sockaddr_in *to = (const void *)each->ifa_broadaddr;
                if ((each->ifa_flags & IFF_BROADCAST) && to) {
                    put_digits(broadcast, &to->sin_addr, 4);
                }
            } else {
                struct in6_addr in = ((const struct sockaddr_in6 *)(const void *)each->ifa_addr)->sin6_addr;
#ifdef __APPLE__
                // The kernel keeps the number of the interface in the address.
                if (IN6_IS_ADDR_LINKLOCAL(&in)) {
                    in.s6_addr[2] = in.s6_addr[3] = 0;
                }
#endif
                put_digits(address, &in, 16);
                const struct sockaddr_in6 *mask = (const void *)each->ifa_netmask;
                prefix = mask ? prefix_length((const void *)&mask->sin6_addr, 16) : 128;
            }
            unsigned index = if_nametoindex(each->ifa_name);
            fprintf(out, "%s %u %s %d %s\n", each->ifa_name, index, address, prefix, broadcast);
        }
    }
    freeifaddrs(all);
    if (!out || fclose(out) != 0) {
        free(text);
        sb_net_throw(ENOMEM);
        return NULL;
    }
    void *result = spacebound_new_string(text, (int)length);
    free(text);
    return result;
}

// Asks the system about the interface with this name.
static int ask_interface(void *name, unsigned long question, struct ifreq *answer) {
    memset(answer, 0, sizeof(*answer));
    snprintf(answer->ifr_name, sizeof(answer->ifr_name), "%s", sb_path_text(name));
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    int error = fd < 0 || ioctl(fd, question, answer) < 0 ? errno : 0;
    if (fd >= 0) {
        close(fd);
    }
    if (error) {
        sb_net_throw(error);
    }
    return !error;
}

static int has_flags(void *name, int wanted) {
    struct ifreq answer;
    return ask_interface(name, SIOCGIFFLAGS, &answer) && (answer.ifr_flags & wanted) == wanted;
}

int spacebound_net_if_up(void *name, int index) {
    (void)index;
    return has_flags(name, IFF_UP | IFF_RUNNING);
}

int spacebound_net_if_loopback(void *name, int index) {
    (void)index;
    return has_flags(name, IFF_LOOPBACK);
}

int spacebound_net_if_multicast(void *name, int index) {
    (void)index;
    return has_flags(name, IFF_MULTICAST);
}

int spacebound_net_if_point_to_point(void *name, int index) {
    (void)index;
    return has_flags(name, IFF_POINTOPOINT);
}

int spacebound_net_if_mtu(void *name, int index) {
    (void)index;
    struct ifreq answer;
    return ask_interface(name, SIOCGIFMTU, &answer) ? answer.ifr_mtu : 0;
}

// The hardware address, or null if there is none.
void *spacebound_net_if_hardware(void *address, void *name, int index) {
    (void)address;
    (void)index;
    unsigned char found[6] = {0};
#ifdef __APPLE__
    const char *text = sb_path_text(name);
    struct ifaddrs *all = NULL;
    if (getifaddrs(&all) == 0) {
        for (struct ifaddrs *each = all; each; each = each->ifa_next) {
            if (each->ifa_addr && each->ifa_addr->sa_family == AF_LINK && strcmp(each->ifa_name, text) == 0) {
                const struct sockaddr_dl *link = (const void *)each->ifa_addr;
                if (link->sdl_alen == sizeof(found)) {
                    memcpy(found, LLADDR(link), sizeof(found));
                }
            }
        }
        freeifaddrs(all);
    }
#else
    struct ifreq answer;
    if (!ask_interface(name, SIOCGIFHWADDR, &answer)) {
        return NULL;
    }
    memcpy(found, answer.ifr_hwaddr.sa_data, sizeof(found));
#endif
    static const unsigned char none[6] = {0};
    if (memcmp(found, none, sizeof(found)) == 0) {
        return NULL;
    }
    return sb_net_bytes(found, sizeof(found));
}
