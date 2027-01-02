// The native methods of sun.nio.fs and sun.nio.ch for files. Paths are
// addresses of C strings.

#include "internal/posix.h"
#include "internal/object.h"
#include "internal/core.h"
#include "internal/image.h"
#include "internal/io.h"

// A lone surrogate becomes "?"; the JVM rejects it.
void *sb_bytes_of(const char *data, size_t length) {
    void *array = spacebound_new_primitive_array('B', (int)length);
    if (!spacebound_pending) {
        memcpy(ARRAY_DATA(array), data, (size_t)length);
    }
    return array;
}

// sun.nio.fs.UnixNativeDispatcher. Paths are addresses of C strings. A failed
// call leaves its errno for `spacebound_nio_error`, which compiled code turns
// into a UnixException.

_Thread_local int sb_nio_errno;

int spacebound_nio_error(void) {
    int error = sb_nio_errno;
    sb_nio_errno = 0;
    return error;
}

// A read or a write of a channel, which a signal ends: the JDK then looks at
// whether the channel was closed, and calls again if it was not.
#define NIO_TRANSFER(result, call)                 \
    do {                                           \
        sb_gc_enter_safe();                        \
        result = (call);                           \
        int nio_error_ = errno;                    \
        sb_gc_leave_safe();                        \
        sb_nio_errno = result == -1 ? nio_error_ : 0; \
    } while (0)

#define NIO_VOID(name, parameters, call) \
    void spacebound_nio_##name parameters { \
        long long result;                \
        NIO_CALL(result, call);          \
    }

NIO_VOID(close, (int fd), close(fd))
NIO_VOID(link, (long long from, long long to), link(PATH(from), PATH(to)))
NIO_VOID(unlink, (long long path), unlink(PATH(path)))
NIO_VOID(rename, (long long from, long long to), rename(PATH(from), PATH(to)))
NIO_VOID(mkdir, (long long path, int mode), mkdir(PATH(path), (mode_t)mode))
NIO_VOID(rmdir, (long long path), rmdir(PATH(path)))
NIO_VOID(symlink, (long long target, long long link), symlink(PATH(target), PATH(link)))
NIO_VOID(chown, (long long path, int uid, int gid), chown(PATH(path), (uid_t)uid, (gid_t)gid))
NIO_VOID(lchown, (long long path, int uid, int gid), lchown(PATH(path), (uid_t)uid, (gid_t)gid))
NIO_VOID(fchown, (int fd, int uid, int gid), fchown(fd, (uid_t)uid, (gid_t)gid))
NIO_VOID(chmod, (long long path, int mode), chmod(PATH(path), (mode_t)mode))
NIO_VOID(fchmod, (int fd, int mode), fchmod(fd, (mode_t)mode))

// A file without a name that has those bytes, for reading.
static int nameless_file(const void *data, size_t size) {
    FILE *copy = tmpfile();
    int fd = -1;
    if (copy && fwrite(data, 1, size, copy) == size && fflush(copy) == 0) {
        fd = fcntl(fileno(copy), F_DUPFD_CLOEXEC, 0);
    }
    sb_nio_errno = fd < 0 || lseek(fd, 0, SEEK_SET) < 0 ? errno : 0;
    if (copy) {
        fclose(copy);
    }
    return fd;
}

#define IMAGE_DIRECTORY "\0directory of the image\0"

static int is_jdk_path(const char *path) {
    return sb_is_below(path, JDK_HOME, sizeof(JDK_HOME) - 1) && path[sizeof(JDK_HOME) - 1] == '/';
}

