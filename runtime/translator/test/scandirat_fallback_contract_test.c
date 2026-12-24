/* Contract tests for macapk_darwin_scandirat_fallback (black-box). */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "scandirat_fallback.h"

static int g_pass, g_fail, g_skip;

#define CHECK(name, cond)                                              \
  do {                                                                 \
    if (cond) { printf("PASS: %s\n", name); g_pass++; }                \
    else { printf("FAIL: %s (line %d)\n", name, __LINE__); g_fail++; } \
  } while (0)

static char g_root[PATH_MAX];

static void touch(const char* dir, const char* name) {
  char p[PATH_MAX + 512];
  snprintf(p, sizeof p, "%s/%s", dir, name);
  int fd = open(p, O_CREAT | O_WRONLY, 0644);
  if (fd >= 0) close(fd);
}

static void mkd(const char* dir, const char* name) {
  char p[PATH_MAX + 512];
  snprintf(p, sizeof p, "%s/%s", dir, name);
  mkdir(p, 0755);
}

static void free_list(struct dirent** l, int n) {
  for (int i = 0; i < n; i++) free(l[i]);
  free(l);
}

static int not_dot(const struct dirent* e) { return e->d_name[0] != '.'; }
static int g_calls;
static int counting_filter(const struct dirent* e) { (void)e; g_calls++; return 1; }
static int reject_all(const struct dirent* e) { (void)e; return 0; }
static int rev_cmp(const struct dirent** a, const struct dirent** b) {
  return strcmp((*b)->d_name, (*a)->d_name);
}
static int name_cmp(const struct dirent** a, const struct dirent** b) {
  return strcmp((*a)->d_name, (*b)->d_name);
}

static int same_lists(const char* name, struct dirent** a, int na, struct dirent** b, int nb) {
  if (na != nb) { printf("  %s: count %d vs %d\n", name, na, nb); return 0; }
  for (int i = 0; i < na; i++) {
    if (strcmp(a[i]->d_name, b[i]->d_name) != 0 || a[i]->d_type != b[i]->d_type ||
        a[i]->d_ino != b[i]->d_ino) {
      printf("  %s: mismatch at %d (%s vs %s)\n", name, i, a[i]->d_name, b[i]->d_name);
      return 0;
    }
  }
  return 1;
}

static int has(struct dirent** l, int n, const char* nm) {
  for (int i = 0; i < n; i++) if (strcmp(l[i]->d_name, nm) == 0) return 1;
  return 0;
}

