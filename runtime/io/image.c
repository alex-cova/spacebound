// Files that a program sees but the system does not have: those of its inputs,
// read-only below IMAGE_HOME, and those of the JDK that the image holds.

#include "internal/common.h"
#include <dirent.h>
#include <sys/stat.h>
#include <ctype.h>
#ifdef __APPLE__
#include <compression.h>
#include <mach-o/dyld.h>
#endif
#include "internal/core.h"
#include "internal/image.h"
#include "internal/inflate.h"
#include "internal/strings.h"

// Files of the inputs. A program sees them as read-only files below
// IMAGE_HOME, in a directory for each input.

static const spacebound_resource_t *resources;
static const unsigned char *resource_data;
static char **resource_paths;
static int resource_count;

void spacebound_register_resources(const spacebound_resource_t *entries, int count, const unsigned char *data) {
    resource_paths = malloc(sizeof(char *) * (size_t)count);
    for (int i = 0; i < count; i++) {
        size_t size = sizeof(IMAGE_HOME) + strlen(entries[i].root) + strlen(entries[i].name) + 2;
        char *path = resource_paths ? malloc(size) : NULL;
        if (!path) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        const char *separator = *entries[i].name ? "/" : "";
        snprintf(path, size, IMAGE_HOME "/%s%s%s", entries[i].root, separator, entries[i].name);
        resource_paths[i] = path;
    }
    resources = entries;
    resource_data = data;
    resource_count = count;
}

// Whether a path is a file or directory, or something in that directory.
int sb_is_below(const char *path, const char *name, size_t length) {
    return strncmp(path, name, length) == 0 && (path[length] == '\0' || path[length] == '/');
}

size_t sb_without_slashes(const char *path) {
    size_t length = strlen(path);
    while (length > 0 && path[length - 1] == '/') {
        length--;
    }
    return length;
}

static void check_resource_data(int index) {
    if (resources[index].size == -2) {
        char what[600];
        snprintf(what, sizeof(what), "java/lang/ClassLoader.getResource(\"%s\") for a class that is not in the program",
            resources[index].name);
        spacebound_trap_unimplemented_jdk(what);
    }
}

// The JVM would find the files and classes of the JDK, so they end the
// program instead.
static void check_no_jdk_resource(const char *name, size_t length) {
    int is_class = length > 6 && strncmp(name + length - 6, ".class", 6) == 0;
    int exists = 0;
    for (int i = 0; i < sb_jdk_pkg_count && !exists; i++) {
        size_t package = strlen(sb_jdk_pkgs[i].pkg);
        exists = sb_is_below(sb_jdk_pkgs[i].pkg, name, length)
            || (is_class && strncmp(name, sb_jdk_pkgs[i].pkg, package) == 0 && name[package] == '/'
                && !memchr(name + package + 1, '/', length - package - 1));
    }
    if (exists) {
        char what[600];
        snprintf(what, sizeof(what), "java/lang/ClassLoader.getResource(\"%s\")", name);
        spacebound_trap_unimplemented_jdk(what);
    }
}

// The path of the file or directory with this name in the input that comes
// at `position` among those that have one. NULL if there are not as many.
static const char *find_resource(const char *name, int position) {
    size_t length = sb_without_slashes(name);
    for (int i = 0; i < resource_count; i++) {
        const char *other = resources[i].name;
        if (strncmp(other, name, length) != 0 || other[length] || (name[length] && resources[i].size != -1)) {
            continue;
        }
        if (position-- == 0) {
            check_resource_data(i);
            return resource_paths[i];
        }
    }
    if (length > 0) {
        check_no_jdk_resource(name, length);
    }
    return NULL;
}