// A channel needs a file of the system, so it gets a copy without a name. The
// file for a directory has its path; see `image_directory`.
static int image_copy_open(const char *path, int flags) {
    jdk_file_t file;
    if ((flags & O_ACCMODE) != O_RDONLY) {
        sb_nio_errno = EROFS;
        return -1;
    }
    // A file of the JDK. From 23 on, `Security` reads `java.security` this way.
    if (is_jdk_path(path)) {
        int open_file = sb_jdk_file_open(path);
        if (open_file < 0) {
            sb_nio_errno = ENOENT;
            return -1;
        }
        const jdk_file_t *held = sb_jdk_file_state(open_file).file;
        sb_jdk_file_close(open_file);
        return nameless_file(held->data, (size_t)held->size);
    }
    if (sb_image_file(path, &file) == 0) {
        return nameless_file(file.data, (size_t)file.size);
    }
    char text[sizeof(IMAGE_DIRECTORY) + PATH_MAX];
    size_t length = strlen(path);
    if (errno != EISDIR || length > PATH_MAX) {
        sb_nio_errno = errno;
        return -1;
    }
    memcpy(text, IMAGE_DIRECTORY, sizeof(IMAGE_DIRECTORY));
    memcpy(text + sizeof(IMAGE_DIRECTORY), path, length);
    return nameless_file(text, sizeof(IMAGE_DIRECTORY) + length);
}

// The path of the directory in the image that a descriptor stands for, and a
// name below it. 0 if it stands for something else, with the error of a file
// that is no directory.
static int image_directory(int fd, const char *name, char path[2 * PATH_MAX]) {
    char text[sizeof(IMAGE_DIRECTORY) + PATH_MAX];
    ssize_t length = pread(fd, text, sizeof(text), 0) - (ssize_t)sizeof(IMAGE_DIRECTORY);
    if (length <= 0 || memcmp(text, IMAGE_DIRECTORY, sizeof(IMAGE_DIRECTORY)) != 0) {
        errno = ENOTDIR;
        return 0;
    }
    snprintf(path, 2 * PATH_MAX, "%.*s%s%s", (int)length, text + sizeof(IMAGE_DIRECTORY), *name ? "/" : "", name);
    return 1;
}

int spacebound_nio_open(long long path, int flags, int mode) {
    int fd;
    if (sb_is_image_path(PATH(path)) || is_jdk_path(PATH(path))) {
        return image_copy_open(PATH(path), flags);
    }
    NIO_CALL(fd, open(PATH(path), flags | O_CLOEXEC, (mode_t)mode));
    return fd;
}

int spacebound_nio_read(int fd, long long buffer, int length) {
    int count;
    NIO_CALL(count, (int)read(fd, (void *)(intptr_t)buffer, (size_t)length));
    return count;
}

int spacebound_nio_write(int fd, long long buffer, int length) {
    int count;
    NIO_CALL(count, (int)write(fd, (void *)(intptr_t)buffer, (size_t)length));
    return count;
}

// 0 or the errno; not an exception.
int spacebound_nio_access(long long path, int mode) {
    return sb_file_access(PATH(path), mode) == 0 ? 0 : errno;
}

// The `access0` of JDK builds that throw instead of returning the errno
// (Oracle's 21.0.11).
void spacebound_nio_check_access(long long path, int mode) {
    sb_nio_errno = sb_file_access(PATH(path), mode) == 0 ? 0 : errno;
}

// `UnixNativeDispatcher.exists0`, which some JDK 21 builds have: whether
// anything is at the path. Not an exception.
int spacebound_nio_exists(long long path) {
    return sb_file_access(PATH(path), F_OK) == 0;
}

void *spacebound_nio_getcwd(void) {
    char path[PATH_MAX + 1];
    if (!getcwd(path, sizeof(path))) {
        sb_nio_errno = errno;
        return NULL;
    }
    return sb_bytes_of(path, strlen(path));
}

void *spacebound_nio_readlink(long long path) {
    char target[PATH_MAX + 1];
    ssize_t length = readlink(PATH(path), target, sizeof(target));
    if (length < 0) {
        sb_nio_errno = errno;
        return NULL;
    }
    return sb_bytes_of(target, (size_t)length);
}

void *spacebound_nio_realpath(long long path) {
    char resolved[PATH_MAX + 1];
    if ((sb_is_image_path(PATH(path)) && sb_image_entry(PATH(path)) != -2)
        || (is_jdk_path(PATH(path)) && sb_jdk_file_size(PATH(path) + sizeof(JDK_HOME)) >= 0)) {
        return sb_bytes_of(PATH(path), sb_without_slashes(PATH(path)));
    }
    if (!realpath(PATH(path), resolved)) {
        sb_nio_errno = errno;
        return NULL;
    }
    return sb_bytes_of(resolved, strlen(resolved));
}

