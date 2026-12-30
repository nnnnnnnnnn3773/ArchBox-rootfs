/*
 * fork_exec_test.c -- guest fork + execl + waitpid smoke test (ArchBox M3).
 *
 * Plain C11 + POSIX, no other dependencies. Built for the *guest*
 * glibc (aarch64), never for the host: see BUILD-GUEST-TESTS.md.
 *
 * The child execl()s the guest's /bin/echo. Under a manual-map loader
 * a guest execve(221) cannot simply exec on the host kernel: the
 * host fs has no guest /lib/ld-linux-aarch64.so.1 at the guest path,
 * so the trap handler / loader must intercept execve and re-enter
 * the loader binary (host path) with the guest program path, argv
 * and env encoded for it, which then manual-maps /bin/echo fresh.
 * This test is the end-to-end check that that re-entry works.
 *
 * Note this uses plain fork(), NOT vfork(): on aarch64 glibc
 * implements both via clone() (fork: CLONE_CHILD_SETTID|
 * CLONE_CHILD_CLEARTID|SIGCHLD; vfork: CLONE_VM|CLONE_VFORK|SIGCHLD).
 * The fork() child gets its own copy of memory and may safely run
 * the handler's execve translation. The vfork() child shares the
 * parent's memory/stack until exec -- handler-side re-entry from
 * that child is unsafe without the clone-trap emulation described
 * in ANALYSIS.md ("vfork semantics"), so vfork is deliberately
 * not exercised here.
 *
 * Expected stdout on success (exactly these two lines, echo first:
 * the child must exec and exit before waitpid returns):
 *   hello-from-child
 *   FORKEXEC_OK
 * Expected exit status: 0.
 * Failure signatures (all print FORKEXEC_FAIL ... to stderr, exit 1):
 *   - child execl errno=2 (ENOENT), child exits 127, no echo line:
 *     guest execve re-entry is missing -- the host kernel was asked
 *     to exec the glibc binary directly and could not find its
 *     PT_INTERP on the host fs. Expected limitation signature if the
 *     manual-map loader does not yet translate execve.
 *   - FORKEXEC_FAIL waitpid / child_status=<n>: fork/clone or
 *     wait4 handling in the loader+filter is broken.
 */
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void)
{
    pid_t pid;
    pid_t waited;
    int status;

    /* Never duplicate buffered output into the fork child. */
    fflush(stdout);
    fflush(stderr);

    pid = fork();
    if (pid < 0) {
        fprintf(stderr, "FORKEXEC_FAIL fork errno=%d\n", errno);
        return 1;
    }

    if (pid == 0) {
        /* Child: replace image with the guest echo. If execl returns
         * at all it failed; _exit (not exit) avoids running inherited
         * stdio cleanup / atexit handlers in the copied image. */
        int e;

        execl("/bin/echo", "echo", "hello-from-child", (char *)NULL);
        e = errno;
        fprintf(stderr, "FORKEXEC_FAIL child execl errno=%d\n", e);
        _exit(127);
    }

    /* Parent: reap the child, tolerating EINTR interruptions. */
    for (;;) {
        waited = waitpid(pid, &status, 0);
        if (waited == pid)
            break;
        if (waited < 0 && errno == EINTR)
            continue;
        fprintf(stderr, "FORKEXEC_FAIL waitpid errno=%d\n", errno);
        return 1;
    }

    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        if (WIFEXITED(status))
            fprintf(stderr, "FORKEXEC_FAIL child_status=%d\n",
                    WEXITSTATUS(status));
        else
            fprintf(stderr, "FORKEXEC_FAIL child_status=raw:%d\n", status);
        return 1;
    }

    printf("FORKEXEC_OK\n");
    fflush(stdout);
    return 0;
}
