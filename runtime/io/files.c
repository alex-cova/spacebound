// The native methods of java.io: streams, RandomAccessFile and File.

#include "internal/posix.h"
#include "internal/object.h"
#include "internal/strings.h"
#include "internal/core.h"
#include "internal/image.h"
#include "internal/io.h"

const char *sb_path_text(void *path) {
    return sb_string_utf8((string_t *)path);
}

void sb_throw_errno(void) {
    spacebound_throw_builtin("java/io/IOException", strerror(errno));
}

static int fd_is_open(const int32_t *fd) {
    if (*fd >= 0) {
        return 1;
    }
    spacebound_throw_builtin("java/io/IOException", "Stream Closed");
    return 0;
}

static void fd_open(int32_t *fd, void *path, int flags) {
    string_t *p = path;
    // Made here: a thread in the safe region must not allocate.
    const char *name = sb_string_utf8(p);
    int in_image = flags == O_RDONLY ? sb_jdk_file_open(name) : -1;
    if (in_image >= 0) {
        *fd = in_image;
        return;
    }
    sb_gc_enter_safe();
    int got;
    do {
        got = open(name, flags | O_CLOEXEC, 0666);
    } while (got < 0 && errno == EINTR);
    int failure = got < 0 ? errno : 0;
    struct stat st;
    if (!failure && fstat(got, &st) == 0 && S_ISDIR(st.st_mode)) {
        close(got);
        failure = EISDIR;
    }
    sb_gc_leave_safe();
    if (!failure) {
        *fd = got;
        return;
    }
    const char *reason = strerror(failure);
    size_t size = strlen(name) + strlen(reason) + 4;
    char *text = malloc(size);
    if (!text) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    snprintf(text, size, "%s (%s)", name, reason);
    spacebound_throw_builtin("java/io/FileNotFoundException", text);
    free(text);
}

void spacebound_fd_open_read(int32_t *fd, void *path) {
    fd_open(fd, path, O_RDONLY);
}

void spacebound_fd_open_write(int32_t *fd, void *path, int append) {
    fd_open(fd, path, O_WRONLY | O_CREAT | (append ? O_APPEND : O_TRUNC));
}

void spacebound_fd_close(int32_t *fd) {
    int open_fd = *fd;
    if (open_fd < 0) {
        return;
    }
    *fd = -1;
    if (open_fd >= JDK_FD) {
        sb_jdk_file_close(open_fd);
        return;
    }
    if (open_fd <= 2) {
        // The JDK points the standard streams at /dev/null, so that no later
        // file gets their number.
        int null_fd = open("/dev/null", O_WRONLY);
        if (null_fd >= 0) {
            dup2(null_fd, open_fd);
            close(null_fd);
        }
        return;
    }
    sb_gc_enter_safe();
    int failed = close(open_fd) < 0 && errno != EINTR;
    sb_gc_leave_safe();
    if (failed) {
        sb_throw_errno();
    }
}

// Which of the standard streams are a terminal, for java.io.Console.
int spacebound_console_status(void) { return isatty(0) | isatty(1) << 1 | isatty(2) << 2; }

// Shows what someone types, or hides it for a password. Tells what it did before.
int spacebound_console_istty(void) { return isatty(0) && isatty(1); }

int spacebound_console_echo(int on) {
    struct termios terminal;
    if (tcgetattr(0, &terminal) != 0) {
        spacebound_throw_builtin("java/io/IOException", "tcgetattr failed");
        return 0;
    }
    int before = (terminal.c_lflag & ECHO) != 0;
    terminal.c_lflag = on ? terminal.c_lflag | ECHO : terminal.c_lflag & ~(tcflag_t)ECHO;
    if (tcsetattr(0, TCSANOW, &terminal) != 0) {
        spacebound_throw_builtin("java/io/IOException", "tcsetattr failed");
    }
    return before;
}

// Only Windows has an encoding of its own there.
void *spacebound_console_encoding(void) { return NULL; }

// The modes of a RandomAccessFile.
enum { RAF_READ = 1, RAF_WRITE = 2, RAF_SYNC = 4, RAF_DATA_SYNC = 8 };

void spacebound_fd_open_random(int32_t *fd, void *path, int mode) {
    int flags = O_RDONLY;
    if (mode & RAF_WRITE) {
        flags = O_RDWR | O_CREAT | (mode & RAF_SYNC ? O_SYNC : mode & RAF_DATA_SYNC ? O_DSYNC : 0);
    }
    fd_open(fd, path, flags);
}

static int fd_check_range(void *bytes, int from, int count) {
    if (!bytes) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return 0;
    }
    if (from < 0 || count < 0 || from > ((array_header_t *)bytes)->length - count) {
        spacebound_throw_builtin("java/lang/IndexOutOfBoundsException", NULL);
        return 0;
    }
    return 1;
}