// The name of a resource as a class gives it. Without a leading slash it is
// relative to the package of the class. The caller frees it.
static char *resource_name(spacebound_class_t *cls, const char *name) {
    if (name[0] == '/') {
        return strdup(name + 1);
    }
    const char *binary = cls->name;
    while (*binary == '[') {
        binary++;
    }
    if (*binary == 'L' && binary != cls->name) {
        binary++;
    }
    const char *slash = strrchr(binary, '/');
    int package = slash ? (int)(slash - binary) + 1 : 0;
    size_t size = (size_t)package + strlen(name) + 1;
    char *path = malloc(size);
    if (path) {
        snprintf(path, size, "%.*s%s", package, binary, name);
    }
    return path;
}

// As sun.net.www.ParseUtil.encodePath. A name that ends with a slash keeps it.
static void *resource_url(const char *path, const char *name) {
    static const char digits[] = "0123456789ABCDEF";
    static const char scheme[] = "file:";
    char *text = malloc(sizeof(scheme) + strlen(path) * 3 + 1);
    if (!text) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    strcpy(text, scheme);
    char *out = text + sizeof(scheme) - 1;
    for (const unsigned char *c = (const unsigned char *)path; *c; c++) {
        if ((*c < 0x80 && isalnum(*c)) || strchr("/-_.!~*'():@&=+$,", *c)) {
            *out++ = (char)*c;
        } else {
            *out++ = '%';
            *out++ = digits[*c >> 4];
            *out++ = digits[*c & 15];
        }
    }
    size_t length = strlen(name);
    if (length == 0 || name[length - 1] == '/') {
        *out++ = '/';
    }
    void *url = sb_new_text(text, (int)(out - text));
    free(text);
    return url;
}

void *spacebound_loader_resource_url(void *name, int position) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    const char *text = sb_string_utf8((string_t *)name);
    const char *path = find_resource(text, position);
    return path ? resource_url(path, text) : NULL;
}

long long sb_jdk_file_size(const char *path);

// The path of a file that is next to the classes of the JDK, or NULL. Only its
// own classes find one. The caller frees it.
static char *jdk_class_file(spacebound_class_t *cls, const char *name) {
    static const char *const packages[] = {"java/", "jdk/", "sun/", "javax/", "com/sun/"};
    static const char home[] = JDK_HOME "/classes/";
    int asks = 0;
    for (size_t i = 0; i < sizeof packages / sizeof *packages; i++) {
        asks |= strncmp(cls->name, packages[i], strlen(packages[i])) == 0;
    }
    if (!asks) {
        return NULL;
    }
    size_t size = sizeof(home) + strlen(name);
    char *path = malloc(size);
    if (!path) {
        return NULL;
    }
    snprintf(path, size, "%s%s", home, name);
    if (sb_jdk_file_size(path + sizeof(JDK_HOME)) < 0) {
        free(path);
        return NULL;
    }
    return path;
}

static void *class_resource(void *cls, void *name, int as_url) {
    if (!name) {
        spacebound_throw_builtin("java/lang/NullPointerException", NULL);
        return NULL;
    }
    char *text = resource_name(cls, sb_string_utf8((string_t *)name));
    if (!text) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    char *own = jdk_class_file(cls, text);
    const char *path = own ? own : find_resource(text, 0);
    void *result = !path ? NULL : as_url ? resource_url(path, text) : spacebound_new_string(path, (int)strlen(path));
    free(own);
    free(text);
    return result;
}

void *spacebound_class_resource_url(void *cls, void *name) {
    return class_resource(cls, name, 1);
}

void *spacebound_class_resource_path(void *cls, void *name) {
    return class_resource(cls, name, 0);
}

int sb_is_image_path(const char *path) {
    return sb_is_below(path, IMAGE_HOME, sizeof(IMAGE_HOME) - 1);
}

// The index of a file or directory below IMAGE_HOME, -1 for a directory that
// only its contents name, and -2 if there is nothing.
int sb_image_entry(const char *path) {
    size_t length = sb_without_slashes(path);
    int found = -2;
    for (int i = 0; i < resource_count; i++) {
        if (sb_is_below(resource_paths[i], path, length)) {
            if (!resource_paths[i][length]) {
                return i;
            }
            found = -1;
        }
    }
    return found;
}

