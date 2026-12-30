# M3 — Threading under the manual-map loader + seccomp trap filter

Staging research for the main session (no app code changed). Scope question:
guest programs that create threads, fork/exec, and mmap must work when the
guest glibc image is manual-mapped into the Android host process and a
seccomp `SECCOMP_RET_TRAP` filter + SIGSYS handler (the `trap.c` design in
`modules/native-loader/` / `modules/m2-trap-tier1/`) sits in front of the
host kernel. Companion sources: `guest-tests/thread_test.c`,
`guest-tests/fork_exec_test.c`, `guest-tests/mmap_test.c`.
Build/run instructions: `BUILD-GUEST-TESTS.md`.

Syscall numbers below are the aarch64 generic numbers the filter sees.

## 1. Syscall map (verdict per syscall)

| Syscall (nr) | Verdict | Why |
|---|---|---|
| `clone3` (435) | **Trap → handler answers `-ENOSYS`** | glibc `pthread_create` falls back to `clone` on ENOSYS (§2). Never answer `-EPERM`/`-EINVAL`. |
| `clone` (220) | **Pass-through (not in filter)** | The real thread/fork/vfork primitive on aarch64; host kernel does the work in-process (§3). |
| `futex` (98) | **Pass-through** | Guest pthread locks/condvars/join all bottom out here; Android's own seccomp policy allows it (§4). |
| `rseq` (293) | **Trap → handler answers `-ENOSYS`** (add to filter, §5) | Platform policy may trap it; guest glibc disables rseq on ENOSYS and runs correctly without it. |
| `set_tid_address` (96), `set_robust_list` (97) | **Pass-through** | Per-thread TLS bookkeeping; kernel writes to a guest VA in the same process (§6). |
| `sigaltstack` | **Pass-through** (guest's own), shim's own needs care (§3) | Kernel state is per-thread, but the *pointer* is copied by clone. |
| `mmap`/`mprotect`/`munmap` (222…) | **Pass-through** | Host kernel allocates in-process; manual-map region must simply not be fenced off (§7). |
| `execve` (221) | **Trap → re-enter loader** (§8) | A glibc guest binary cannot exec directly on the host fs (PT_INTERP). |
| `fork`/`vfork` | **No syscall on aarch64** | glibc implements both as `clone` (§8); the trap surface is `clone` flags + `execve`. |

## 2. clone3 → -ENOSYS, and why glibc falls back (verified from knowledge)

- **glibc ≥ 2.34** (Debian 12 = 2.36, Ubuntu 22.04+ = 2.35, current Arch =
  2.4x — i.e. the generations a current rootfs ships; confirm in-guest
  with `ldd --version`): `pthread_create` in `nptl/create_thread.c`
  tries `clone3` first (guarded by `#ifdef __NR_clone3`). When the
  `clone3` call fails with **`errno == ENOSYS`** it retries the whole
  creation with the legacy `clone()` path. ENOSYS is the contractual
  trigger: it is what a pre-5.3 kernel returns, and glibc's code is
  written around exactly that. Answering `-EPERM` or `-EINVAL` instead
  risks glibc treating it as a real failure and `pthread_create`
  returning an error (newer glibc also retries on some other errnos in
  some paths, but ENOSYS is the one guaranteed by the source-level
  contract). **Handler rule: `clone3` → return exactly `-ENOSYS`.**
  The existing handler already does this (`modules/m2-trap-tier1/trap.c`,
  `case __NR_clone3: return -ENOSYS;`) — keep it.
- **glibc < 2.34**: `pthread_create` never tried `clone3`; it used
  `clone()` directly. The trap entry is harmless dead code there.
- **Caveat — direct `clone3()` callers are not covered.** The public
  `clone3()` wrapper just makes the syscall; only internal
  `pthread_create` has the fallback. A guest program/library calling
  `clone3()` directly (some modern fork-exec helpers do) gets ENOSYS
  and must handle it itself. `thread_test.c` proves the pthread path,
  not arbitrary `clone3()` callers.
- **musl difference**: musl's `pthread_create`
  (`src/thread/pthread_create.c`) issues legacy `clone()` directly
  (`CLONE_VM|CLONE_FS|CLONE_FILES|CLONE_SIGHAND|CLONE_THREAD|
  CLONE_SYSVSEM|CLONE_SETTLS|CLONE_PARENT_SETTID|CLONE_CHILD_CLEARTID`)
  and never attempts `clone3`. So for a musl guest the clone3 trap
  entry is irrelevant to threading (it only matters if musl later
  adds a clone3 attempt, in which case the same -ENOSYS answer is
  the safe one). Musl guests are also typically static, which changes
  the manual-map picture, but that's outside this module.
- **Platform-filter caveat**: seccomp filters stack by *most
  restrictive action wins* (KILL > TRAP > ERRNO > ALLOW), regardless
  of installation order. If the Android platform filter *kills* on
  clone3 (`SECCOMP_RET_KILL_PROCESS`, used by some Android versions/
  OEM builds) our handler never runs, glibc never sees ENOSYS, and
  `thread_test` dies silently. Diagnostic: the probe shim logs a
  `TRAP nr=435` line iff *our* handler received the trap; no line +
  sudden death = platform kill, and that is a device/policy finding,
  not a loader bug. (Android's app policy does allow `clone`; clone3
  handling varies by release — verify on the target device.)

## 3. clone passes through — threads share handler state

`clone` is not trapped (correctly): under manual-map the guest's
glibc clone is a real host clone in the same process, so the kernel
creates a real thread with the guest-supplied stack/TLS. Consequences
the handler design must live with:

- **Signal disposition is inherited.** The cloned thread runs with
  the shim's SIGSYS handler installed. Good — traps from guest
  threads land in the same handler. Seccomp filters are likewise
  copied per-task on clone, so every guest thread is filtered.
- **Handler static state is process-global and shared** (same
  `.bss`, same manual-mapped shim). Current handler state
  (`m2-trap-tier1/trap.c`): fake ids are plain
  `volatile sig_atomic_t g_ruid/g_euid/...` ints; the re-entry guard
  is `static __thread int t_in_passthrough`; pass-through scratch
  (`g_uname_scratch`, `g_sigmask_scratch`) is process-global;
  the sequestered guest SIGSYS disposition is one global struct.
  - **Fake-id cache — benign races, by design.** Aligned 32-bit
    loads/stores on aarch64 don't tear, so concurrent getter/setter
    threads can't produce garbage values. The observable race is
    semantic only: a getter can see a *mixed triple* (new ruid, old
    euid) and last-writer-wins between two setters. The cache is
    already documented as process-wide while kernel creds are
    per-thread — threading doesn't make that limitation worse, it
    just makes it visible. Formally it's a C11 data race; in the
    compiled handler these are single load/store instructions, and
    the handler must never take a lock (it runs in signal context
    on an interrupted thread that may hold it). Accept, document.
    Same for `g_ids_env[96]`: a setter rewrites the env string in
    place while another guest thread `getenv`s — a torn read is
    possible but only if the guest races setuid against getenv,
    which is racy guest behaviour already.
  - **`__thread` guard caveat.** `t_in_passthrough` relies on the
    shim's host TLS being valid on every guest thread. That holds
    if the loader spawns guest threads via host `pthread_create`
    (host TLS initialised by bionic before the thread runs). If a
    guest thread were ever created by a raw guest `clone` that
    installs *guest* TLS (`tp`) without switching the host TLS
    pointer, `__thread` access in the handler would read the wrong
    (or uninitialised) TLS. **Requirement:** the manual loader's
    thread-spawn path must guarantee host TLS is live before any
    trapped syscall can occur on the new thread. Verify this path
    when the loader's clone translation is written; it is the
    sharpest thread-safety edge in the whole design.
  - **Scratch buffers / sequestered guest SIGSYS act**: process-
    global, written by whichever thread traps. Benign for the
    byte-identical uname scratch (already documented in trap.c);
    the guest-SIGSYS sequestration races only if two guest threads
    install guest SIGSYS handlers simultaneously — acceptable,
    process-wide disposition is what POSIX gives us anyway.

- **Alt stack: per-thread state, shared pointer after clone.**
  In the kernel, `sigaltstack` state (`sas_ss_sp/size/flags`) lives
  in `task_struct` — it *is* per-thread. But `clone` copies the
  whole `task_struct`, so a newborn thread inherits the *same
  `ss_sp` value*, i.e. the same backing memory, until it calls
  `sigaltstack` itself. Two uses must not be conflated:
  1. *Guest* altstack (for guest SIGSEGV etc.): guest calls
     `sigaltstack` → pass-through is correct; each guest thread
     that wants one sets its own. Guest threads that don't set one
     inherit the pointer but, absent a `SA_ONSTACK` handler being
     delivered on them, never use it.
  2. *Shim* altstack (for the SIGSYS trap handler): **risk.**
     If the handler is installed `SA_ONSTACK` with one altstack
     registered on the main thread, every guest thread inherits
     that same `ss_sp`. If traps fire concurrently on two threads,
     the kernel builds both signal frames on the *same* memory —
     corrupted handler frames. The kernel switches to the altstack
     *before* handler code runs, so the handler cannot fix this
     from inside. Mitigations, in preference order:
     a. Loader-side: when the manual loader creates a host thread
        for a guest thread, install a *per-host-thread* altstack
        for the shim handler before releasing the thread (the
        loader controls thread birth; the guest cannot be hooked).
     b. Oversize the shared altstack and accept the (small) race
        window: traps are rare (only filtered syscalls), so
        simultaneous traps on an inherited stack are unlikely but
        possible under a thread-heavy guest.
     c. Trap guest `sigaltstack` and virtualise it like the guest
        SIGSYS disposition is already sequestered — heavy, only if
        (a) proves impossible.
     And the mirror risk if the handler does *not* use an altstack:
     it then runs on the interrupted guest thread's normal stack.
     Default 8 MiB pthread stacks are fine; tiny custom guest
     stacks could overflow into the guard page when the handler
     (plus a nested pass-through) builds its frame.
  Note `sigaltstack` set by the *guest* for a thread also replaces
  the stack a delivered SIGSYS would use on that thread — another
  reason (a), loader-owned per-thread shim altstacks, is the clean
  answer.

## 4. futex passes through

`futex` (98) is not trapped — correct and load-bearing. Guest
pthread mutexes/conditions/barriers and join-wake all reduce to
futex wait/wake on guest VAs; under manual-map those VAs are host
VAs in the same process, so the host kernel operates on exactly the
right words, including `FUTEX_PRIVATE`, wait-bitset and PI
variants. Android's platform seccomp policy allows futex for apps
(bionic's own pthreads need it), so there is no platform-trap
surprise to handle. Rule for us: **never trap futex** — a
handler detour through a signal frame on every lock operation
would be both slow and deadlock-prone (interrupted thread may be
the lock holder).

## 5. rseq (293): trap it, answer -ENOSYS

- Guest glibc ≥ 2.35 registers an rseq area per thread at startup
  (and glibc's own ld.so does it for the main thread before any
  constructor runs).
- Registering real rseq is the wrong goal here even where the host
  kernel would allow it: a host thread in an Android app may
  already have bionic's rseq area registered (one rseq per thread —
  a second registration fails), and the guest's rseq CS pointer
  would be written into guest TLS by the kernel on abort paths the
  shim doesn't model. ENOSYS is strictly simpler and sufficient.
- On ENOSYS glibc sets its internal `rseq_enabled = 0` and uses the
  pre-rseq fallbacks everywhere (TLS access, abort). No guest-visible
  behaviour change at this test's level.
- **Recommendation: add `__NR_rseq` (293) to the filter's trap list
  with the same `-ENOSYS` answer as clone3, `#ifdef`-guarded like
  the neighbouring entries.** Same platform caveat as clone3: if
  the platform filter traps rseq we get it (our SIGSYS disposition
  is installed later and wins delivery); if the platform *kills*
  on it, no handler can save us — belt-and-braces mitigation is to
  also pass `GLIBC_TUNABLES=glibc.pthread.rseq=0` in the guest env
  when launching (harmless on glibc builds without the tunable,
  which are exactly the ones that don't call rseq aggressively).
  Expected probe-shim signature of the healthy path: `TRAP nr=293`
  log lines with the process surviving.

## 6. set_tid_address / clear-child-tid: pass-through

`set_tid_address` (96) stores the thread's tid address in
`current->clear_child_tid`. Guest glibc calls it (via its TLS setup)
with a guest-TLS VA; the host kernel then, at thread exit, writes 0
to that VA and futex-wakes it — which is precisely how the exiting
guest thread's joiner (possibly the guest main thread, also in this
process) wakes. Because manual-map keeps guest VAs host-valid, the
wake lands correctly with zero translation. Same reasoning for
`set_robust_list`/`get_robust_list` (97/99).
One inconsistency to be aware of, not fix: the tid value the kernel
writes is the *host* tid. If the handler fakes `getpid`/`gettid`
for the guest, a thorough guest could notice `gettid()` ≠ the tid
word semantics — but nothing in glibc compares the two; the tid
word is only used as a wake word ("becomes 0"). Pass-through stands.

## 7. mmap family: what the test actually proves

No trap entries needed; host-kernel pass-through does everything —
*provided* the manual loader doesn't fence off address space the
kernel might hand out. `mmap_test.c` covers the three shapes that
matter: anonymous private (thread stacks, heap growth — kernel
picks the VA, may legitimately land near the manual-mapped image),
`MAP_SHARED` file mapping (writes visible via `pread` and vice
versa — the fd is a host fd into the rootfs via the path shim, the
mapping is on that same host file, so sharing is coherent inside
the process), and `munmap`. Android W^X (`mprotect` PROT_EXEC
restrictions for app processes) is worth remembering for guest JITs
later, but plain RW/RX data mappings like these are unaffected.

## 8. fork / vfork / execve re-entry — the hard part

**aarch64 has no `fork`/`vfork` syscalls in glibc's model**: glibc
implements `fork()` as `clone(SIGCHLD | CLONE_CHILD_SETTID |
CLONE_CHILD_CLEARTID, …)` and `vfork()` as
`clone(SIGCHLD | CLONE_VM | CLONE_VFORK | CLONE_CHILD_SETTID |
CLONE_CHILD_CLEARTID, …)` on the *caller's* stack. So the filter
sees only `clone` (pass-through) and then, in the child, `execve`
(221, trapped). Shells (bash) use the vfork+exec fast path for
simple external commands, which is why this matters beyond the tests.

### fork child: safe

After a real clone-fork, the child is a copy: handler state, filter
and dispositions are all inherited coherently, and the child's
memory is its own. When it calls `execve("/bin/echo")`, the trap
handler runs in the child's copy, translates the guest path/argv/env
into a host exec of the *loader binary* encoding the guest target,
and the kernel replaces the image. The new image's constructors
reinstall handler+filter (caught-signal dispositions reset to
default across exec, so reinstall before guest code runs is
mandatory, and the re-entered loader must do this in its earliest
init — note the inherited filter is already active in that window,
so any trapped syscall during ld.so startup before the handler is
installed would hit the default SIGSYS disposition; syscalls that
can be answered in-filter, clone3 and rseq above all, are candidates
for `SECCOMP_RET_ERRNO` as hardening precisely to close this window).
`fork_exec_test.c` exercises exactly this path and is the M3 gate
for plain fork+exec.

### vfork child: dangerous without emulation

A vfork child shares the parent's memory and stack, runs on the
parent's stack pointer, and must only call async-signal-safe
functions before exec/_exit; the parent is suspended (but **other
threads of the parent keep running**). Handler-side execve
re-entry from that child breaks every rule at once:

- The handler writes to process-global state (fake-id cache,
  pass-through scratch, log fd, guest-SIGSYS sequestration) — i.e.
  to the *parent's* memory, corrupting the suspended parent.
- Path/argv translation wants buffers; `malloc` in the vfork child
  is forbidden (locks copied from threads that may hold them,
  glibc's vfork child restrictions), and even stack buffers sit on
  the parent's stack.
- Re-entering the loader implies running its init (TLS, filter
  install, manual-map setup) in a borrowed address space that is
  about to be exec-replaced — constructors must not run here.

**Detecting vfork**: the handler sees only the trapped `execve`
(clone passed through untrapped), so it cannot reliably *see* that
the preceding clone was VFORK. "Handler checks whether SP is in the
parent thread's stack range" (as floated in the task) is a useful
heuristic but not a proof: the main thread's stack range is broad,
fork children also continue on a copied stack in the same range,
and fetched-from-failed-exec children `_exit` through the handler
too. Reliable detection needs the clone flags, which means trapping
`clone` when VFORK matters (see below).

**How re-exec loaders solve it (mechanism requirements, summarised
without copying any implementation — this is the approach NixBox-style
loaders use):**

1. *Trap `clone` at least when `CLONE_VFORK` is set* and emulate
   vfork as fork: the handler performs a real host `fork()`. The
   child now owns a copy — translation buffers, loader re-entry,
   everything is safe in its own memory, exactly like the fork case.
2. *Preserve vfork's parent-resume semantics with the
   `set_tid_address` trick*: glibc's vfork parent waits for the
   child-tid word (written by clone's `CLONE_CHILD_SETTID`) to
   become 0, then a futex wake. In the emulated fork child, calling
   `set_tid_address(child_tid_ptr)` registers that same word as its
   `clear_child_tid`; when the child then execs (or exits) the
   kernel clears the word and wakes the futex — the parent resumes
   exactly as under real vfork, without the child's stack ever
   being borrowed.
3. *Translation stays async-signal-safe until the exec point*:
   stack buffers only, no malloc, no stdio, no locks; all real
   loader init happens post-exec in the fresh image (executing the
   host loader binary with the guest program/argv/env encoded in
   its arguments/env), where constructors run normally.
4. *Non-VFORK clones must be re-issued faithfully* if clone is
   trapped for this: the handler re-executes the original clone
   syscall with identical arguments (guard/sentinel pass-through,
   like the existing uname sentinel) — thread creation must not
   change semantics, registers, stack or TLS for the child.

Cost/benefit note: trapping every clone makes the hot thread-create
path pay a signal round-trip and adds a faithfulness burden (step 4).
A staged rollout is reasonable: ship fork+exec now (`fork_exec_test`
gate), document `vfork`+exec (i.e. bash external commands) as a
known limitation that can corrupt/hang, then add the clone-trap
vfork emulation when shells are the next milestone. A future
`vfork_test.c` (fork via `vfork()`+execl, same expectations as
`fork_exec_test.c`) is the gate for step 1–4; it is deliberately
absent here so nobody mistakes the current state for supported.

## 9. Summary of handler changes recommended by this analysis

1. Keep `clone3` (435) → `-ENOSYS`. (Already done.)
2. **Add `rseq` (293) → `-ENOSYS`** to the trap list (new).
3. Keep `clone`, `futex`, `set_tid_address`, `set_robust_list`,
   `sigaltstack`, `mmap` family as pass-through.
4. Loader thread-spawn path must guarantee host TLS validity +
   per-host-thread shim altstack before guest code runs on a new
   thread (§3) — verify in the manual loader's clone translation.
5. `execve` re-entry must reinstall handler+filter in the fresh
   image's earliest init; consider `SECCOMP_RET_ERRNO` for the
   pure-ENOSYS syscalls (clone3, rseq) to close the exec-window
   (§8). vfork emulation via trapped clone + fork +
   `set_tid_address` is staged future work (§8).
6. Device verification via probe-shim TRAP logs distinguishes
   "our handler answered" from "platform policy killed it" (§2, §5).