void *spacebound_nio_strerror(int error) {
    char text[1024];
#ifdef __APPLE__
    strerror_r(error, text, sizeof(text));
#else
    snprintf(text, sizeof(text), "%s", strerror(error));
#endif
    return sb_bytes_of(text, strlen(text));
}

long long spacebound_nio_opendir(long long path) {
    listing_t *list = sb_list_directory(PATH(path));
    if (!list) {
        sb_nio_errno = errno;
    }
    return (long long)(intptr_t)list;
}

void spacebound_nio_closedir(long long dir) {
    sb_listing_free((listing_t *)(intptr_t)dir);
}

void *spacebound_nio_readdir(long long dir) {
    listing_t *list = (listing_t *)(intptr_t)dir;
    if (list->next == list->count) {
        sb_nio_errno = 0;
        return NULL;
    }
    const char *name = list->names[list->next++];
    return sb_bytes_of(name, strlen(name));
}

// The fields of UnixFileAttributes, in the order that `emitFileAttributes`
// reads them. The last says whether the birth time is known
// (`birthtime_available`, which JDK 27 has).
static _Thread_local long long nio_attributes[17];

long long *spacebound_nio_attributes(void) {
    return nio_attributes;
}

static int nio_attributes_of(int failed, const struct stat *st) {
    if (failed) {
        return errno;
    }
#ifdef __APPLE__
    struct timespec atime = st->st_atimespec, mtime = st->st_mtimespec, ctime = st->st_ctimespec;
    // The JDK's own natives store only the seconds of the birth time on macOS.
    struct timespec birth = {st->st_birthtimespec.tv_sec, 0};
    long long birth_known = 1;
#else
    struct timespec atime = st->st_atim, mtime = st->st_mtim, ctime = st->st_ctim;
    struct timespec birth = {0, 0};
    long long birth_known = 0;
#endif
    long long fields[17] = {st->st_mode, (long long)st->st_ino, (long long)st->st_dev, (long long)st->st_rdev,
        (long long)st->st_nlink, st->st_uid, st->st_gid, (long long)st->st_size, atime.tv_sec, atime.tv_nsec,
        mtime.tv_sec, mtime.tv_nsec, ctime.tv_sec, ctime.tv_nsec, birth.tv_sec, birth.tv_nsec, birth_known};
    memcpy(nio_attributes, fields, sizeof(fields));
    return 0;
}

// `fields` is the address of the first of the four fields of a
// sun.nio.fs.UnixFileStoreAttributes.
void spacebound_nio_statvfs(long long path, long long *fields) {
    struct statvfs st;
    int result;
    NIO_CALL(result, statvfs(PATH(path), &st));
    if (result == 0) {
        fields[0] = (long long)st.f_frsize;
        fields[1] = (long long)st.f_blocks;
        fields[2] = (long long)st.f_bfree;
        fields[3] = (long long)st.f_bavail;
    }
}

int spacebound_nio_stat(long long path) {
    struct stat st;
    return nio_attributes_of(sb_file_stat(PATH(path), &st) != 0, &st);
}

void spacebound_nio_lstat(long long path) {
    struct stat st;
    sb_nio_errno = nio_attributes_of((sb_is_image_path(PATH(path)) || is_jdk_path(PATH(path)) ? sb_file_stat(PATH(path), &st) : lstat(PATH(path), &st)) != 0, &st);
}

void spacebound_nio_fstat(int fd) {
    struct stat st;
    sb_nio_errno = nio_attributes_of(fstat(fd, &st) != 0, &st);
}

int spacebound_nio_dup(int fd) {
    int copy;
    NIO_CALL(copy, dup(fd));
    return copy;
}

int spacebound_nio_openat(int dirfd, long long path, int flags, int mode) {
    int fd;
    char inside[2 * PATH_MAX];
    NIO_CALL(fd, openat(dirfd, PATH(path), flags | O_CLOEXEC, (mode_t)mode));
    if (fd == -1 && sb_nio_errno == ENOTDIR && image_directory(dirfd, PATH(path), inside)) {
        return image_copy_open(inside, flags);
    }
    return fd;
}