// When the file of the program was made. Its files in the image count as
// changed then, as those of a jar do with the jar.
static struct timespec program_time;

static void find_program_time(void) {
    struct stat st;
#ifdef __APPLE__
    char path[4096];
    uint32_t size = sizeof(path);
    if (_NSGetExecutablePath(path, &size) == 0 && stat(path, &st) == 0) {
        program_time = st.st_mtimespec;
    }
#else
    if (stat("/proc/self/exe", &st) == 0) {
        program_time = st.st_mtim;
    }
#endif
}

static void set_program_time(struct stat *st) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, find_program_time);
#ifdef __APPLE__
    st->st_atimespec = st->st_mtimespec = st->st_ctimespec = st->st_birthtimespec = program_time;
#else
    st->st_atim = st->st_mtim = st->st_ctim = program_time;
#endif
}

// stat and access, for the files of the image too.
int sb_file_stat(const char *path, struct stat *st) {
    if (sb_is_below(path, JDK_HOME, sizeof(JDK_HOME) - 1) && path[sizeof(JDK_HOME) - 1] == '/') {
        long long size = sb_jdk_file_size(path + sizeof(JDK_HOME));
        if (size < 0) {
            errno = ENOENT;
            return -1;
        }
        memset(st, 0, sizeof(*st));
        st->st_mode = S_IFREG | 0444;
        st->st_nlink = 1;
        st->st_size = (off_t)size;
        set_program_time(st);
        return 0;
    }
    if (!sb_is_image_path(path)) {
        return stat(path, st);
    }
    int entry = sb_image_entry(path);
    if (entry == -2) {
        errno = ENOENT;
        return -1;
    }
    int is_directory = entry == -1 || resources[entry].size == -1;
    memset(st, 0, sizeof(*st));
    st->st_mode = is_directory ? S_IFDIR | 0555 : S_IFREG | 0444;
    st->st_nlink = 1;
    st->st_ino = (ino_t)(entry + 2);
    st->st_size = is_directory || resources[entry].size < 0 ? 0 : (off_t)resources[entry].size;
    set_program_time(st);
    return 0;
}

int sb_file_access(const char *path, int mode) {
    if (!sb_is_image_path(path) && !sb_is_below(path, JDK_HOME, sizeof(JDK_HOME) - 1)) {
        return access(path, mode);
    }
    struct stat st;
    if (sb_file_stat(path, &st) != 0) {
        return -1;
    }
    if ((mode & W_OK) || ((mode & X_OK) && !S_ISDIR(st.st_mode))) {
        errno = mode & W_OK ? EROFS : EACCES;
        return -1;
    }
    return 0;
}

static int compare_names(const void *a, const void *b) {
    return strcmp(*(char *const *)a, *(char *const *)b);
}


void sb_listing_add(listing_t *list, const char *name, size_t length) {
    if ((list->count & (list->count - 1)) == 0) {
        size_t capacity = list->count ? (size_t)list->count * 2 : 1;
        list->names = realloc(list->names, capacity * sizeof(char *));
    }
    char *copy = strndup(name, length);
    if (!list->names || !copy) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    list->names[list->count++] = copy;
}

void sb_listing_free(listing_t *list) {
    for (int i = 0; i < list->count; i++) {
        free(list->names[i]);
    }
    free(list->names);
    free(list);
}

