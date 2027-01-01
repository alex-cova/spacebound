#include "internal/posix.h"
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/core.h"
#include "internal/io.h"
#include "internal/gc.h"
#include "internal/net.h"

// ---------------------------------------------------------------------------
// The native methods of java.net and sun.nio.ch.Net, for the JDK's own sockets.
// A FileDescriptor arrives as the address of its number.
// ---------------------------------------------------------------------------


static struct {
    spacebound_class_t *address;
    void *(*make)(void *host, void *bytes);
    void *(*bytes4)(void *address);
    void *(*bytes6)(void *address);
    int (*scope6)(void *address);
    spacebound_class_t *address6;
    void **resolver;
    void (*init_end)(void *end, void *address, int port);
    spacebound_class_t *end;
    int64_t end_size;
} net;

// Compiled code gives the runtime its methods for addresses.
void spacebound_adopt_addresses(
    spacebound_class_t *address, void *make, void *bytes4, void *bytes6, void *scope6, spacebound_class_t *address6,
    void **resolver, void *init_end, spacebound_class_t *end, int64_t end_size
) {
    net.address = address;
    net.make = (void *(*)(void *, void *))make;
    net.bytes4 = (void *(*)(void *))bytes4;
    net.bytes6 = (void *(*)(void *))bytes6;
    net.scope6 = (int (*)(void *))scope6;
    net.address6 = address6;
    net.resolver = resolver;
    net.init_end = (void (*)(void *, void *, int))init_end;
    net.end = end;
    net.end_size = end_size;
}


void *sb_net_bytes(const unsigned char *data, int length) {
    void *array = spacebound_new_primitive_array('B', length);
    for (int i = 0; i < length; i++) {
        ((int8_t *)ARRAY_DATA(array))[i] = (signed char)data[i];
    }
    return array;
}

void *sb_net_address(const net_end_t *end, void *host) {
    void *bytes = end->any.sa_family == AF_INET6 ? sb_net_bytes(end->in6.sin6_addr.s6_addr, 16)
                                                 : sb_net_bytes((const unsigned char *)&end->in4.sin_addr, 4);
    return net.make(host, bytes);
}

// The JVM lets IPv6 sockets reach IPv4 addresses, unless a property says to
// use IPv4 only.
static int net_supports(int family) {
    int fd = socket(family, SOCK_STREAM, 0);
    if (fd < 0) {
        return 0;
    }
    close(fd);
    return 1;
}

int spacebound_net_ipv4(void) {
    return net_supports(AF_INET);
}

int spacebound_net_ipv6(void) {
    static int known = -1;
    int answer = __atomic_load_n(&known, __ATOMIC_RELAXED);
    if (answer < 0) {
        void *only = spacebound_system_get_property0(LITERAL("java.net.preferIPv4Stack"));
        answer = net_supports(AF_INET6) && !(only && sb_string_utf8_length((string_t *)only) == 4
            && strncasecmp(sb_string_utf8((string_t *)only), "true", 4) == 0);
#ifdef __linux__
        // No interface has an IPv6 address when the file is empty.
        FILE *interfaces = fopen("/proc/net/if_inet6", "r");
        int has_one = interfaces && fgetc(interfaces) != EOF;
        if (interfaces) {
            fclose(interfaces);
        }
        answer = answer && has_one;
#endif
        __atomic_store_n(&known, answer, __ATOMIC_RELAXED);
    }
    return answer;
}

static int net_end_of(void *address, int port, int prefers6, net_end_t *end) {
    memset(end, 0, sizeof(*end));
    int is6 = *(spacebound_class_t **)address == net.address6;
    void *array = is6 ? net.bytes6(address) : net.bytes4(address);
    unsigned char bytes[16];
    for (int i = 0; i < (is6 ? 16 : 4); i++) {
        bytes[i] = (unsigned char)((int8_t *)ARRAY_DATA(array))[i];
    }
    if (!is6 && !(prefers6 && spacebound_net_ipv6())) {
        end->in4.sin_family = AF_INET;
        end->in4.sin_port = htons((uint16_t)port);
        memcpy(&end->in4.sin_addr, bytes, 4);
        return sizeof(end->in4);
    }
    if (!spacebound_net_ipv6()) {
        spacebound_throw_builtin("java/net/SocketException", "IPv6 protocol family unavailable");
        return -1;
    }
    end->in6.sin6_family = AF_INET6;
    end->in6.sin6_port = htons((uint16_t)port);
    unsigned char *to = end->in6.sin6_addr.s6_addr;
    if (is6) {
        memcpy(to, bytes, 16);
        end->in6.sin6_scope_id = (uint32_t)net.scope6(address);
    } else if (memcmp(bytes, "\0\0\0\0", 4) != 0) {
        // An IPv4 address, as IPv6 writes it. The wildcard stays the wildcard.
        to[10] = 0xFF;
        to[11] = 0xFF;
        memcpy(to + 12, bytes, 4);
    }
    return sizeof(end->in6);
}