void spacebound_nio_unlinkat(int dirfd, long long path, int flags) {
    long long result;
    NIO_CALL(result, unlinkat(dirfd, PATH(path), flags));
}

void spacebound_nio_mknod(long long path, int mode, long long device) {
    long long result;
    NIO_CALL(result, mknod(PATH(path), (mode_t)mode, (dev_t)device));
}

void spacebound_nio_renameat(int olddir, long long oldpath, int newdir, long long newpath) {
    long long result;
    NIO_CALL(result, renameat(olddir, PATH(oldpath), newdir, PATH(newpath)));
}

void spacebound_nio_fstatat(int dirfd, long long path, int flags, void *attributes) {
    (void)attributes;
    struct stat st;
    char inside[2 * PATH_MAX];
    int failed = fstatat(dirfd, PATH(path), &st, flags) != 0;
    if (failed && errno == ENOTDIR && image_directory(dirfd, PATH(path), inside)) {
        failed = sb_file_stat(inside, &st) != 0;
    }
    sb_nio_errno = nio_attributes_of(failed, &st);
}

// These two read the list of mounted file systems.
void spacebound_nio_rewind(long long file) {
    rewind((FILE *)(intptr_t)file);
}

// The length of the next line, or -1 after the last.
int spacebound_nio_getlinelen(long long file) {
    char *line = NULL;
    size_t room = 0;
    ssize_t length = getline(&line, &room, (FILE *)(intptr_t)file);
    free(line);
    return length > INT_MAX ? INT_MAX : (int)length;
}

long long spacebound_nio_fdopendir(int fd) {
    char inside[2 * PATH_MAX];
    DIR *dir = fdopendir(fd);
    if (!dir) {
        listing_t *list = errno == ENOTDIR && image_directory(fd, "", inside) ? sb_list_directory(inside) : NULL;
        if (list) {
            close(fd);
        } else {
            sb_nio_errno = errno;
        }
        return (long long)(intptr_t)list;
    }
    listing_t *list = calloc(1, sizeof(listing_t));
    if (!list) {
        closedir(dir);
        sb_nio_errno = ENOMEM;
        return 0;
    }
    for (struct dirent *entry; (entry = readdir(dir));) {
        if (strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0) {
            sb_listing_add(list, entry->d_name, strlen(entry->d_name));
        }
    }
    closedir(dir);
    return (long long)(intptr_t)list;

}

int spacebound_nio_fgetxattr(int fd, long long name, long long value, int size) {
    int result;
#ifdef __APPLE__
    NIO_CALL(result, (int)fgetxattr(fd, PATH(name), (void *)(intptr_t)value, (size_t)size, 0, 0));
#else
    NIO_CALL(result, (int)fgetxattr(fd, PATH(name), (void *)(intptr_t)value, (size_t)size));
#endif
    return result;
}

void spacebound_nio_fsetxattr(int fd, long long name, long long value, int size) {
    long long result;
#ifdef __APPLE__
    NIO_CALL(result, fsetxattr(fd, PATH(name), (const void *)(intptr_t)value, (size_t)size, 0, 0));
#else
    NIO_CALL(result, fsetxattr(fd, PATH(name), (const void *)(intptr_t)value, (size_t)size, 0));
#endif
}

void spacebound_nio_fremovexattr(int fd, long long name) {
    long long result;
#ifdef __APPLE__
    NIO_CALL(result, fremovexattr(fd, PATH(name), 0));
#else
    NIO_CALL(result, fremovexattr(fd, PATH(name)));
#endif
}

int spacebound_nio_flistxattr(int fd, long long value, int size) {
    int result;
#ifdef __APPLE__
    NIO_CALL(result, (int)flistxattr(fd, (char *)(intptr_t)value, (size_t)size, 0));
#else
    NIO_CALL(result, (int)flistxattr(fd, (char *)(intptr_t)value, (size_t)size));
#endif
    return result;
}

int spacebound_channel_set_direct(void *fd_address) {
    (void)fd_address;
    return 0;
}