int main(void) {
  char tmpl[] = "/tmp/sdf_contract.XXXXXX";
  char* r = mkdtemp(tmpl);
  if (!r) { perror("mkdtemp"); return 2; }
  if (!realpath(r, g_root)) strcpy(g_root, r);

  char main_dir[PATH_MAX + 16], sub[PATH_MAX + 32];
  snprintf(main_dir, sizeof main_dir, "%s/main", g_root);
  mkdir(main_dir, 0755);
  touch(main_dir, "alpha"); touch(main_dir, "beta"); touch(main_dir, "gamma");
  touch(main_dir, ".hidden"); mkd(main_dir, "subdir");
  snprintf(sub, sizeof sub, "%s/subdir", main_dir);
  touch(sub, "inner");

  struct dirent **fb, **ref;
  int nf, nr;

  /* Match scandir: NULL filter + alphasort */
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, main_dir, &fb, NULL, alphasort);
  nr = scandir(main_dir, &ref, NULL, alphasort);
  CHECK("matches scandir (NULL filter, alphasort)", nf > 0 && same_lists("nullfilter", fb, nf, ref, nr));
  if (nf > 0) {
    int ok = 1;
    for (int i = 0; i < nf; i++)
      if (fb[i]->d_namlen != strlen(fb[i]->d_name)) ok = 0;
    CHECK("d_namlen equals strlen(d_name)", ok);
    CHECK("includes . and .. when unfiltered", has(fb, nf, ".") && has(fb, nf, ".."));
    CHECK("count is 5 entries + . + ..", nf == 7);
  }
  if (nf > 0) free_list(fb, nf);
  if (nr > 0) free_list(ref, nr);

  /* Match scandir: dot filter + alphasort */
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, main_dir, &fb, not_dot, alphasort);
  nr = scandir(main_dir, &ref, not_dot, alphasort);
  CHECK("matches scandir (dot filter, alphasort)", nf > 0 && same_lists("dotfilter", fb, nf, ref, nr));
  CHECK("dot filter yields 4 entries", nf == 4);
  if (nf > 0) free_list(fb, nf);
  if (nr > 0) free_list(ref, nr);

  /* Relative via parent dirfd */
  int pfd = open(g_root, O_RDONLY | O_DIRECTORY);
  nf = macapk_darwin_scandirat_fallback(pfd, "main/subdir", &fb, not_dot, alphasort);
  CHECK("relative path via parent dirfd", nf == 1 && strcmp(fb[0]->d_name, "inner") == 0);
  if (nf > 0) free_list(fb, nf);
  close(pfd);

  /* Relative with AT_FDCWD after chdir */
  char oldcwd[PATH_MAX];
  if (!getcwd(oldcwd, sizeof oldcwd)) strcpy(oldcwd, "/");
  if (chdir(g_root) != 0) perror("chdir");
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, "main/subdir", &fb, not_dot, alphasort);
  CHECK("relative path with AT_FDCWD after chdir", nf == 1 && strcmp(fb[0]->d_name, "inner") == 0);
  if (nf > 0) free_list(fb, nf);
  if (chdir(oldcwd) != 0) perror("chdir back");

  /* Absolute path ignores bogus dirfd */
  nf = macapk_darwin_scandirat_fallback(9999, sub, &fb, not_dot, alphasort);
  CHECK("absolute path with bogus dirfd works", nf == 1 && strcmp(fb[0]->d_name, "inner") == 0);
  if (nf > 0) free_list(fb, nf);

  /* Errors */
  errno = 0;
  nf = macapk_darwin_scandirat_fallback(9999, "main", &fb, NULL, NULL);
  CHECK("relative path + bad dirfd -> -1/EBADF", nf == -1 && errno == EBADF);

  char missing[PATH_MAX + 32], file[PATH_MAX + 32];
  snprintf(missing, sizeof missing, "%s/nope", g_root);
  errno = 0;
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, missing, &fb, NULL, NULL);
  CHECK("missing path -> -1/ENOENT", nf == -1 && errno == ENOENT);

  snprintf(file, sizeof file, "%s/alpha", main_dir);
  errno = 0;
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, file, &fb, NULL, NULL);
  CHECK("regular file -> -1/ENOTDIR", nf == -1 && errno == ENOTDIR);

  errno = 0;
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, NULL, &fb, NULL, NULL);
  CHECK("NULL path -> -1/EFAULT", nf == -1 && errno == EFAULT);

  errno = 0;
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, main_dir, NULL, NULL, NULL);
  CHECK("NULL namelist -> -1/EFAULT", nf == -1 && errno == EFAULT);

  /* Reject-all */
  char empty[PATH_MAX + 16];
  snprintf(empty, sizeof empty, "%s/empty", g_root);
  mkdir(empty, 0755);
  fb = NULL;
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, empty, &fb, reject_all, NULL);
  CHECK("reject-all filter on empty dir -> 0", nf == 0);
  if (nf == 0) free(fb);
  fb = NULL;
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, main_dir, &fb, reject_all, alphasort);
  CHECK("reject-all filter on populated dir -> 0", nf == 0);
  if (nf == 0) free(fb);

  /* Reverse comparator */
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, main_dir, &fb, not_dot, rev_cmp);
  int rev_ok = nf == 4;
  for (int i = 0; rev_ok && i + 1 < nf; i++)
    if (strcmp(fb[i]->d_name, fb[i + 1]->d_name) < 0) rev_ok = 0;
  CHECK("custom reverse comparator gives reverse order", rev_ok);
  if (nf > 0) free_list(fb, nf);

  /* 300 entries */
  char big[PATH_MAX + 16];
  snprintf(big, sizeof big, "%s/big", g_root);
  mkdir(big, 0755);
  for (int i = 0; i < 300; i++) { char n[32]; snprintf(n, sizeof n, "f%04d", i); touch(big, n); }
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, big, &fb, not_dot, name_cmp);
  int big_ok = nf == 300;
  for (int i = 0; big_ok && i < nf; i++) {
    char n[32]; snprintf(n, sizeof n, "f%04d", i);
    if (strcmp(fb[i]->d_name, n) != 0) big_ok = 0;
  }
  CHECK("300 entries all returned and sorted", big_ok);
  if (nf > 0) free_list(fb, nf);

  /* Long name */
  char longdir[PATH_MAX + 16], lname[256];
  snprintf(longdir, sizeof longdir, "%s/long", g_root);
  mkdir(longdir, 0755);
  memset(lname, 'x', 255); lname[255] = 0;
  touch(longdir, lname);
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, longdir, &fb, not_dot, NULL);
  CHECK("255-char name copied intact",
        nf == 1 && strlen(fb[0]->d_name) == 255 && strcmp(fb[0]->d_name, lname) == 0 &&
            fb[0]->d_namlen == 255);
  if (nf > 0) free_list(fb, nf);

  /* Case-only names */
  char casedir[PATH_MAX + 16];
  snprintf(casedir, sizeof casedir, "%s/case", g_root);
  mkdir(casedir, 0755);
  touch(casedir, "Name"); touch(casedir, "name");
  nr = scandir(casedir, &ref, not_dot, alphasort);
  if (nr == 2) {
    nf = macapk_darwin_scandirat_fallback(AT_FDCWD, casedir, &fb, not_dot, alphasort);
    CHECK("names differing only in case both kept", nf == 2 && has(fb, nf, "Name") && has(fb, nf, "name"));
    if (nf > 0) free_list(fb, nf);
  } else {
    printf("SKIP: case-only names (volume is case-insensitive)\n");
    g_skip++;
  }
  if (nr > 0) free_list(ref, nr);

  /* Filter called once per entry */
  g_calls = 0;
  nf = macapk_darwin_scandirat_fallback(AT_FDCWD, main_dir, &fb, counting_filter, NULL);
  CHECK("filter called once per entry", nf == 7 && g_calls == 7);
  if (nf > 0) free_list(fb, nf);

  /* Cleanup */
  char cmd[PATH_MAX + 32];
  snprintf(cmd, sizeof cmd, "rm -rf '%s'", g_root);
  if (strncmp(g_root, "/tmp/", 5) == 0 || strncmp(g_root, "/private/tmp/", 13) == 0) {
    if (system(cmd) != 0) printf("cleanup failed\n");
  }

  printf("SUMMARY: %d passed, %d failed, %d skipped\n", g_pass, g_fail, g_skip);
  return g_fail ? 1 : 0;
}