int spacebound_fd_read(int32_t *fd, void *bytes, int from, int count) {
    if (!fd_check_range(bytes, from, count) || count == 0) {
        return 0;
    }
    if (!fd_is_open(fd)) {
        return 0;
    }
    // Objects do not move, so the system can write into the array.
    unsigned char *buffer = (unsigned char *)ARRAY_DATA(bytes) + from;
    int open_fd = *fd;
    ssize_t got;
    int failure = 0;
    if (open_fd >= JDK_FD) {
        got = (ssize_t)sb_jdk_file_take(open_fd, buffer, count);
    } else {
        sb_gc_enter_safe();
        do {
            got = read(open_fd, buffer, (size_t)count);
        } while (got < 0 && errno == EINTR);
        failure = errno;
        sb_gc_leave_safe();
    }
    if (got < 0) {
        errno = failure;
        sb_throw_errno();
        return 0;
    }
    return got == 0 ? -1 : (int)got;
}

int spacebound_fd_read_byte(int32_t *fd) {
    if (!fd_is_open(fd)) {
        return 0;
    }
    int open_fd = *fd;
    unsigned char byte = 0;
    if (open_fd >= JDK_FD) {
        return sb_jdk_file_take(open_fd, &byte, 1) ? byte : -1;
    }
    ssize_t got;
    sb_gc_enter_safe();
    do {
        got = read(open_fd, &byte, 1);
    } while (got < 0 && errno == EINTR);
    int failure = errno;
    sb_gc_leave_safe();
    if (got < 0) {
        errno = failure;
        sb_throw_errno();
        return 0;
    }
    return got == 0 ? -1 : byte;
}

static void fd_write_all(int32_t *fd, const unsigned char *buffer, int count) {
    int open_fd = *fd;
    int failure = 0;
    sb_gc_enter_safe();
    for (int done = 0; done < count && !failure;) {
        ssize_t put = write(open_fd, buffer + done, (size_t)(count - done));
        if (put >= 0) {
            done += (int)put;
        } else if (errno != EINTR) {
            failure = errno;
        }
    }
    sb_gc_leave_safe();
    if (failure) {
        errno = failure;
        sb_throw_errno();
    }
}

// `append` needs nothing here: the file is open with O_APPEND.
void spacebound_fd_write(int32_t *fd, void *bytes, int from, int count, int append) {
    (void)append;
    if (!fd_check_range(bytes, from, count) || count == 0 || !fd_is_open(fd)) {
        return;
    }
    fd_write_all(fd, (const unsigned char *)ARRAY_DATA(bytes) + from, count);
}

void spacebound_fd_write_byte(int32_t *fd, int value, int append) {
    (void)append;
    unsigned char byte = (unsigned char)value;
    if (fd_is_open(fd)) {
        fd_write_all(fd, &byte, 1);
    }
}

long long spacebound_fd_length(int32_t *fd) {
    struct stat st;
    if (!fd_is_open(fd)) {
        return 0;
    }
    if (*fd >= JDK_FD) {
        return sb_jdk_file_state(*fd).file->size;
    }
    if (fstat(*fd, &st) < 0) {
        sb_throw_errno();
        return 0;
    }
    return st.st_size;
}

static long long fd_seek(int32_t *fd, long long by, int whence) {
    if (!fd_is_open(fd)) {
        return 0;
    }
    off_t at = lseek(*fd, (off_t)by, whence);
    if (at < 0) {
        sb_throw_errno();
        return 0;
    }
    return at;
}

long long spacebound_fd_position(int32_t *fd) {
    if (*fd >= JDK_FD) {
        return sb_jdk_file_state(*fd).at;
    }
    return fd_seek(fd, 0, SEEK_CUR);
}

long long spacebound_fd_skip(int32_t *fd, long long count) {
    if (*fd >= JDK_FD) {
        return count > 0 ? sb_jdk_file_take(*fd, NULL, count) : 0;
    }
    long long before = fd_seek(fd, 0, SEEK_CUR);
    if (spacebound_pending) {
        return 0;
    }
    long long after = fd_seek(fd, count, SEEK_CUR);
    return spacebound_pending ? 0 : after - before;
}

void spacebound_fd_seek(int32_t *fd, long long to) {
    if (*fd >= JDK_FD) {
        pthread_mutex_lock(&sb_jdk_files_lock);
        sb_jdk_open_files[*fd - JDK_FD].at = to;
        pthread_mutex_unlock(&sb_jdk_files_lock);
        return;
    }
    fd_seek(fd, to, SEEK_SET);
}

