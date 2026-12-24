#ifndef MACAPK_SCANDIRAT_FALLBACK_H
#define MACAPK_SCANDIRAT_FALLBACK_H

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifdef __cplusplus
extern "C" {
#endif

static inline int macapk_darwin_scandirat_fallback(
    int dirfd, const char* path, struct dirent*** namelist,
    int (*filter)(const struct dirent*),
    int (*compar)(const struct dirent**, const struct dirent**)) {
    if (!path || !namelist) { errno = EFAULT; return -1; }
    DIR* dir;
    if (dirfd == AT_FDCWD || path[0] == '/') {
        dir = opendir(path);
    } else {
        int fd = openat(dirfd, path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (fd < 0) return -1;
        dir = fdopendir(fd);
        if (!dir) { int saved = errno; close(fd); errno = saved; return -1; }
    }
    if (!dir) return -1;

    struct dirent** entries = NULL;
    size_t count = 0, capacity = 0;
    int failure = 0;
    struct dirent* entry;
    for (;;) {
        errno = 0;
        entry = readdir(dir);
        if (!entry) { if (errno) failure = errno; break; }
        if (filter && !filter(entry)) continue;
        size_t minimum = offsetof(struct dirent, d_name) + entry->d_namlen + 1;
        size_t size = entry->d_reclen > minimum ? entry->d_reclen : minimum;
        struct dirent* copy = (struct dirent*)malloc(size);
        if (!copy) { failure = ENOMEM; break; }
        memcpy(copy, entry, size);
        if (count == capacity) {
            size_t next = capacity ? capacity * 2 : 8;
            if (next < capacity || next > (size_t)-1 / sizeof(*entries)) {
                free(copy); failure = ENOMEM; break;
            }
            struct dirent** grown = (struct dirent**)realloc(entries, next * sizeof(*entries));
            if (!grown) { free(copy); failure = ENOMEM; break; }
            entries = grown; capacity = next;
        }
        entries[count++] = copy;
    }
    int close_error = closedir(dir);
    if (!failure && close_error != 0) failure = errno;
    if (failure) {
        for (size_t i = 0; i < count; ++i) free(entries[i]);
        free(entries); errno = failure; return -1;
    }
    if (compar && count > 1) qsort(entries, count, sizeof(*entries),
        (int (*)(const void*, const void*))compar);
    *namelist = entries;
    return (int)count;
}

#ifdef __cplusplus
}
#endif
#endif