int sb_net_throw(int error) {
    const char *name = "java/net/SocketException";
    switch (error) {
    case EINPROGRESS: return 0;
    case EPROTO: name = "java/net/ProtocolException"; break;
    case ECONNREFUSED:
    case ETIMEDOUT:
    case ENOTCONN: name = "java/net/ConnectException"; break;
    case EHOSTUNREACH: name = "java/net/NoRouteToHostException"; break;
    case EADDRINUSE:
    case EADDRNOTAVAIL:
    case EACCES:
    case EPERM: name = "java/net/BindException"; break;
    default: break;
    }
    spacebound_throw_builtin(name, strerror(error));
    return IOS_THROWN;
}

int spacebound_net_socket(int prefers6, int stream, int reuse, int loopback) {
    (void)loopback; // Windows only.
    int is6 = prefers6 && spacebound_net_ipv6();
    int fd = socket(is6 ? AF_INET6 : AF_INET, stream ? SOCK_STREAM : SOCK_DGRAM, 0);
    if (fd < 0) {
        return sb_net_throw(errno);
    }
    int off = 0;
    int on = 1;
    if (is6 && setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, sizeof(off)) < 0
        || reuse && setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on)) < 0)
    {
        int error = errno;
        close(fd);
        return sb_net_throw(error);
    }
#ifdef SO_NOSIGPIPE
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
#endif
    return fd;
}

void spacebound_net_bind(int32_t *fd, int prefers6, int exclusive, void *address, int port) {
    (void)exclusive; // Windows only.
    net_end_t end;
    int length = net_end_of(address, port, prefers6, &end);
    if (length < 0) {
        return;
    }
    if (bind(*fd, &end.any, (socklen_t)length) != 0) {
        sb_net_throw(errno);
    }
}

void spacebound_net_listen(int32_t *fd, int backlog) {
    if (listen(*fd, backlog) < 0) {
        sb_net_throw(errno);
    }
}

int spacebound_net_connect(int prefers6, int32_t *fd, void *address, int port) {
    net_end_t end;
    int length = net_end_of(address, port, prefers6, &end);
    if (length < 0) {
        return IOS_THROWN;
    }
    sb_gc_enter_safe();
    int failed = connect(*fd, &end.any, (socklen_t)length) != 0;
    int error = errno;
    sb_gc_leave_safe();
    if (!failed) {
        return 1;
    }
    if (error == EINPROGRESS) {
        return IOS_UNAVAILABLE;
    }
    return error == EINTR ? IOS_INTERRUPTED : sb_net_throw(error);
}