struct timeval sb_micros_to_timeval(long long micros) {
    long long seconds = micros / 1000000;
    long long rest = micros % 1000000;
    if (rest < 0) {
        seconds--;
        rest += 1000000;
    }
    return (struct timeval){.tv_sec = seconds, .tv_usec = (int)rest};
}

static struct timespec nanos_to_timespec(long long nanos) {
    long long seconds = nanos / 1000000000;
    long long rest = nanos % 1000000000;
    if (rest < 0) {
        seconds--;
        rest += 1000000000;
    }
    return (struct timespec){.tv_sec = seconds, .tv_nsec = (long)rest};
}

#define NIO_TIMES(name, parameters, call)                                                  \
    void spacebound_nio_##name parameters {                                                \
        struct timeval times[2] = {sb_micros_to_timeval(accessed), sb_micros_to_timeval(modified)}; \
        int result;                                                                        \
        NIO_CALL(result, call);                                                            \
    }

NIO_TIMES(utimes, (long long path, long long accessed, long long modified), utimes(PATH(path), times))
NIO_TIMES(lutimes, (long long path, long long accessed, long long modified), lutimes(PATH(path), times))
NIO_TIMES(futimes, (int fd, long long accessed, long long modified), futimes(fd, times))

void spacebound_nio_futimens(int fd, long long accessed, long long modified) {
    struct timespec times[2] = {nanos_to_timespec(accessed), nanos_to_timespec(modified)};
    int result;
    NIO_CALL(result, futimens(fd, times));
}

// From JDK 25 on, with a directory descriptor and AT_SYMLINK_NOFOLLOW. The two
// times are in the order of futimens: access first, then modification.
void spacebound_nio_utimensat(int dirfd, long long path, long long accessed, long long modified, int flags) {
    struct timespec times[2] = {nanos_to_timespec(accessed), nanos_to_timespec(modified)};
    int result;
    NIO_CALL(result, utimensat(dirfd, PATH(path), times, flags));
}

static void *nio_name(const char *name) {
    if (!name || !name[0]) {
        sb_nio_errno = errno ? errno : ENOENT;
        return NULL;
    }
    return sb_bytes_of(name, strlen(name));
}

void *spacebound_nio_getpwuid(int uid) {
    char text[4096];
    struct passwd entry, *found = NULL;
    errno = getpwuid_r((uid_t)uid, &entry, text, sizeof(text), &found);
    return nio_name(found ? found->pw_name : NULL);
}

void *spacebound_nio_getgrgid(int gid) {
    char text[16384];
    struct group entry, *found = NULL;
    errno = getgrgid_r((gid_t)gid, &entry, text, sizeof(text), &found);
    return nio_name(found ? found->gr_name : NULL);
}

// -1 when there is no such name.
int spacebound_nio_getpwnam(long long name) {
    char text[4096];
    struct passwd entry, *found = NULL;
    getpwnam_r(PATH(name), &entry, text, sizeof(text), &found);
    return found ? (int)found->pw_uid : -1;
}

int spacebound_nio_getgrnam(long long name) {
    char text[16384];
    struct group entry, *found = NULL;
    getgrnam_r(PATH(name), &entry, text, sizeof(text), &found);
    return found ? (int)found->gr_gid : -1;
}

// The SUPPORTS_ constants of UnixNativeDispatcher: futimes, futimens, lutimes
// and extended attributes. On macOS the JDK has the time a file was made, and
// on Linux openat, which a SecureDirectoryStream needs.
int spacebound_nio_init(void) {
#ifdef __APPLE__
    return 4 | 8 | 16 | 32 | 65536;
#else
    return 2 | 4 | 8 | 16 | 32;
#endif
}

// sun.nio.fs.BsdNativeDispatcher

int spacebound_nio_clonefile(long long from, long long to, int flags) {
#ifdef __APPLE__
    int result;
    NIO_CALL(result, clonefile(PATH(from), PATH(to), (uint32_t)flags));
    return result;
#else
    (void)from;
    (void)to;
    (void)flags;
    sb_nio_errno = ENOTSUP;
    return -1;
#endif
}