void spacebound_fd_set_length(int32_t *fd, long long length) {
    long long at = fd_seek(fd, 0, SEEK_CUR);
    if (spacebound_pending) {
        return;
    }
    int result;
    sb_gc_enter_safe();
    do {
        result = ftruncate(*fd, (off_t)length);
    } while (result < 0 && errno == EINTR);
    int failure = errno;
    sb_gc_leave_safe();
    if (result < 0) {
        errno = failure;
        sb_throw_errno();
        return;
    }
    if (at > length) {
        fd_seek(fd, 0, SEEK_END);
    }
}

void spacebound_fd_write_random(int32_t *fd, void *bytes, int from, int count) {
    spacebound_fd_write(fd, bytes, from, count, 0);
}

void spacebound_fd_write_random_byte(int32_t *fd, int value) { spacebound_fd_write_byte(fd, value, 0); }

int spacebound_fd_available(int32_t *fd) {
    if (!fd_is_open(fd)) {
        return 0;
    }
    if (*fd >= JDK_FD) {
        jdk_open_t state = sb_jdk_file_state(*fd);
        return (int)(state.file->size - state.at);
    }
    struct stat st;
    long long left = 0;
    if (fstat(*fd, &st) == 0 && S_ISREG(st.st_mode)) {
        off_t at = lseek(*fd, 0, SEEK_CUR);
        left = at < 0 ? 0 : (long long)st.st_size - at;
    } else {
        int waiting = 0;
        if (ioctl(*fd, FIONREAD, &waiting) == 0) {
            left = waiting;
        }
    }
    return left < 0 ? 0 : left > INT32_MAX ? INT32_MAX : (int)left;
}

// `descriptor` is the object whose number is at `fd`.
int spacebound_fd_is_regular(int32_t *fd, void *descriptor) {
    (void)descriptor;
    struct stat st;
    return fstat(*fd, &st) == 0 && S_ISREG(st.st_mode);
}

void spacebound_fd_sync(int32_t *fd) {
    sb_gc_enter_safe();
    int failed = fsync(*fd) < 0;
    sb_gc_leave_safe();
    if (failed) {
        spacebound_throw_builtin("java/io/IOException", "sync failed");
    }
}

// JavaLangAccess, whose object is null.

// java.io.UnixFileSystem. A File arrives as its path.

int spacebound_ufs_attributes(void *system, void *path) {
    (void)system;
    struct stat st;
    if (sb_file_stat(sb_path_text(path), &st) != 0) {
        return 0;
    }
    return 1 | (S_ISREG(st.st_mode) ? 2 : 0) | (S_ISDIR(st.st_mode) ? 4 : 0);
}

int spacebound_ufs_check_access(void *system, void *path, int access_mode) {
    (void)system;
    int mode = (access_mode & 4 ? R_OK : 0) | (access_mode & 2 ? W_OK : 0) | (access_mode & 1 ? X_OK : 0);
    return sb_file_access(sb_path_text(path), mode) == 0;
}

long long spacebound_ufs_last_modified(void *system, void *path) {
    (void)system;
    struct stat st;
    if (sb_file_stat(sb_path_text(path), &st) != 0) {
        return 0;
    }
#ifdef __APPLE__
    struct timespec at = st.st_mtimespec;
#else
    struct timespec at = st.st_mtim;
#endif
    return (long long)at.tv_sec * 1000 + at.tv_nsec / 1000000;
}

long long spacebound_ufs_length(void *system, void *path) {
    (void)system;
    struct stat st;
    return sb_file_stat(sb_path_text(path), &st) == 0 ? (long long)st.st_size : 0;
}

int spacebound_ufs_set_permission(void *system, void *path, int access_mode, int enable, int owner_only) {
    (void)system;
    int bits = access_mode & 7;
    mode_t change = (mode_t)(owner_only ? bits << 6 : bits << 6 | bits << 3 | bits);
    struct stat st;
    if (sb_file_stat(sb_path_text(path), &st) != 0) {
        return 0;
    }
    mode_t mode = (mode_t)(st.st_mode & 07777);
    return chmod(sb_path_text(path), enable ? mode | change : mode & (mode_t)~change) == 0;
}