// The names in a directory, without "." and "..". NULL and errno if there is
// no such directory.
listing_t *sb_list_directory(const char *path) {
    struct stat st;
    DIR *dir = NULL;
    if (sb_is_image_path(path)) {
        if (sb_file_stat(path, &st) != 0) {
            return NULL;
        }
        if (!S_ISDIR(st.st_mode)) {
            errno = ENOTDIR;
            return NULL;
        }
    } else if (!(dir = opendir(path))) {
        return NULL;
    }
    listing_t *list = calloc(1, sizeof(listing_t));
    if (!list) {
        fprintf(stderr, "spacebound: out of memory\n");
        exit(1);
    }
    if (dir) {
        for (struct dirent *entry; (entry = readdir(dir));) {
            if (strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0) {
                sb_listing_add(list, entry->d_name, strlen(entry->d_name));
            }
        }
        closedir(dir);
        return list;
    }
    size_t length = sb_without_slashes(path);
    for (int i = 0; i < resource_count; i++) {
        const char *entry = resource_paths[i];
        if (sb_is_below(entry, path, length) && entry[length] && entry[length + 1]) {
            sb_listing_add(list, entry + length + 1, strcspn(entry + length + 1, "/"));
        }
    }
    qsort(list->names, (size_t)list->count, sizeof(char *), compare_names);
    int kept = 0;
    for (int i = 0; i < list->count; i++) {
        if (kept > 0 && strcmp(list->names[kept - 1], list->names[i]) == 0) {
            free(list->names[i]);
        } else {
            list->names[kept++] = list->names[i];
        }
    }
    list->count = kept;
    return list;
}

// Files of the JDK that the image holds. Compiled code names them before the
// JDK's classes open them. An open one has a number that no real file gets.



pthread_mutex_t sb_jdk_files_lock = PTHREAD_MUTEX_INITIALIZER;
static jdk_file_t *jdk_files;
jdk_open_t *sb_jdk_open_files;
static int jdk_open_count;

void spacebound_jdk_file(const char *path, const void *data, long long size) {
    pthread_mutex_lock(&sb_jdk_files_lock);
    jdk_file_t *file = jdk_files;
    while (file && strcmp(file->path, path) != 0) {
        file = file->next;
    }
    if (!file) {
        file = malloc(sizeof(jdk_file_t));
        if (!file) {
            fprintf(stderr, "spacebound: out of memory\n");
            exit(1);
        }
        *file = (jdk_file_t){jdk_files, path, data, size};
        jdk_files = file;
    }
    pthread_mutex_unlock(&sb_jdk_files_lock);
}

// The bytes of a file of the JDK, or -1 if the image does not have it.
long long sb_jdk_file_size(const char *path) {
    pthread_mutex_lock(&sb_jdk_files_lock);
    jdk_file_t *file = jdk_files;
    while (file && strcmp(file->path, path) != 0) {
        file = file->next;
    }
    pthread_mutex_unlock(&sb_jdk_files_lock);
    return file ? file->size : -1;
}

// java.lang.Packages.text: a file that the build makes.
void *spacebound_package_versions(void) {
    pthread_mutex_lock(&sb_jdk_files_lock);
    jdk_file_t *file = jdk_files;
    while (file && strcmp(file->path, "packages") != 0) {
        file = file->next;
    }
    pthread_mutex_unlock(&sb_jdk_files_lock);
    return file ? spacebound_new_string(file->data, (int)file->size) : LITERAL("");
}

void *spacebound_jdk_home(void) {
    return spacebound_new_string(JDK_HOME, (int)strlen(JDK_HOME));
}

void *spacebound_jdk_currency_path(void) {
    static const char path[] = JDK_HOME "/classes/java/util/currency.data";
    return spacebound_new_string(path, (int)sizeof(path) - 1);
}

// Whether `in` expands to `size` bytes. `out` has room for one more.
static int expand_file(unsigned char *out, size_t size, const unsigned char *in, size_t in_size) {
#ifdef __APPLE__
    return compression_decode_buffer(out, size + 1, in, in_size, NULL, COMPRESSION_ZLIB) == size;
#else
    return sb_inflate_all(out, size, 0, in, in_size);
#endif
}