#ifdef __APPLE__
static size_t attribute_times(
    struct attrlist *list, struct timespec *times, int which, long long modified, long long accessed,
    long long created) {
    memset(list, 0, sizeof(*list));
    list->bitmapcount = ATTR_BIT_MAP_COUNT;
    list->commonattr = (attrgroup_t)which;
    size_t count = 0;
    if (which & ATTR_CMN_CRTIME) {
        times[count++] = nanos_to_timespec(created);
    }
    if (which & ATTR_CMN_MODTIME) {
        times[count++] = nanos_to_timespec(modified);
    }
    if (which & ATTR_CMN_ACCTIME) {
        times[count++] = nanos_to_timespec(accessed);
    }
    return count * sizeof(struct timespec);
}

void spacebound_nio_setattrlist(
    long long path, int which, long long modified, long long accessed, long long created, long long options) {
    struct attrlist list;
    struct timespec times[3];
    size_t size = attribute_times(&list, times, which, modified, accessed, created);
    int result;
    NIO_CALL(result, setattrlist(PATH(path), &list, times, size, (unsigned int)options));
}

void spacebound_nio_fsetattrlist(
    int fd, int which, long long modified, long long accessed, long long created, long long options) {
    struct attrlist list;
    struct timespec times[3];
    size_t size = attribute_times(&list, times, which, modified, accessed, created);
    int result;
    NIO_CALL(result, fsetattrlist(fd, &list, times, size, (unsigned int)options));
}
#endif

// sun.nio.fs.UnixFileSystem: copies through the memory at `address`.
void spacebound_nio_buffered_copy(int to, int from, long long address, int size, long long cancel) {
    volatile int *cancelled = (volatile int *)(intptr_t)cancel;
    char *buffer = (char *)(intptr_t)address;
    for (;;) {
        ssize_t count;
        NIO_CALL(count, read(from, buffer, (size_t)size));
        if (count <= 0) {
            return;
        }
        if (cancelled && *cancelled) {
            sb_nio_errno = ECANCELED;
            return;
        }
        for (ssize_t done = 0; done < count;) {
            ssize_t written;
            NIO_CALL(written, write(to, buffer + done, (size_t)(count - done)));
            if (written < 0) {
                return;
            }
            done += written;
        }
    }
}

// sun.nio.ch.UnixFileDispatcherImpl, for FileChannel. A FileDescriptor arrives
// as the address of its number.


static long long channel_result(long long result) {
    int error = spacebound_nio_error();
    // A non-blocking descriptor with nothing to do yet. The JDK then waits for
    // it, where an interrupt can reach the thread.
    if (error == EAGAIN || error == EWOULDBLOCK) {
        return IOS_UNAVAILABLE;
    }
    if (error == EINTR) {
        return IOS_INTERRUPTED;
    }
    if (error) {
        errno = error;
        sb_throw_errno();
        return IOS_THROWN;
    }
    return result;
}

// IOStatus.EOF
static int channel_read(long long count) {
    return (int)channel_result(count == 0 ? -1 : count);
}

int spacebound_channel_read(int32_t *fd, long long address, int length) {
    ssize_t count;
    NIO_TRANSFER(count, read(*fd, (void *)(intptr_t)address, (size_t)length));
    return channel_read(count);
}

int spacebound_channel_pread(int32_t *fd, long long address, int length, long long position) {
    ssize_t count;
    NIO_CALL(count, pread(*fd, (void *)(intptr_t)address, (size_t)length, (off_t)position));
    return channel_read(count);
}

int spacebound_channel_write(int32_t *fd, long long address, int length) {
    ssize_t count;
    NIO_TRANSFER(count, write(*fd, (void *)(intptr_t)address, (size_t)length));
    return (int)channel_result(count);
}

int spacebound_channel_pwrite(int32_t *fd, long long address, int length, long long position) {
    ssize_t count;
    NIO_CALL(count, pwrite(*fd, (void *)(intptr_t)address, (size_t)length, (off_t)position));
    return (int)channel_result(count);
}

