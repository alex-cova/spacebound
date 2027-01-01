// The files of the image (io/image.c).
#ifndef SB_INTERNAL_IMAGE_H
#define SB_INTERNAL_IMAGE_H

#include <sys/stat.h>

#include "common.h"

#pragma GCC visibility push(hidden)

#define IMAGE_HOME "/spacebound-image"
#define JDK_HOME "/spacebound-jdk"
#define JDK_FD 0x40000000

typedef struct jdk_file {
    struct jdk_file *next;
    const char *path;
    const unsigned char *data;
    long long size;
} jdk_file_t;

typedef struct {
    const jdk_file_t *file;
    long long at;
} jdk_open_t;

typedef struct {
    int count;
    int next;
    char **names;
} listing_t;

int sb_is_below(const char *path, const char *name, size_t length);
size_t sb_without_slashes(const char *path);
int sb_is_image_path(const char *path);
int sb_image_entry(const char *path);
int sb_file_stat(const char *path, struct stat *st);
int sb_file_access(const char *path, int mode);
void sb_listing_add(listing_t *list, const char *name, size_t length);
void sb_listing_free(listing_t *list);
listing_t *sb_list_directory(const char *path);
long long sb_jdk_file_size(const char *path);
int sb_image_file(const char *path, jdk_file_t *file);
int sb_jdk_file_open(const char *path);
long long sb_jdk_file_take(int fd, unsigned char *out, long long count);
jdk_open_t sb_jdk_file_state(int fd);
void sb_jdk_file_close(int fd);
extern pthread_mutex_t sb_jdk_files_lock;
extern jdk_open_t *sb_jdk_open_files;

#pragma GCC visibility pop

#endif