// Makes the bytes of a file of the inputs an open file. -1 and errno if there
// is no such file.
int sb_image_file(const char *path, jdk_file_t *file) {
    int entry = sb_image_entry(path);
    if (entry == -2) {
        errno = ENOENT;
        return -1;
    }
    if (entry == -1 || resources[entry].size == -1) {
        errno = EISDIR;
        return -1;
    }
    check_resource_data(entry);
    const spacebound_resource_t *resource = &resources[entry];
    const unsigned char *bytes = resource_data + resource->offset;
    // Open files retain their backing pointer for the life of the image.
    // Publish each expanded entry once, including for concurrent first opens.
    if (resource->compressed_size) {
        static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
        static unsigned char **expanded;
        pthread_mutex_lock(&lock);
        if (!expanded) expanded = calloc((size_t)resource_count, sizeof(*expanded));
        if (expanded && !expanded[entry]) {
            size_t size = (size_t)resource->size;
            unsigned char *buffer = malloc(size + 1);
            if (buffer && !expand_file(buffer, size, bytes, (size_t)resource->compressed_size)) {
                free(buffer);
                pthread_mutex_unlock(&lock);
                errno = EIO;
                return -1;
            }
            expanded[entry] = buffer;
        }
        bytes = expanded ? expanded[entry] : NULL;
        pthread_mutex_unlock(&lock);
        if (!bytes) {
            errno = ENOMEM;
            return -1;
        }
    }
    *file = (jdk_file_t){NULL, resource_paths[entry], bytes, resource->size};
    return 0;
}

// The number for an open file of the image, or -1 if there is no such file.
int sb_jdk_file_open(const char *path) {
    size_t home = strlen(JDK_HOME);
    if (sb_is_image_path(path)) {
        jdk_file_t file;
        if (sb_image_file(path, &file) != 0) {
            return -1;
        }
        spacebound_jdk_file(file.path, file.data, file.size);
        path = file.path;
        home = 0;
    } else if (strncmp(path, JDK_HOME "/", home + 1) != 0) {
        return -1;
    } else {
        home++;
    }
    int fd = -1;
    pthread_mutex_lock(&sb_jdk_files_lock);
    for (jdk_file_t *file = jdk_files; file && fd < 0; file = file->next) {
        if (strcmp(file->path, path + home) != 0) {
            continue;
        }
        int slot = 0;
        while (slot < jdk_open_count && sb_jdk_open_files[slot].file) {
            slot++;
        }
        if (slot == jdk_open_count) {
            jdk_open_t *grown = realloc(sb_jdk_open_files, sizeof(jdk_open_t) * (size_t)(slot + 1));
            if (!grown) {
                fprintf(stderr, "spacebound: out of memory\n");
                exit(1);
            }
            sb_jdk_open_files = grown;
            jdk_open_count++;
        }
        sb_jdk_open_files[slot] = (jdk_open_t){file, 0};
        fd = JDK_FD + slot;
    }
    pthread_mutex_unlock(&sb_jdk_files_lock);
    return fd;
}

// Moves the position of an open file of the image by up to `count` bytes,
// copies them if `out` is not NULL, and returns how many there were.
long long sb_jdk_file_take(int fd, unsigned char *out, long long count) {
    pthread_mutex_lock(&sb_jdk_files_lock);
    jdk_open_t *open_file = &sb_jdk_open_files[fd - JDK_FD];
    long long left = open_file->file->size - open_file->at;
    if (count > left) {
        count = left > 0 ? left : 0;
    }
    if (out) {
        memcpy(out, open_file->file->data + open_file->at, (size_t)count);
    }
    open_file->at += count;
    pthread_mutex_unlock(&sb_jdk_files_lock);
    return count;
}

jdk_open_t sb_jdk_file_state(int fd) {
    pthread_mutex_lock(&sb_jdk_files_lock);
    jdk_open_t state = sb_jdk_open_files[fd - JDK_FD];
    pthread_mutex_unlock(&sb_jdk_files_lock);
    return state;
}

void sb_jdk_file_close(int fd) {
    pthread_mutex_lock(&sb_jdk_files_lock);
    sb_jdk_open_files[fd - JDK_FD].file = NULL;
    pthread_mutex_unlock(&sb_jdk_files_lock);
}