int spacebound_net_accept(int32_t *fd, int32_t *made, void *ends) {
    net_end_t end;
    socklen_t length = sizeof(end);
    int accepted;
    int error;
    int listening = *fd;
    sb_gc_enter_safe();
    do {
        length = sizeof(end);
        accepted = accept(listening, &end.any, &length);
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
    void *address = sb_net_address(&end, NULL);
    void *object = spacebound_alloc((size_t)net.end_size);
    *(spacebound_class_t **)object = net.end;
    net.init_end(
        object, address, ntohs(end.any.sa_family == AF_INET6 ? end.in6.sin6_port : end.in4.sin_port));
    ((void **)ARRAY_DATA(ends))[0] = object;
    sb_gc_touch(ARRAY_DATA(ends));
    return 1;
}

void spacebound_net_shutdown(int32_t *fd, int how) {
    int which = how == 0 ? SHUT_RD : how == 1 ? SHUT_WR : SHUT_RDWR;
    if (shutdown(*fd, which) < 0 && errno != ENOTCONN) {
        sb_net_throw(errno);
    }
}

static int net_name(int32_t *fd, int remote, net_end_t *end) {
    socklen_t length = sizeof(*end);
    memset(end, 0, sizeof(*end));
    if ((remote ? getpeername(*fd, &end->any, &length) : getsockname(*fd, &end->any, &length)) < 0) {
#ifdef __APPLE__
        // XNU says EINVAL for a socket that the other end has closed.
        if (remote && errno == EINVAL) {
            errno = ENOTCONN;
        }
#endif
        sb_net_throw(errno);
        return 0;
    }
    return 1;
}

static int net_port(int32_t *fd, int remote) {
    net_end_t end;
    if (!net_name(fd, remote, &end)) {
        return IOS_THROWN;
    }
    return ntohs(end.any.sa_family == AF_INET6 ? end.in6.sin6_port : end.in4.sin_port);
}

int spacebound_net_local_port(int32_t *fd) {
    return net_port(fd, 0);
}

int spacebound_net_remote_port(int32_t *fd) {
    return net_port(fd, 1);
}

void *spacebound_net_local_address(int32_t *fd) {
    net_end_t end;
    return net_name(fd, 0, &end) ? sb_net_address(&end, NULL) : NULL;
}

void *spacebound_net_remote_address(int32_t *fd) {
    net_end_t end;
    return net_name(fd, 1, &end) ? sb_net_address(&end, NULL) : NULL;
}

int spacebound_net_get_option(int32_t *fd, int converts, int level, int option) {
    int value = 0;
    struct linger linger = {0, 0};
    unsigned char small = 0;
    void *to = &value;
    socklen_t length = sizeof(value);
    if (level == IPPROTO_IP && (option == IP_MULTICAST_TTL || option == IP_MULTICAST_LOOP)) {
        to = &small;
        length = sizeof(small);
    } else if (level == SOL_SOCKET && option == SO_LINGER) {
        to = &linger;
        length = sizeof(linger);
    }
    if (getsockopt(*fd, level, option, to, &length) < 0) {
        return sb_net_throw(errno);
    }
    if (to == &small) {
        return small;
    }
    if (to == &linger) {
        return linger.l_onoff ? linger.l_linger : -1;
    }
#ifdef __linux__
    // Linux gives twice the size that was set.
    if (converts && level == SOL_SOCKET && (option == SO_SNDBUF || option == SO_RCVBUF)) {
        value /= 2;
    }
#else
    (void)converts;
#endif
    return value;
}

void spacebound_net_set_option(int32_t *fd, int converts, int level, int option, int value, int is6) {
    struct linger linger = {value >= 0, value >= 0 ? value : 0};
    unsigned char small = (unsigned char)value;
    const void *from = &value;
    socklen_t length = sizeof(value);
    if (level == IPPROTO_IP && (option == IP_MULTICAST_TTL || option == IP_MULTICAST_LOOP)) {
        from = &small;
        length = sizeof(small);
    } else if (level == SOL_SOCKET && option == SO_LINGER) {
        from = &linger;
        length = sizeof(linger);
    }
    if (converts && level == IPPROTO_IP && option == IP_TOS) {
#ifdef __linux__
        int class = value;
        if (spacebound_net_ipv6()) {
            setsockopt(*fd, IPPROTO_IPV6, IPV6_TCLASS, &class, sizeof(class));
        }
#endif
        value &= 0xFE;
    }
#ifdef __APPLE__
    if (converts && level == SOL_SOCKET && (option == SO_SNDBUF || option == SO_RCVBUF)) {
        // The system refuses a size over its limit instead of using the limit.
        int limit = 0;
        size_t size = sizeof(limit);
        if (sysctlbyname("kern.ipc.maxsockbuf", &limit, &size, NULL, 0) == 0 && value > limit) {
            value = limit;
        }
    }
#endif
    if (converts && level == SOL_SOCKET && option == SO_RCVBUF && value < 1024) {
        value = 1024;
    }
    if (setsockopt(*fd, level, option, from, length) < 0) {
        sb_net_throw(errno);
        return;
    }
#ifdef __linux__
    if (level == IPPROTO_IPV6 && option == IPV6_TCLASS && is6) {
        // For the IPv4 addresses that the socket reaches.
        setsockopt(*fd, IPPROTO_IP, IP_TOS, from, length);
    }
#else
    (void)is6;
#endif
}

static int net_poll(int fd, int events, long long timeout, int *error) {
    struct pollfd one = {fd, (short)events, 0};
    int wait = timeout < -1 ? -1 : timeout > INT_MAX ? INT_MAX : (int)timeout;
    sb_gc_enter_safe();
    int count = poll(&one, 1, wait);
    *error = errno;
    sb_gc_leave_safe();
    return count < 0 ? -1 : count == 0 ? 0 : one.revents;
}

int spacebound_net_poll(int32_t *fd, int events, long long timeout) {
    int error;
    int found = net_poll(*fd, events, timeout, &error);
    if (found < 0) {
        return error == EINTR ? 0 : sb_net_throw(error);
    }
    return found;
}

static unsigned short icmp_checksum(const unsigned char *data, size_t length) {
    unsigned long sum = 0;
    while (length > 1) {
        sum += ((unsigned short)data[0] << 8) | data[1];
        data += 2;
        length -= 2;
    }
    if (length) {
        sum += (unsigned short)data[0] << 8;
    }
    while (sum >> 16) {
        sum = (sum & 0xffff) + (sum >> 16);
    }
    return (unsigned short)~sum;
}

static int ping4_address(const unsigned char *addr, int timeout_ms, const unsigned char *source, int ttl) {
    if (!addr || timeout_ms <= 0) {
        return 0;
    }
    if (addr[0] == 127) {
        return 1;
    }
    int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP);
    if (fd < 0) {
        return 0;
    }
    if (source) {
        struct sockaddr_in local;
        memset(&local, 0, sizeof(local));
        local.sin_family = AF_INET;
        memcpy(&local.sin_addr, source, 4);
        bind(fd, (struct sockaddr *)&local, sizeof(local));
    }
    if (ttl > 0) {
        setsockopt(fd, IPPROTO_IP, IP_TTL, &ttl, sizeof(ttl));
    }
    struct sockaddr_in target;
    memset(&target, 0, sizeof(target));
    target.sin_family = AF_INET;
    memcpy(&target.sin_addr, addr, 4);
    unsigned char packet[8] = {8, 0, 0, 0, 0, 1, 0, 0};
    unsigned short sum = icmp_checksum(packet, sizeof(packet));
    packet[2] = (unsigned char)(sum >> 8);
    packet[3] = (unsigned char)sum;
    int sent = (int)sendto(fd, packet, sizeof(packet), 0, (struct sockaddr *)&target, sizeof(target));
    if (sent < 0) {
        close(fd);
        return 0;
    }
    struct pollfd pfd = {fd, POLLIN, 0};
    int ready = poll(&pfd, 1, timeout_ms);
    int reachable = 0;
    if (ready > 0) {
        unsigned char reply[64];
        ssize_t got = recv(fd, reply, sizeof(reply), 0);
        if (got >= 2 && reply[0] == 0) {
            reachable = 1;
        }
    }
    close(fd);
    return reachable;
}

