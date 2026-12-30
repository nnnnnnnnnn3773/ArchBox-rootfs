/*
 * thread_test.c -- guest pthread_create/join smoke test (ArchBox M3).
 *
 * Plain C11 + POSIX pthreads, no other dependencies. Built for the
 * *guest* glibc (aarch64), never for the host: see BUILD-GUEST-TESTS.md.
 *
 * What it exercises under the manual-map loader + seccomp trap filter:
 *   - pthread_create x3  -> guest glibc tries clone3(435) first on
 *     glibc >= 2.34; the trap handler must answer -ENOSYS so glibc
 *     falls back to clone(220). Older glibc and musl use clone directly.
 *   - clone pass-through with CLONE_THREAD|CLONE_VM|... : new host
 *     thread shares the trap handler disposition and handler state.
 *   - futex(98) wait/wake in pthread_join, set_tid_address(96) and
 *     clear-child-tid handling in the exiting threads, mmap/mprotect
 *     for thread stacks, rseq(293) registration attempts by guest
 *     glibc (handler must answer -ENOSYS, glibc then runs without rseq).
 *
 * Expected stdout on success (exactly one line):
 *   THREADS_OK sum=1400
 * (workers square 10, 20, 30 -> 100 + 400 + 900 = 1400)
 * Expected exit status: 0.
 * On any failure a "THREADS_FAIL ..." line goes to stderr, exit 1.
 * Silent death with no output at all means the *host platform*
 * seccomp policy killed the process on some syscall before the guest
 * code ran (e.g. clone3/rseq killed, not trapped) -- see ANALYSIS.md.
 */
#define _POSIX_C_SOURCE 200809L

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

struct sum_job {
    int input;
    int output;
};

static void *square_worker(void *arg)
{
    struct sum_job *job = (struct sum_job *)arg;

    job->output = job->input * job->input;
    return NULL;
}

int main(void)
{
    struct sum_job jobs[3] = { { 10, 0 }, { 20, 0 }, { 30, 0 } };
    pthread_t threads[3];
    int created = 0;
    int sum = 0;
    int i;

    for (i = 0; i < 3; i++) {
        int rc = pthread_create(&threads[i], NULL, square_worker, &jobs[i]);

        if (rc != 0) {
            fprintf(stderr, "THREADS_FAIL pthread_create[%d] rc=%d\n", i, rc);
            /* Join whatever was created so we never leak live threads. */
            while (--created >= 0)
                (void)pthread_join(threads[created], NULL);
            return 1;
        }
        created++;
    }

    for (i = 0; i < 3; i++) {
        int rc = pthread_join(threads[i], NULL);

        if (rc != 0) {
            fprintf(stderr, "THREADS_FAIL pthread_join[%d] rc=%d\n", i, rc);
            return 1;
        }
        sum += jobs[i].output;
    }

    if (sum != 1400) {
        fprintf(stderr, "THREADS_FAIL sum=%d expected=1400\n", sum);
        return 1;
    }

    printf("THREADS_OK sum=%d\n", sum);
    fflush(stdout);
    return 0;
}
