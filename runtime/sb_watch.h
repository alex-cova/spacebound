// The natives of sun.nio.fs.LinuxWatchService: changes in directories, with
// inotify. On macOS the JDK's own PollingWatchService needs none. The mounted
// file systems follow, for sun.nio.fs.LinuxNativeDispatcher.

#ifdef __linux__
#include <mntent.h>
#include <sys/inotify.h>

int spacebound_watch_event_size(void) {
    return (int)sizeof(struct inotify_event);
}

void *spacebound_watch_event_offsets(void) {
    static const int32_t offsets[] = {
        offsetof(struct inotify_event, wd), offsetof(struct inotify_event, mask), offsetof(struct inotify_event, cookie),
        offsetof(struct inotify_event, len), offsetof(struct inotify_event, name)};
    void *made = spacebound_new_primitive_array('I', 5);
    if (made) {
        memcpy(ARRAY_DATA(made), offsets, sizeof(offsets));
    }
    return made;
}

int spacebound_watch_init(void) {
    int fd;
    NIO_CALL(fd, inotify_init());
    return fd;
}

int spacebound_watch_add(int fd, long long path, int mask) {
    int descriptor;
    NIO_CALL(descriptor, inotify_add_watch(fd, PATH(path), (uint32_t)mask));
    return descriptor;
}

void spacebound_watch_remove(int fd, int descriptor) {
    int result;
    NIO_CALL(result, inotify_rm_watch(fd, descriptor));
}

void spacebound_watch_configure_blocking(int fd, int is_blocking) {
    int flags, result;
    NIO_CALL(flags, fcntl(fd, F_GETFL));
    if (flags != -1) {
        NIO_CALL(result, fcntl(fd, F_SETFL, is_blocking ? flags & ~O_NONBLOCK : flags | O_NONBLOCK));
    }
}

void spacebound_watch_socketpair(void *into) {
    int pair[2], result;
    NIO_CALL(result, socketpair(PF_UNIX, SOCK_STREAM, 0, pair));
    if (result != -1) {
        ((int32_t *)ARRAY_DATA(into))[0] = pair[0];
        ((int32_t *)ARRAY_DATA(into))[1] = pair[1];
    }
}

// Waits until one of the two has something to read.
int spacebound_watch_poll(int first, int second) {
    struct pollfd both[2] = {{first, POLLIN, 0}, {second, POLLIN, 0}};
    int ready;
    NIO_CALL(ready, poll(both, 2, -1));
    return ready;
}

// The JDK's looks up the fields of UnixMountEntry.
void spacebound_nio_linux_init(void) {}

long long spacebound_nio_setmntent(long long path, long long mode) {
    FILE *list = NULL;
    do {
        errno = 0;
        list = setmntent(PATH(path), (const char *)(intptr_t)mode);
    } while (!list && errno == EINTR);
    if (!list) {
        sb_nio_errno = errno;
    }
    return (long long)(intptr_t)list;
}

// Fills the entry with the next file system. -1 is after the last.
int spacebound_nio_getmntent(long long list, void *entry, long long buffer, int size) {
    struct mntent found;
    spacebound_class_t *cls = sb_lookup_class("sun/nio/fs/UnixMountEntry");
    if (!cls || !getmntent_r((FILE *)(intptr_t)list, &found, (char *)(intptr_t)buffer, size)) {
        return -1;
    }
    sb_set_private_ref(cls, entry, "name", sb_bytes_of(found.mnt_fsname, strlen(found.mnt_fsname)));
    sb_set_private_ref(cls, entry, "dir", sb_bytes_of(found.mnt_dir, strlen(found.mnt_dir)));
    sb_set_private_ref(cls, entry, "fstype", sb_bytes_of(found.mnt_type, strlen(found.mnt_type)));
    sb_set_private_ref(cls, entry, "opts", sb_bytes_of(found.mnt_opts, strlen(found.mnt_opts)));
    return 0;
}

void spacebound_nio_endmntent(long long list) {
    endmntent((FILE *)(intptr_t)list);
}
#endif