static int ping6_address(const unsigned char *addr, int timeout_ms, const unsigned char *source, int scope) {
    if (!addr || timeout_ms <= 0) {
        return 0;
    }
    static const unsigned char loopback[16] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1};
    if (memcmp(addr, loopback, 16) == 0) {
        return 1;
    }
    int fd = socket(AF_INET6, SOCK_DGRAM, IPPROTO_ICMPV6);
    if (fd < 0) {
        return 0;
    }
    if (source) {
        struct sockaddr_in6 local;
        memset(&local, 0, sizeof(local));
        local.sin6_family = AF_INET6;
        memcpy(&local.sin6_addr, source, 16);
        bind(fd, (struct sockaddr *)&local, sizeof(local));
    }
    struct sockaddr_in6 target;
    memset(&target, 0, sizeof(target));
    target.sin6_family = AF_INET6;
    memcpy(&target.sin6_addr, addr, 16);
    target.sin6_scope_id = (uint32_t)scope;
    unsigned char packet[8] = {128, 0, 0, 0, 0, 1, 0, 0};
    int sent = (int)sendto(fd, packet, sizeof(packet), 0, (struct sockaddr *)&target, sizeof(target));
    if (sent < 0) {
        close(fd);
        return 0;
    }
    struct pollfd pfd = {fd, POLLIN, 0};
    int ready = poll(&pfd, 1, timeout_ms);
    int reachable = 0;
    if (ready > 0) {
        unsigned char reply[64];
        ssize_t got = recv(fd, reply, sizeof(reply), 0);
        if (got >= 2 && reply[0] == 129) {
            reachable = 1;
        }
    }
    close(fd);
    return reachable;
}