int spacebound_channel_force(int32_t *fd, int metadata) {
    (void)metadata;
    int result;
#ifdef __APPLE__
    NIO_CALL(result, fcntl(*fd, F_FULLFSYNC));
    if (result == -1 && sb_nio_errno == ENOTSUP) {
        NIO_CALL(result, fsync(*fd));
    }
#else
    NIO_CALL(result, fsync(*fd));
#endif
    return (int)channel_result(result);
}

// A negative position asks for the current one.
long long spacebound_channel_seek(int32_t *fd, long long position) {
    long long result;
    NIO_CALL(result, (long long)(position < 0 ? lseek(*fd, 0, SEEK_CUR) : lseek(*fd, (off_t)position, SEEK_SET)));
    return channel_result(result);
}

int spacebound_channel_truncate(int32_t *fd, long long size) {
    int result;
    NIO_CALL(result, ftruncate(*fd, (off_t)size));
    return (int)channel_result(result);
}

long long spacebound_channel_size(int32_t *fd) {
    struct stat st;
    int result;
    NIO_CALL(result, fstat(*fd, &st));
    return channel_result(result == 0 ? (long long)st.st_size : result);
}

int spacebound_channel_available(int32_t *fd) { return spacebound_fd_available(fd); }

// Neither a file, a directory nor a link: a pipe, a socket or a device.
int spacebound_channel_is_other(int32_t *fd) {
    struct stat st;
    int result;
    NIO_CALL(result, fstat(*fd, &st));
    if (channel_result(result) != 0) {
        return 0;
    }
    return !S_ISREG(st.st_mode) && !S_ISDIR(st.st_mode) && !S_ISLNK(st.st_mode);
}

// sun.nio.ch.FileKey: which file a descriptor names. `key` is the address of
// its two fields, the device and the inode.
void spacebound_channel_file_key(long long *key, int32_t *fd) {
    struct stat st;
    int result;
    NIO_CALL(result, fstat(*fd, &st));
    if (channel_result(result) == 0) {
        key[0] = (long long)st.st_dev;
        key[1] = (long long)st.st_ino;
    }
}

void spacebound_channel_file_key_array(int32_t *fd, void *key) {
    spacebound_channel_file_key((long long *)ARRAY_DATA(key), fd);
}

// jdk.internal.access.JavaNioAccess. No buffer belongs to an arena.
int spacebound_buffer_has_session(void *access, void *buffer) {
    (void)access;
    (void)buffer;
    return 0;
}

void spacebound_buffer_session(void *access, void *buffer) {
    (void)access;
    (void)buffer;
}

long long spacebound_buffer_address(void *access, long long *address) {
    (void)access;
    return *address;
}

static struct flock channel_lock(short type, long long position, long long size) {
    struct flock lock;
    memset(&lock, 0, sizeof(lock));
    lock.l_whence = SEEK_SET;
    lock.l_start = (off_t)position;
    lock.l_len = size == INT64_MAX ? 0 : (off_t)size;
    lock.l_type = type;
    return lock;
}

// 0 locked, -1 held by another process, 2 interrupted.
int spacebound_channel_lock(int32_t *fd, int blocking, long long position, long long size, int shared) {
    struct flock lock = channel_lock(shared ? F_RDLCK : F_WRLCK, position, size);
    sb_gc_enter_safe();
    int failed = fcntl(*fd, blocking ? F_SETLKW : F_SETLK, &lock) < 0;
    int error = errno;
    sb_gc_leave_safe();
    if (!failed) {
        return 0;
    }
    if (!blocking && (error == EAGAIN || error == EACCES)) {
        return -1;
    }
    if (error == EINTR) {
        return 2;
    }
    errno = error;
    sb_throw_errno();
    return 0;
}

void spacebound_channel_release(int32_t *fd, long long position, long long size) {
    struct flock lock = channel_lock(F_UNLCK, position, size);
    int result;
    NIO_CALL(result, fcntl(*fd, F_SETLK, &lock));
    channel_result(result);
}

void spacebound_channel_close(int fd) {
    int result;
    NIO_CALL(result, close(fd));
    channel_result(result);
}

int spacebound_channel_number(int32_t *fd) {
    return *fd;
}

void spacebound_channel_set_number(int32_t *fd, int number) {
    *fd = number;
}

