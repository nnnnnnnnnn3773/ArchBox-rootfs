/*
 * mmap_test.c -- guest mmap smoke test: anonymous private mapping
 * plus a MAP_SHARED file mapping written/read in both directions
 * (ArchBox M3).
 *
 * Plain C11 + POSIX, no other dependencies. Built for the *guest*
 * glibc (aarch64), never for the host: see BUILD-GUEST-TESTS.md.
 *
 * What it exercises under the manual-map loader + seccomp filter:
 *   - mmap(222) MAP_PRIVATE|MAP_ANONYMOUS: the host kernel picks the
 *     address inside the same process that also holds the manually
 *     mapped guest image; the loader must not reserve/fence address
 *     space in a way that breaks ordinary guest mmap (no trap needed,
 *     pure pass-through).
 *   - mmap MAP_SHARED on a real fd (mkstemp under guest /tmp, which
 *     the path shim resolves into the rootfs on the host fs): writes
 *     through the mapping must be visible to pread() on the fd, and
 *     pwrite() on the fd must be visible through a fresh mapping.
 *   - munmap of both mappings.
 *
 * Expected stdout on success (exactly one line):
 *   MMAP_OK
 * Expected exit status: 0.
 * On any failure a "MMAP_FAIL stage=<where> errno=<n>" line goes to
 * stderr and the exit status is 1.
 */
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

static int fail_stage(const char *stage)
{
    int e = errno;

    fprintf(stderr, "MMAP_FAIL stage=%s errno=%d\n", stage, e);
    return 1;
}

int main(void)
{
    const size_t len = 4096;
    unsigned char *anon;
    char tmpl[] = "/tmp/archbox-mmap-test-XXXXXX";
    int fd;
    char *map;
    char *map2;
    char buf[32];
    ssize_t n;

    /* --- 1. anonymous private mapping: write, read back, unmap --- */
    anon = mmap(NULL, len, PROT_READ | PROT_WRITE,
                MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (anon == MAP_FAILED)
        return fail_stage("mmap-anon");
    memcpy(anon, "ArchBoxAnon!", 12); /* 12 chars, no NUL needed */
    if (memcmp(anon, "ArchBoxAnon!", 12) != 0) {
        munmap(anon, len);
        fprintf(stderr, "MMAP_FAIL stage=anon-data-mismatch\n");
        return 1;
    }
    anon[0] = 'M';
    if (anon[0] != 'M' || anon[11] != '!') {
        munmap(anon, len);
        fprintf(stderr, "MMAP_FAIL stage=anon-write\n");
        return 1;
    }
    if (munmap(anon, len) < 0)
        return fail_stage("munmap-anon");

    /* --- 2. shared file mapping: write via mapping, read via fd --- */
    fd = mkstemp(tmpl);
    if (fd < 0)
        return fail_stage("mkstemp");
    (void)unlink(tmpl); /* fd stays valid; no path cleanup needed */

    if (ftruncate(fd, (off_t)len) < 0)
        return fail_stage("ftruncate");

    map = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED)
        return fail_stage("mmap-shared");
    memcpy(map, "MMAP_SHARED_OK!!", 16); /* exactly 16 chars */
    if (msync(map, len, MS_SYNC) < 0)
        return fail_stage("msync");
    if (memcmp(map, "MMAP_SHARED_OK!!", 16) != 0) {
        munmap(map, len);
        fprintf(stderr, "MMAP_FAIL stage=shared-data-mismatch\n");
        return 1;
    }
    if (munmap(map, len) < 0)
        return fail_stage("munmap-shared");

    memset(buf, 0, sizeof(buf));
    n = pread(fd, buf, 16, 0);
    if (n != 16)
        return fail_stage("pread-after-mmap-write");
    if (memcmp(buf, "MMAP_SHARED_OK!!", 16) != 0) {
        fprintf(stderr, "MMAP_FAIL stage=pread-data-mismatch\n");
        return 1;
    }

    /* --- 3. reverse direction: write via fd, read via mapping --- */
    if (pwrite(fd, "WRITTEN_VIA_WRITE!", 18, 0) != 18)
        return fail_stage("pwrite");
    map2 = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, 0);
    if (map2 == MAP_FAILED)
        return fail_stage("mmap-shared-2");
    if (memcmp(map2, "WRITTEN_VIA_WRITE!", 18) != 0) {
        munmap(map2, len);
        fprintf(stderr, "MMAP_FAIL stage=shared2-data-mismatch\n");
        return 1;
    }
    if (munmap(map2, len) < 0)
        return fail_stage("munmap-shared-2");

    close(fd);
    printf("MMAP_OK\n");
    fflush(stdout);
    return 0;
}