int spacebound_inet4_reachable(void *impl, void *address, int timeout, void *source, int ttl) {
    (void)impl;
    if (!address || ((array_header_t *)address)->length != 4) {
        return 0;
    }
    const unsigned char *source_bytes =
        source && ((array_header_t *)source)->length == 4 ? (const unsigned char *)ARRAY_DATA(source) : NULL;
    return ping4_address((const unsigned char *)ARRAY_DATA(address), timeout, source_bytes, ttl);
}

int spacebound_inet6_reachable(
    void *impl, void *address, int scope, int timeout, void *source, int ttl, int source_scope) {
    (void)impl;
    (void)ttl;
    (void)source_scope;
    if (!address || ((array_header_t *)address)->length != 16) {
        return 0;
    }
    const unsigned char *source_bytes =
        source && ((array_header_t *)source)->length == 16 ? (const unsigned char *)ARRAY_DATA(source) : NULL;
    return ping6_address((const unsigned char *)ARRAY_DATA(address), timeout, source_bytes, scope);
}

int spacebound_net_poll_selector(long long address, int nfds, int timeout) {
    int result;
    NIO_CALL(result, poll((struct pollfd *)(intptr_t)address, (nfds_t)nfds, timeout));
    if (result < 0) {
        return sb_nio_errno == EINTR ? -3 : sb_net_throw(sb_nio_errno);
    }
    return result;
}

int spacebound_net_poll_connect(int32_t *fd, long long timeout) {
    int error;
    int found = net_poll(*fd, POLLOUT, timeout, &error);
    if (found < 0) {
        if (error != EINTR) {
            sb_net_throw(error);
        }
        return 0;
    }
    if (found == 0) {
        return 0;
    }
    int failed = 0;
    socklen_t length = sizeof(failed);
    if (getsockopt(*fd, SOL_SOCKET, SO_ERROR, &failed, &length) < 0) {
        failed = errno;
    } else if (!failed && (found & POLLHUP)) {
        failed = ENOTCONN;
    }
    if (failed) {
        sb_net_throw(failed);
        return 0;
    }
    return 1;
}

int spacebound_net_available(int32_t *fd) {
    int count = 0;
    if (ioctl(*fd, FIONREAD, &count) != 0) {
        return sb_net_throw(errno);
    }
    return count;
}

#ifdef MSG_NOSIGNAL
#define NET_NO_SIGNAL MSG_NOSIGNAL
#else
#define NET_NO_SIGNAL 0
#endif

int spacebound_net_send_urgent(int32_t *fd, int byte) {
    char data = (char)byte;
    sb_gc_enter_safe();
    ssize_t count = send(*fd, &data, 1, MSG_OOB | NET_NO_SIGNAL);
    int error = errno;
    sb_gc_leave_safe();
    if (count >= 0) {
        return (int)count;
    }
    if (error == EAGAIN || error == EWOULDBLOCK) {
        return IOS_UNAVAILABLE;
    }
    return error == EINTR ? IOS_INTERRUPTED : sb_net_throw(error);
}

int sb_net_failed_transfer(int error) {
    if (error == EAGAIN || error == EWOULDBLOCK) {
        return IOS_UNAVAILABLE;
    }
    if (error == EINTR) {
        return IOS_INTERRUPTED;
    }
    spacebound_throw_builtin("java/io/IOException", strerror(error));
    return IOS_THROWN;
}

int spacebound_net_read(int32_t *fd, long long address, int length) {
    int number = *fd;
    sb_gc_enter_safe();
    ssize_t count = read(number, (void *)(intptr_t)address, (size_t)length);
    int error = errno;
    sb_gc_leave_safe();
    if (count > 0) {
        return (int)count;
    }
    if (count == 0) {
        return IOS_EOF;
    }
    if (error == ECONNRESET || error == EPIPE) {
        spacebound_throw_builtin("sun/net/ConnectionResetException", "Connection reset");
        return IOS_THROWN;
    }
    return sb_net_failed_transfer(error);
}