int spacebound_page_size(void) {
    return (int)sysconf(_SC_PAGESIZE);
}

#ifdef __APPLE__
typedef struct {
    int count;
    int next;
    struct statfs *entries;
} bsd_mount_list_t;

long long spacebound_nio_getfsstat(void) {
    int count = getfsstat(NULL, 0, MNT_NOWAIT);
    if (count < 0) {
        sb_nio_errno = errno;
        return 0;
    }
    bsd_mount_list_t *list = calloc(1, sizeof(bsd_mount_list_t));
    if (!list) {
        sb_nio_errno = ENOMEM;
        return 0;
    }
    list->count = count;
    if (count > 0) {
        size_t size = (size_t)count * sizeof(struct statfs);
        list->entries = calloc(1, size);
        if (!list->entries || getfsstat(list->entries, (int)size, MNT_NOWAIT) < 0) {
            sb_nio_errno = list->entries ? errno : ENOMEM;
            free(list->entries);
            free(list);
            return 0;
        }
    }
    return (long long)(intptr_t)list;
}

int spacebound_nio_fsstat_entry(long long address, void *entry) {
    bsd_mount_list_t *list = (bsd_mount_list_t *)(intptr_t)address;
    if (!list || list->next >= list->count) {
        return -1;
    }
    struct statfs *st = &list->entries[list->next++];
    spacebound_class_t *cls = sb_lookup_class("sun/nio/fs/UnixMountEntry");
    if (!cls || !entry) {
        sb_nio_errno = ENOENT;
        return -1;
    }
    sb_set_private_ref(cls, entry, "name", sb_bytes_of(st->f_mntfromname, strnlen(st->f_mntfromname, sizeof(st->f_mntfromname))));
    sb_set_private_ref(cls, entry, "dir", sb_bytes_of(st->f_mntonname, strnlen(st->f_mntonname, sizeof(st->f_mntonname))));
    sb_set_private_ref(cls, entry, "fstype", sb_bytes_of(st->f_fstypename, strnlen(st->f_fstypename, sizeof(st->f_fstypename))));
    char options[96];
    int used = snprintf(options, sizeof(options), "%s", (st->f_flags & MNT_RDONLY) ? "ro" : "rw");
    if (st->f_flags & MNT_NOEXEC) used += snprintf(options + used, sizeof(options) - (size_t)used, ",noexec");
    if (st->f_flags & MNT_NOSUID) used += snprintf(options + used, sizeof(options) - (size_t)used, ",nosuid");
    if (st->f_flags & MNT_NODEV) used += snprintf(options + used, sizeof(options) - (size_t)used, ",nodev");
    sb_set_private_ref(cls, entry, "opts", sb_bytes_of(options, (size_t)used));
    long long dev = (long long)((unsigned long long)(unsigned)st->f_fsid.val[0] << 32
        | (unsigned long long)(unsigned)st->f_fsid.val[1]);
    sb_set_private_long(cls, entry, "dev", dev);
    sb_set_private_ref(cls, entry, "fstypeAsString", NULL);
    sb_set_private_ref(cls, entry, "optionsAsString", NULL);
    return 0;
}

void spacebound_nio_endfsstat(long long address) {
    bsd_mount_list_t *list = (bsd_mount_list_t *)(intptr_t)address;
    if (list) {
        free(list->entries);
        free(list);
    }
}

void *spacebound_nio_getmntonname(long long path) {
    struct statfs st;
    int result;
    NIO_CALL(result, statfs(PATH(path), &st));
    if (result != 0) {
        return NULL;
    }
    return sb_bytes_of(st.f_mntonname, strnlen(st.f_mntonname, sizeof(st.f_mntonname)));
}
#else
long long spacebound_nio_getfsstat(void) { sb_nio_errno = ENOTSUP; return 0; }
int spacebound_nio_fsstat_entry(long long address, void *entry) { (void)address; (void)entry; return -1; }
void spacebound_nio_endfsstat(long long address) { (void)address; }
void *spacebound_nio_getmntonname(long long path) { (void)path; sb_nio_errno = ENOTSUP; return NULL; }
#endif