int spacebound_ufs_create_exclusively(void *system, void *path) {
    (void)system;
    if (strcmp(sb_path_text(path), "/") == 0) {
        return 0;
    }
    int fd = open(sb_path_text(path), O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
    if (fd < 0) {
        if (errno != EEXIST) {
            sb_throw_errno();
        }
        return 0;
    }
    close(fd);
    return 1;
}

int spacebound_ufs_delete(void *system, void *path) {
    (void)system;
    return remove(sb_path_text(path)) == 0;
}

void *spacebound_ufs_list(void *system, void *path) {
    (void)system;
    listing_t *list = sb_list_directory(sb_path_text(path));
    if (!list) {
        return NULL;
    }
    void *array = spacebound_new_objarray(&spacebound_String_class, list->count);
    for (int i = 0; i < list->count; i++) {
        ((void **)ARRAY_DATA(array))[i] = sb_string_of(list->names[i]);
    }
    sb_listing_free(list);
    return array;
}

int spacebound_ufs_create_directory(void *system, void *path) {
    (void)system;
    return mkdir(sb_path_text(path), 0777) == 0;
}

int spacebound_ufs_rename(void *system, void *from, void *to) {
    (void)system;
    return rename(sb_path_text(from), sb_path_text(to)) == 0;
}

int spacebound_ufs_set_last_modified(void *system, void *path, long long millis) {
    (void)system;
    struct stat st;
    if (sb_file_stat(sb_path_text(path), &st) != 0) {
        return 0;
    }
    struct timeval times[2] = {{.tv_sec = st.st_atime, .tv_usec = 0}, sb_micros_to_timeval(millis * 1000)};
#ifdef __APPLE__
    times[0].tv_usec = (int)(st.st_atimespec.tv_nsec / 1000);
#else
    times[0].tv_usec = st.st_atim.tv_nsec / 1000;
#endif
    return utimes(sb_path_text(path), times) == 0;
}

int spacebound_ufs_set_read_only(void *system, void *path) {
    return spacebound_ufs_set_permission(system, path, 2, 0, 0);
}

// 0 the whole file system, 1 free, 2 free for this user.
long long spacebound_ufs_space(void *system, void *path, int which) {
    (void)system;
    struct statvfs st;
    if (statvfs(sb_path_text(path), &st) != 0) {
        return 0;
    }
    unsigned long long blocks = which == 0 ? st.f_blocks : which == 1 ? st.f_bfree : st.f_bavail;
    return (long long)(blocks * st.f_frsize);
}

long long spacebound_ufs_name_max(void *system, void *path) {
    (void)system;
    long length = pathconf(sb_path_text(path), _PC_NAME_MAX);
    return length == -1 ? 255 : length;
}

// Removes "." and "name/.." from an absolute path.
static void collapse_path(char *path) {
    char *out = path;
    for (char *in = path; *in;) {
        char *end = strchr(in + 1, '/');
        size_t length = end ? (size_t)(end - in) : strlen(in);
        if (length == 3 && memcmp(in, "/..", 3) == 0) {
            while (out > path && *--out != '/') {
            }
        } else if (!(length == 2 && memcmp(in, "/.", 2) == 0) && length > 1) {
            memmove(out, in, length);
            out += length;
        }
        in += length;
    }
    if (out == path) {
        *out++ = '/';
    }
    *out = '\0';
}

// The real path of as much of the path as exists, then the rest.
void *spacebound_ufs_canonicalize(void *system, void *path) {
    (void)system;
    const char *text = sb_path_text(path);
    char resolved[PATH_MAX + 1];
    if (realpath(text, resolved)) {
        return sb_string_of(resolved);
    }
    size_t length = strlen(text);
    if (length >= PATH_MAX) {
        errno = ENAMETOOLONG;
        sb_throw_errno();
        return NULL;
    }
    char prefix[PATH_MAX + 1];
    char whole[2 * PATH_MAX + 2];
    memcpy(prefix, text, length + 1);
    snprintf(whole, sizeof(whole), "%s", text);
    for (size_t cut = length; cut > 0; cut--) {
        if (prefix[cut] != '/') {
            continue;
        }
        prefix[cut] = '\0';
        if (realpath(prefix, resolved)) {
            size_t end = strlen(resolved);
            snprintf(whole, sizeof(whole), "%s%s", end > 0 && resolved[end - 1] == '/' ? "" : resolved, text + cut);
            break;
        }
        if (errno != ENOENT && errno != ENOTDIR && errno != EACCES) {
            sb_throw_errno();
            return NULL;
        }
    }
    collapse_path(whole);
    return sb_string_of(whole);
}

// jdk.internal.access.JavaIOFileDescriptorAccess, on the address of a field
// of the descriptor: its number or whether it appends.
int spacebound_fd_access_get(void *access, int32_t *field) {
    (void)access;
    return *field;
}

void spacebound_fd_access_set(void *access, int32_t *field, int value) {
    (void)access;
    *field = value;
}

int spacebound_fd_access_get_append(void *access, int8_t *field) {
    (void)access;
    return *field;
}

void spacebound_fd_access_set_append(void *access, int8_t *field, int value) {
    (void)access;
    *field = (int8_t)value;
}

void spacebound_fd_access_close(void *access, int32_t *fd) {
    (void)access;
    spacebound_fd_close(fd);
}