int spacebound_net_write(int32_t *fd, long long address, int length) {
    int number = *fd;
    sb_gc_enter_safe();
    // The dispatcher also writes to pipes.
    ssize_t count = write(number, (void *)(intptr_t)address, (size_t)length);
    int error = errno;
    sb_gc_leave_safe();
    return count >= 0 ? (int)count : sb_net_failed_transfer(error);
}

void spacebound_net_configure_blocking(int32_t *fd, int blocking) {
    int flags = fcntl(*fd, F_GETFL);
    int wanted = blocking ? flags & ~O_NONBLOCK : flags | O_NONBLOCK;
    if (flags < 0 || flags != wanted && fcntl(*fd, F_SETFL, wanted) < 0) {
        sb_throw_errno();
    }
}

void spacebound_net_close(int32_t *fd) {
    int number = *fd;
    if (number != -1) {
        *fd = -1;
        if (close(number) < 0) {
            sb_throw_errno();
        }
    }
}

// Puts one end of a closed pair in place of the socket, so that a thread that
// is about to use it finds the end of the stream, and no other file takes its
// number. `close` follows when no thread uses it any more.
void spacebound_net_pre_close(int32_t *fd) {
    static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
    static int marker = -1;
    pthread_mutex_lock(&mutex);
    if (marker < 0) {
        int pair[2];
        if (socketpair(PF_UNIX, SOCK_STREAM, 0, pair) == 0) {
            marker = pair[0];
#ifdef SO_NOSIGPIPE
            int on = 1;
            setsockopt(marker, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
#endif
            close(pair[1]);
        }
    }
    pthread_mutex_unlock(&mutex);
    if (marker >= 0 && *fd >= 0 && dup2(marker, *fd) < 0) {
        sb_throw_errno();
    }
}

// A signal makes a blocked system call return.
#ifdef __linux__
#define NET_WAKE_SIGNAL (SIGRTMAX - 2)
#else
#define NET_WAKE_SIGNAL SIGIO
#endif

static void net_woken(int signal) {
    (void)signal;
}

static void net_handle_wake(void) {
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_handler = net_woken;
    sigemptyset(&action.sa_mask);
    sigaction(NET_WAKE_SIGNAL, &action, NULL);
}

long long spacebound_net_current_thread(void) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, net_handle_wake);
    return (long long)(intptr_t)pthread_self();
}

void spacebound_net_wake(long long thread) {
    if (thread) {
        pthread_kill((pthread_t)(intptr_t)thread, NET_WAKE_SIGNAL);
    }
}

// Kept for libraries built before InetAddress.resolver() was compiled from
// the JDK, so that they still link and use the built-in resolver. New builds
// run the JDK's own ServiceLoader path, including user providers.
void *spacebound_net_resolver(void) {
    return *net.resolver;
}

void *spacebound_net_trace_of(void *exception) {
    return exception;
}

void spacebound_net_copy_trace(void *exception, void *from) {
    const trace_entry_t *trace = NULL;
    size_t count = 0;
    if (sb_lookup_exception_trace(from, &trace, &count)) {
        sb_remember_exception_trace(exception, trace, count);
    }
}

void *spacebound_net_same_exception(void *exception, void *end) {
    (void)end;
    return exception;
}

int spacebound_net_is_logged(void *logger, void *level) {
    (void)logger;
    (void)level;
    return 0;
}


// Whether a socket for both kinds of address needs an option for both.
int spacebound_net_sets_both_options(void) {
#ifdef __linux__
    return 1;
#else
    return 0;
#endif
}

int spacebound_net_mixes_options(void) {
#ifdef __APPLE__
    return 0;
#else
    return 1;
#endif
}

void *spacebound_net_host_name(void *resolver) {
    (void)resolver;
    char name[NI_MAXHOST + 1];
    if (gethostname(name, sizeof(name)) != 0) {
        snprintf(name, sizeof(name), "localhost");
    }
    name[sizeof(name) - 1] = 0;
    return spacebound_new_string(name, (int)strlen(name));
}

