#define _DARWIN_C_SOURCE
#include "scandirat_fallback.h"

#include <stdio.h>
#include <sys/stat.h>
#include <sys/types.h>

static int dirs_only(const struct dirent* entry) { return entry->d_type == DT_DIR; }
static int reverse_name(const struct dirent** a, const struct dirent** b) {
    return -strcmp((*a)->d_name, (*b)->d_name);
}
static int name_order(const void* a, const void* b) {
    return strcmp((*(const struct dirent* const*)a)->d_name,
                  (*(const struct dirent* const*)b)->d_name);
}
static int no_dot_entries(const struct dirent* entry) {
    return strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0;
}
static void free_list(struct dirent** list, int count) {
    for (int i = 0; i < count; ++i) free(list[i]);
    free(list);
}
static int compare_lists(const char* label, struct dirent** actual, int actual_count,
                         struct dirent** expected, int expected_count) {
    int ok = actual_count == expected_count;
    if (ok) for (int i = 0; i < actual_count; ++i) {
        if (strcmp(actual[i]->d_name, expected[i]->d_name) != 0 ||
            actual[i]->d_type != expected[i]->d_type ||
            actual[i]->d_ino != expected[i]->d_ino) { ok = 0; break; }
    }
    printf("%s: %s\n", label, ok ? "PASS" : "FAIL");
    free_list(actual, actual_count); free_list(expected, expected_count);
    return ok;
}
static int run_case(const char* label, int dirfd, const char* path,
                    const char* absolute, int (*filter)(const struct dirent*),
                    int (*compar)(const struct dirent**, const struct dirent**),
                    int normalize) {
    struct dirent **actual = NULL, **expected = NULL;
    int an = macapk_darwin_scandirat_fallback(dirfd, path, &actual, filter, compar);
    int en = scandir(absolute, &expected, filter, compar);
    if (normalize && an >= 0 && en >= 0) {
        qsort(actual, (size_t)an, sizeof(*actual), name_order);
        qsort(expected, (size_t)en, sizeof(*expected), name_order);
    }
    return compare_lists(label, actual, an, expected, en);
}

int main(void) {
    char root[] = "/tmp/scandirat-fallback-XXXXXX";
    if (!mkdtemp(root)) { perror("mkdtemp"); return 1; }
    const char* files[] = {"Alpha", "alpha", "Beta", ".hidden", "zeta", "middle"};
    int ok = 1;
    for (size_t i = 0; i < sizeof(files) / sizeof(files[0]); ++i) {
        char path[1024]; snprintf(path, sizeof(path), "%s/%s", root, files[i]);
        FILE* f = fopen(path, "w"); if (!f) { perror("fopen"); return 1; } fclose(f);
    }
    const char* dirs[] = {"Folder", "child", "subdir"};
    for (size_t i = 0; i < sizeof(dirs) / sizeof(dirs[0]); ++i) {
        char path[1024]; snprintf(path, sizeof(path), "%s/%s", root, dirs[i]);
        if (mkdir(path, 0700) != 0) { perror("mkdir"); return 1; }
    }
    int parent = open("/tmp", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (parent < 0) { perror("open /tmp"); return 1; }
    const char* relative = strrchr(root, '/') + 1;
    ok &= run_case("absolute alphasort", AT_FDCWD, root, root, NULL, alphasort, 0);
    ok &= run_case("relative filter alphasort", parent, relative, root, no_dot_entries, alphasort, 0);
    ok &= run_case("directory reverse comparator", AT_FDCWD, root, root, dirs_only, reverse_name, 0);
    ok &= run_case("no comparator name set", AT_FDCWD, root, root, NULL, NULL, 1);
    errno = 0;
    struct dirent** list = NULL;
    int count = macapk_darwin_scandirat_fallback(AT_FDCWD, "/definitely-missing-scandirat", &list, NULL, NULL);
    int missing_ok = count == -1 && errno == ENOENT;
    printf("missing path errno: %s\n", missing_ok ? "PASS" : "FAIL"); ok &= missing_ok;
    char regular[1024]; snprintf(regular, sizeof(regular), "%s/Alpha", root);
    errno = 0; count = macapk_darwin_scandirat_fallback(AT_FDCWD, regular, &list, NULL, NULL);
    int file_ok = count == -1 && errno == ENOTDIR;
    printf("regular file errno: %s\n", file_ok ? "PASS" : "FAIL"); ok &= file_ok;
    close(parent);
    for (size_t i = 0; i < sizeof(files) / sizeof(files[0]); ++i) {
        char path[1024]; snprintf(path, sizeof(path), "%s/%s", root, files[i]); unlink(path);
    }
    for (size_t i = 0; i < sizeof(dirs) / sizeof(dirs[0]); ++i) {
        char path[1024]; snprintf(path, sizeof(path), "%s/%s", root, dirs[i]); rmdir(path);
    }
    rmdir(root);
    return ok ? 0 : 1;
}