void *spacebound_net_host_of(void *resolver, void *address) {
    (void)resolver;
    net_end_t end;
    memset(&end, 0, sizeof(end));
    int length = ((array_header_t *)address)->length;
    unsigned char *to = length == 4 ? (unsigned char *)&end.in4.sin_addr : end.in6.sin6_addr.s6_addr;
    for (int i = 0; i < length; i++) {
        to[i] = (unsigned char)((int8_t *)ARRAY_DATA(address))[i];
    }
    end.any.sa_family = length == 4 ? AF_INET : AF_INET6;
    char name[NI_MAXHOST + 1];
    sb_gc_enter_safe();
    int failed = getnameinfo(
        &end.any, length == 4 ? sizeof(end.in4) : sizeof(end.in6), name, sizeof(name), NULL, 0, NI_NAMEREQD);
    sb_gc_leave_safe();
    if (failed) {
        spacebound_throw_builtin("java/net/UnknownHostException", NULL);
        return NULL;
    }
    return spacebound_new_string(name, (int)strlen(name));
}

// The bits of InetAddressResolver.LookupPolicy.
#define LOOKUP_IPV4 1
#define LOOKUP_IPV6 2
#define LOOKUP_IPV4_FIRST 4
#define LOOKUP_IPV6_FIRST 8

static int same_address(const struct addrinfo *a, const struct addrinfo *b) {
    if (a->ai_family != b->ai_family) {
        return 0;
    }
    const net_end_t *x = (const net_end_t *)a->ai_addr;
    const net_end_t *y = (const net_end_t *)b->ai_addr;
    return a->ai_family == AF_INET6
        ? memcmp(&x->in6.sin6_addr, &y->in6.sin6_addr, 16) == 0 && x->in6.sin6_scope_id == y->in6.sin6_scope_id
        : memcmp(&x->in4.sin_addr, &y->in4.sin_addr, 4) == 0;
}

void *spacebound_net_lookup(void *resolver, void *host, int wanted) {
    (void)resolver;
    string_t *text = host;
    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_flags = AI_CANONNAME;
    hints.ai_family = !(wanted & LOOKUP_IPV6) ? AF_INET : !(wanted & LOOKUP_IPV4) ? AF_INET6 : AF_UNSPEC;
    struct addrinfo *found = NULL;
    char *name = strndup(sb_string_utf8(text), (size_t)sb_string_utf8_length(text));
    sb_gc_enter_safe();
    int failed = getaddrinfo(name, NULL, &hints, &found);
    int error = errno;
    sb_gc_leave_safe();
    if (failed) {
        const char *reason = failed == EAI_SYSTEM ? strerror(error) : gai_strerror(failed);
        size_t size = strlen(name) + strlen(reason) + 3;
        char *message = malloc(size);
        snprintf(message, size, "%s: %s", name, reason);
        spacebound_throw_builtin("java/net/UnknownHostException", message);
        free(message);
        free(name);
        return NULL;
    }
    free(name);
    struct addrinfo *kept[256];
    int count = 0;
    // First the family that goes first, if one does.
    int first = wanted & LOOKUP_IPV6_FIRST ? AF_INET6 : wanted & LOOKUP_IPV4_FIRST ? AF_INET : AF_UNSPEC;
    for (int pass = first == AF_UNSPEC ? 1 : 0; pass < 2; pass++) {
        for (struct addrinfo *one = found; one && count < 256; one = one->ai_next) {
            if (one->ai_family != AF_INET && one->ai_family != AF_INET6
                || first != AF_UNSPEC && (one->ai_family == first) != (pass == 0))
            {
                continue;
            }
            int known = 0;
            for (int i = 0; i < count; i++) {
                known |= same_address(kept[i], one);
            }
            if (!known) {
                kept[count++] = one;
            }
        }
    }
    void *addresses = spacebound_new_objarray(net.address, count);
    for (int i = 0; i < count && !spacebound_pending; i++) {
        ((void **)ARRAY_DATA(addresses))[i] = sb_net_address((const net_end_t *)kept[i]->ai_addr, host);
    }
    freeaddrinfo(found);
    return addresses;
}

void *spacebound_net_lookup_ipv4(void *resolver, void *host) {
    return spacebound_net_lookup(resolver, host, LOOKUP_IPV4);
}

int spacebound_net_is_bound(void *address) {
    net_end_t end;
    int length = net_end_of(address, 0, 0, &end);
    if (length < 0) {
        return 0;
    }
    int fd = socket(end.any.sa_family, SOCK_DGRAM, 0);
    int bound = fd >= 0 && bind(fd, &end.any, (socklen_t)length) == 0;
    if (fd >= 0) {
        close(fd);
    }
    return bound;
}
